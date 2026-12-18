import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Errors of the SIPCraft portal API, worded for the user.
public enum PortalError: LocalizedError, Equatable, Sendable {
    case invalidServer
    case insecureServer
    case wrongCredentials
    case signInRequired
    case forbidden
    case throttled
    case server(Int)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .invalidServer: L("Enter the portal address, for example https://pbx.example.com.")
        case .insecureServer: L("The portal address must start with https://. Only a portal on this Mac may use http://.")
        case .wrongCredentials: L("Wrong portal login or password.")
        case .signInRequired: L("The portal session has ended. Sign in again.")
        case .forbidden: L("The portal account has no access to this.")
        case .throttled: L("Too many attempts. Wait a little and try again.")
        case .server(let status): L("The portal answered with error {0}.", String(status))
        case .invalidResponse: L("The portal answered in a way SIPDesk does not understand.")
        }
    }
}

/// A queue action of `POST /api/v0/me/queues/{id}/{action}`.
public enum QueueAction: String, Sendable {
    case login, logout, pause, unpause
}

/// Client of the SIPCraft portal API (`/api/v0/me`) for one signed-in portal session.
///
/// The session is the `sipcraft_portal` cookie the server set at sign-in. SipDesk keeps that cookie (in Keychain), never
/// the password. Cookies are handled here, not by a shared cookie store, so the session goes only to this server's
/// origin; redirects are refused for the same reason. Writes carry `X-SIPCraft-CSRF: 1` like the portal does.
public struct PortalClient: Sendable {
    public static let cookieName = "sipcraft_portal"

    public let origin: URL
    public let cookie: String
    private let session: URLSession

    public init(origin: URL, cookie: String, configuration: URLSessionConfiguration = .ephemeral) {
        self.origin = origin
        self.cookie = cookie
        session = Self.makeSession(configuration)
    }

    /// The scheme, host and port of a portal address the user typed (`pbx.example.com`, `https://pbx.example.com/portal/`).
    /// `https` is required; `http` is accepted only for a server on this Mac (development).
    public static func origin(from rawValue: String) throws -> URL {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 512 else { throw PortalError.invalidServer }
        guard !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || $0 == " " }) else {
            throw PortalError.invalidServer
        }
        let text = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let parts = URLComponents(string: text), let scheme = parts.scheme?.lowercased(),
              let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil else {
            throw PortalError.invalidServer
        }
        switch scheme {
        case "https": break
        case "http": guard ["localhost", "127.0.0.1", "::1"].contains(host) else { throw PortalError.insecureServer }
        default: throw PortalError.invalidServer
        }
        var origin = URLComponents()
        origin.scheme = scheme
        origin.host = host
        origin.port = parts.port
        guard let url = origin.url else { throw PortalError.invalidServer }
        return url
    }

    /// `POST /api/v0/me/auth/login`: a new portal session for `login` and `password`.
    public static func signIn(origin: URL, login: String, password: String,
                              configuration: URLSessionConfiguration = .ephemeral) async throws -> (PortalClient, PortalProfile) {
        guard !login.isEmpty, !password.isEmpty else { throw PortalError.wrongCredentials }
        let session = makeSession(configuration)
        var request = URLRequest(url: origin.appendingPathComponent("api/v0/me/auth/login"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("1", forHTTPHeaderField: "X-SIPCraft-CSRF")
        request.httpBody = try JSONEncoder().encode(["login": login, "password": password])
        request.timeoutInterval = 20
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw PortalError.invalidResponse }
        if http.statusCode == 401 || http.statusCode == 403 { throw PortalError.wrongCredentials }
        try check(http)
        guard let cookie = sessionCookie(from: http, url: request.url!) else { throw PortalError.invalidResponse }
        let profile = try decode(PortalProfile.self, from: data)
        return (PortalClient(origin: origin, cookie: cookie, configuration: configuration), profile)
    }

    /// The `sipcraft_portal` cookie of a login answer.
    static func sessionCookie(from response: HTTPURLResponse, url: URL) -> String? {
        var fields: [String: String] = [:]
        for (key, value) in response.allHeaderFields {
            if let key = key as? String, let value = value as? String { fields[key] = value }
        }
        let cookie = HTTPCookie.cookies(withResponseHeaderFields: fields, for: url).first { $0.name == cookieName }
        guard let value = cookie?.value, !value.isEmpty, value.utf8.count <= 4096,
              value.allSatisfy({ $0.isASCII && !$0.isWhitespace && $0 != ";" && $0 != "," }) else { return nil }
        return value
    }

    /// `GET /api/v0/me`.
    public func profile() async throws -> PortalProfile {
        try await get("api/v0/me", as: PortalProfile.self)
    }

    /// `GET /api/v0/me/queues`.
    public func queues() async throws -> AgentQueues {
        try await get("api/v0/me/queues", as: AgentQueues.self)
    }

    /// `GET /api/v0/me/features` (only DND is read).
    public func features() async throws -> PortalFeatures {
        try await get("api/v0/me/features", as: PortalFeatures.self)
    }

    /// `POST /api/v0/me/auth/logout`. A session that has already ended counts as signed out.
    public func signOut() async throws {
        do { _ = try await send("POST", "api/v0/me/auth/logout", body: nil) }
        catch PortalError.signInRequired { return }
    }

    /// `PATCH /api/v0/me/features {"dnd": …}` (scope `me:features`).
    @discardableResult
    public func setDoNotDisturb(_ enabled: Bool) async throws -> PortalFeatures {
        let data = try await send("PATCH", "api/v0/me/features", body: try JSONEncoder().encode(["dnd": enabled]))
        return try Self.decode(PortalFeatures.self, from: data)
    }

    /// `POST /api/v0/me/queues/{id}/{action}` (scope `me:queues`); `reason` is a tenant pause reason code.
    @discardableResult
    public func queue(_ queueID: String, _ action: QueueAction, reason: String? = nil) async throws -> AgentQueue {
        guard UUID(uuidString: queueID) != nil else { throw PortalError.invalidResponse }
        var body: Data?
        if action == .pause, let reason { body = try JSONEncoder().encode(["reason": reason]) }
        let data = try await send("POST", "api/v0/me/queues/\(queueID.lowercased())/\(action.rawValue)", body: body)
        return try Self.decode(AgentQueue.self, from: data)
    }

    /// Runs one step of an `AgentStatus` plan.
    public func perform(_ step: AgentStatus.Step) async throws {
        switch step {
        case .setDoNotDisturb(let enabled): try await setDoNotDisturb(enabled)
        case .pause(let queueID, let reason): try await queue(queueID, .pause, reason: reason)
        case .unpause(let queueID): try await queue(queueID, .unpause)
        }
    }

    /// `GET /api/v0/me/status` (SIP-152). `PortalError.server(404)` from a SIPCraft without it.
    public func status() async throws -> PortalStatus {
        try await get("api/v0/me/status", as: PortalStatus.self)
    }

    /// `PUT /api/v0/me/status` (SIP-152): one request for every queue and DND.
    @discardableResult
    public func setStatus(_ status: AgentStatus) async throws -> PortalStatus {
        let body: [String: String]
        switch status {
        case .available: body = ["status": "available"]
        case .doNotDisturb: body = ["status": "dnd"]
        case .paused(let reason): body = reason.map { ["status": "paused", "reason": $0] } ?? ["status": "paused"]
        }
        let data = try await send("PUT", "api/v0/me/status", body: try JSONEncoder().encode(body))
        return try Self.decode(PortalStatus.self, from: data)
    }

    /// `POST /api/v0/me/status/ready` (SIP-154): ends wrap-up in every queue.
    @discardableResult
    public func ready() async throws -> PortalStatus {
        let data = try await send("POST", "api/v0/me/status/ready", body: nil)
        return try Self.decode(PortalStatus.self, from: data)
    }

    /// `GET /api/v0/me/events`: the live state as decoded frames until the server or the network ends the stream.
    /// The stream ends with an error when the session is no longer valid (`PortalError.signInRequired`). Frames that do
    /// not decode are skipped, so one odd frame does not drop the connection.
    public func events() -> AsyncThrowingStream<PortalEvent, Error> {
        var streamRequest = makeRequest("GET", "api/v0/me/events")
        streamRequest.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        // The server sends a keep-alive every 15 s: three missed ones mean the connection is gone.
        streamRequest.timeoutInterval = 45
        let eventRequest = streamRequest
        let session = session
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await session.bytes(for: eventRequest)
                    guard let http = response as? HTTPURLResponse else { throw PortalError.invalidResponse }
                    try Self.check(http)
                    guard http.value(forHTTPHeaderField: "Content-Type")?.lowercased().hasPrefix("text/event-stream") == true else {
                        throw PortalError.invalidResponse
                    }
                    var parser = ServerSentEventParser()
                    for try await byte in bytes {
                        guard let frame = try parser.feed(byte) else { continue }
                        if let event = try? PortalEvent(frame) { continuation.yield(event) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Plumbing

    private func makeRequest(_ method: String, _ path: String) -> URLRequest {
        var request = URLRequest(url: origin.appendingPathComponent(path))
        request.httpMethod = method
        request.setValue("\(Self.cookieName)=\(cookie)", forHTTPHeaderField: "Cookie")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 20
        if method != "GET" { request.setValue("1", forHTTPHeaderField: "X-SIPCraft-CSRF") }
        return request
    }

    private func get<Value: Decodable>(_ path: String, as type: Value.Type) async throws -> Value {
        let (data, response) = try await session.data(for: makeRequest("GET", path))
        guard let http = response as? HTTPURLResponse else { throw PortalError.invalidResponse }
        try Self.check(http)
        return try Self.decode(type, from: data)
    }

    private func send(_ method: String, _ path: String, body: Data?) async throws -> Data {
        var request = makeRequest(method, path)
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw PortalError.invalidResponse }
        try Self.check(http)
        return data
    }

    static func check(_ response: HTTPURLResponse) throws {
        switch response.statusCode {
        case 200..<300: return
        case 401: throw PortalError.signInRequired
        case 403: throw PortalError.forbidden
        case 429: throw PortalError.throttled
        case 300..<400: throw PortalError.invalidResponse
        default: throw PortalError.server(response.statusCode)
        }
    }

    static func decode<Value: Decodable>(_ type: Value.Type, from data: Data) throws -> Value {
        do { return try JSONDecoder().decode(type, from: data) }
        catch { throw PortalError.invalidResponse }
    }

    private static func makeSession(_ configuration: URLSessionConfiguration) -> URLSession {
        let configuration = configuration.copy() as! URLSessionConfiguration
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration, delegate: RedirectRefusal(), delegateQueue: nil)
    }
}

/// The session cookie must reach only the portal origin the user chose, so no redirect is followed.
private final class RedirectRefusal: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}
