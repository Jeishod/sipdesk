import Foundation
import Testing
@testable import SIPCore

// MARK: - Server-sent events

@Test func parsesFramesAcrossChunksLineEndingsAndComments() throws {
    var parser = ServerSentEventParser()
    let stream = "\u{FEFF}: keep-alive\r\nevent: me.line\r\ndata: {\"calls\":\r\n\r\nevent:me.queues\ndata:{}\ndata: x\n\nid: 7\nretry: 10\ndata: plain\r\r"
    var events: [ServerSentEvent] = []
    // Feed in uneven chunks so line ends and the BOM are split.
    let bytes = Array(stream.utf8)
    var index = 0
    for size in [1, 2, 3, 5, 8, 13, 400] where index < bytes.count {
        let end = min(index + size, bytes.count)
        events += try parser.feed(bytes[index..<end])
        index = end
    }
    #expect(events == [
        ServerSentEvent(name: "me.line", data: "{\"calls\":"),
        ServerSentEvent(name: "me.queues", data: "{}\nx"),
        ServerSentEvent(name: "message", data: "plain")
    ])
}

@Test func blankLineWithoutDataDispatchesNothingAndResetsTheName() throws {
    var parser = ServerSentEventParser()
    let events = try parser.feed(Array("event: me.line\n\ndata: a\n\n".utf8))
    #expect(events == [ServerSentEvent(name: "message", data: "a")])
}

@Test func oversizedEventIsAnError() {
    var parser = ServerSentEventParser(maximumEventBytes: 16)
    #expect(throws: ServerSentEventParser.TooLarge.self) {
        _ = try parser.feed(Array("data: 0123456789\ndata: 0123456789\n\n".utf8))
    }
    var line = ServerSentEventParser(maximumEventBytes: 16)
    #expect(throws: ServerSentEventParser.TooLarge.self) {
        _ = try line.feed(Array(repeating: UInt8(ascii: "a"), count: 17))
    }
}

// MARK: - Frames

@Test func decodesEveryFrameOfTheStream() throws {
    let line = try PortalEvent(ServerSentEvent(name: "me.line", data: """
    {"calls":[{"call_id":"0192f0c4-7a52-7d3e-9a4b-3f6a1d2c8e10","state":"ringing","outbound":false,
    "remote_number":"+4930123456","remote_name":"ACME","context":{"did":"800","ivr":"Main > Sales",
    "queue_id":"0192f0c4-7a52-7d3e-9a4b-3f6a1d2c8e11","queue_name":"Sales","queue_wait_secs":95}}],"partial":true}
    """))
    #expect(line == .line(PortalLine(calls: [PortalLineCall(
        id: "0192f0c4-7a52-7d3e-9a4b-3f6a1d2c8e10", state: "ringing", outbound: false, remoteNumber: "+4930123456",
        remoteName: "ACME", context: CallCardContext(did: "800", ivr: "Main > Sales",
                                                     queueID: "0192f0c4-7a52-7d3e-9a4b-3f6a1d2c8e11",
                                                     queueName: "Sales", queueWaitSeconds: 95))], partial: true)))

    let queues = try PortalEvent(ServerSentEvent(name: "me.queues", data: """
    {"items":[{"queue_id":"q1","name":"Support","number":"800","logged_in":true,"paused":true,"pause_reason":"auto",
    "pause_reason_label":null,"auto_paused":true,"state":"paused","load":{"waiting":3,"longest_wait_secs":95,
    "available":2,"ringing":0,"busy":2,"wrap_up":0,"paused":1,"logged_out":0,"unavailable":0}},
    {"queue_id":"q2","name":"Sales","number":null,"logged_in":false,"paused":false,"auto_paused":false,"state":null,"load":null}],
    "pause_reasons":[{"code":"1","label":"Lunch"}]}
    """))
    #expect(queues == .queues(AgentQueues(items: [
        AgentQueue(id: "q1", name: "Support", number: "800", loggedIn: true, paused: true, pauseReason: "auto",
                   autoPaused: true, state: "paused", load: QueueLoad(waiting: 3, longestWaitSeconds: 95, available: 2, busy: 2)),
        AgentQueue(id: "q2", name: "Sales", loggedIn: false)
    ], pauseReasons: [PauseReason(code: "1", label: "Lunch")])))

    #expect(try PortalEvent(ServerSentEvent(name: "me.presence", data: #"{"state":"online","dnd":true,"devices":[]}"#))
            == .presence(PortalPresence(state: "online", dnd: true)))
    #expect(try PortalEvent(ServerSentEvent(name: "me.features", data: #"{"dnd":false,"call_waiting":true,"version":4}"#))
            == .features(PortalFeatures(dnd: false, version: 4)))
    #expect(try PortalEvent(ServerSentEvent(name: "me.voicemail", data: #"{"enabled":true,"counts":{"new":2,"old":1,"saved":0}}"#))
            == .voicemail(PortalVoicemail(enabled: true, counts: .init(new: 2, old: 1, saved: 0))))
    #expect(try PortalEvent(ServerSentEvent(name: "me.message", data: #"{"id":"m1","from_number":"102","text":"hi","at":"2026-12-18T10:00:00Z"}"#))
            == .message(PortalMessage(id: "m1", fromNumber: "102", text: "hi")))
    #expect(try PortalEvent(ServerSentEvent(name: "me.something", data: "{}")) == .unknown("me.something"))
}

@Test func decodesTheStatusFrame() throws {
    let event = try PortalEvent(ServerSentEvent(name: "me.status", data: """
    {"status":"paused","reason":"1","reason_label":"Lunch","dnd":false,"mixed":false,
    "queues":{"member":2,"logged_in":2,"paused":2},"wrap_up":{"until":"2026-12-18T10:15:20Z","remaining_secs":18,"queue_ids":["q1"]},
    "pause_reasons":[{"code":"1","label":"Lunch"}]}
    """))
    let expected = PortalStatus(status: "paused", reason: "1", reasonLabel: "Lunch", wrapUp: .init(remainingSeconds: 18, queueIDs: ["q1"]),
                                pauseReasons: [PauseReason(code: "1", label: "Lunch")])
    #expect(event == .status(expected))
    #expect(expected.agentStatus == .paused(reason: "1"))
    #expect(PortalStatus(status: "dnd", dnd: true).agentStatus == .doNotDisturb)
    #expect(PortalStatus(status: "later").agentStatus == nil)
}

@Test func matchesPortalCallToSIPCallByNumber() {
    let line = PortalLine(calls: [
        PortalLineCall(id: "a", state: "talking", outbound: true, remoteNumber: "200"),
        PortalLineCall(id: "b", state: "ringing", outbound: false, remoteNumber: "+49 30 123456"),
        PortalLineCall(id: "c", state: "ringing", outbound: false, remoteNumber: "101")
    ])
    #expect(line.call(matching: "101", outbound: false)?.id == "c")
    #expect(line.call(matching: "030123456", outbound: false)?.id == "b")
    #expect(line.call(matching: "+4930123456", outbound: false)?.id == "b")
    #expect(line.call(matching: "999", outbound: false) == nil)
    // One call in that direction: the PBX may have rewritten the number.
    #expect(line.call(matching: "9200", outbound: true)?.id == "a")
}

// MARK: - Agent status

private let q1 = AgentQueue(id: "q1", name: "Support")
private let q2 = AgentQueue(id: "q2", name: "Sales", paused: true, pauseReason: "1")
private let q3 = AgentQueue(id: "q3", name: "Night", loggedIn: false)

@Test func foldsQueuesAndDNDIntoOneStatus() {
    #expect(AgentStatus(queues: [q1, q3], dnd: false) == .available)
    #expect(AgentStatus(queues: [q1, q2], dnd: false) == .paused(reason: "1"))
    var other = q1
    other.paused = true
    other.pauseReason = "2"
    #expect(AgentStatus(queues: [other, q2], dnd: false) == .paused(reason: nil))
    #expect(AgentStatus(queues: [q1, q2], dnd: true) == .doNotDisturb)
    #expect(AgentStatus(queues: [], dnd: false) == .available)
}

@Test func plansTheRequestsForAStatus() {
    #expect(AgentStatus.available.plan(queues: [q1, q2, q3], dnd: true) == [.setDoNotDisturb(false), .unpause(queueID: "q2")])
    #expect(AgentStatus.paused(reason: "1").plan(queues: [q1, q2, q3], dnd: false) == [.pause(queueID: "q1", reason: "1")])
    #expect(AgentStatus.paused(reason: "2").plan(queues: [q1, q2, q3], dnd: false)
            == [.pause(queueID: "q1", reason: "2"), .unpause(queueID: "q2"), .pause(queueID: "q2", reason: "2")])
    #expect(AgentStatus.doNotDisturb.plan(queues: [q1, q2], dnd: false) == [.setDoNotDisturb(true)])
    #expect(AgentStatus.doNotDisturb.plan(queues: [q1, q2], dnd: true).isEmpty)
    #expect(AgentStatus.available.plan(queues: [q1, q3], dnd: false).isEmpty)
}

// MARK: - Links

@Test(arguments: [
    ("sip:1002@pbx.example.com", AppLink.dial("sip:1002@pbx.example.com")),
    ("tel:+4930123456", AppLink.dial("tel:+4930123456")),
    ("sipdesk://dial?to=1002", AppLink.dial("1002")),
    ("sipdesk://call?to=%2B49%2030%20123456", AppLink.dial("+49 30 123456")),
    ("sipdesk:dial?to=alice@example.org", AppLink.dial("alice@example.org")),
    ("sipdesk://dial?to=sip:alice@example.org", AppLink.dial("sip:alice@example.org")),
    ("sipdesk://open", AppLink.open),
    ("SIPDESK://Open", AppLink.open),
    ("sipdesk://portal?url=https://pbx.example.com/portal/", AppLink.portalSignIn(URL(string: "https://pbx.example.com")!)),
    ("sipdesk://portal?url=pbx.example.com:8443", AppLink.portalSignIn(URL(string: "https://pbx.example.com:8443")!))
])
func parsesLinks(link: String, expected: AppLink) {
    #expect(AppLink(URL(string: link)!) == expected)
}

@Test(arguments: [
    "sipdesk://dial", "sipdesk://dial?to=", "sipdesk://dial?to=1&to=2", "sipdesk://dial?to=%0d%0aVia:x",
    "sipdesk://dial?to=%3Csip:a@b%3E", "sipdesk://dial?to=a%2Fb", "sipdesk://hangup", "sipdesk://portal?url=http://pbx.example.com",
    "sipdesk://portal?url=https://user@pbx.example.com", "sipdesk://portal", "https://example.com", "mailto:a@b.c"
])
func refusesBadLinks(link: String) {
    #expect(AppLink(URL(string: link)!) == nil)
}

@Test func portalOriginAcceptsOnlyHTTPSOrLoopback() throws {
    #expect(try PortalClient.origin(from: " pbx.example.com ") == URL(string: "https://pbx.example.com")!)
    #expect(try PortalClient.origin(from: "HTTPS://PBX.example.com/portal/") == URL(string: "https://pbx.example.com")!)
    #expect(try PortalClient.origin(from: "http://localhost:8080") == URL(string: "http://localhost:8080")!)
    #expect(throws: PortalError.insecureServer) { try PortalClient.origin(from: "http://pbx.example.com") }
    #expect(throws: PortalError.invalidServer) { try PortalClient.origin(from: "ftp://pbx.example.com") }
    #expect(throws: PortalError.invalidServer) { try PortalClient.origin(from: "https://pbx.example.com/?a=1") }
    #expect(throws: PortalError.invalidServer) { try PortalClient.origin(from: "") }
}

// MARK: - Client over a stubbed network

final class PortalStub: URLProtocol, @unchecked Sendable {
    struct Reply: Sendable {
        var status: Int
        var headers: [String: String]
        var body: Data
    }
    nonisolated(unsafe) static var requests: [URLRequest] = []
    nonisolated(unsafe) static var replies: [String: Reply] = [:]
    static let lock = NSLock()

    static func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PortalStub.self]
        return configuration
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let reply: Reply? = Self.lock.withLock {
            Self.requests.append(request)
            return Self.replies["\(request.httpMethod ?? "GET") \(request.url?.path ?? "")"]
        }
        guard let reply, let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite(.serialized) struct PortalClientTests {
    let origin = URL(string: "https://pbx.example.com")!
    let profile = #"{"login":"anna","extension":{"id":"e1","number":"101","display_name":"Anna"},"scopes":["me:*"],"external_forwarding":false}"#

    init() {
        PortalStub.lock.withLock {
            PortalStub.requests = []
            PortalStub.replies = [:]
        }
    }

    @Test func signsInKeepsOnlyTheSessionCookieAndSendsCSRFOnWrites() async throws {
        PortalStub.lock.withLock {
            PortalStub.replies["POST /api/v0/me/auth/login"] = .init(status: 200, headers: [
                "Content-Type": "application/json",
                "Set-Cookie": "sipcraft_portal=abc123; HttpOnly; SameSite=Strict; Path=/"
            ], body: Data(profile.utf8))
            PortalStub.replies["PATCH /api/v0/me/features"] = .init(status: 200, headers: [:], body: Data(#"{"dnd":true,"version":5}"#.utf8))
            PortalStub.replies["GET /api/v0/me"] = .init(status: 401, headers: [:], body: Data())
        }
        let (client, me) = try await PortalClient.signIn(origin: origin, login: "anna", password: "secret", configuration: PortalStub.configuration())
        #expect(client.cookie == "abc123")
        #expect(me.extension.number == "101" && me.allows("me:queues"))
        let features = try await client.setDoNotDisturb(true)
        #expect(features == PortalFeatures(dnd: true, version: 5))
        await #expect(throws: PortalError.signInRequired) { try await client.profile() }
        let sent = PortalStub.lock.withLock { PortalStub.requests }
        #expect(sent.count == 3)
        #expect(sent[0].value(forHTTPHeaderField: "Cookie") == nil)
        #expect(sent[1].value(forHTTPHeaderField: "Cookie") == "sipcraft_portal=abc123")
        #expect(sent[1].value(forHTTPHeaderField: "X-SIPCraft-CSRF") == "1")
        #expect(sent[2].value(forHTTPHeaderField: "X-SIPCraft-CSRF") == nil)
    }

    @Test func setsTheStatusWithOneRequest() async throws {
        PortalStub.lock.withLock {
            PortalStub.replies["PUT /api/v0/me/status"] = .init(status: 200, headers: [:], body: Data(#"{"status":"dnd","dnd":true}"#.utf8))
        }
        let client = PortalClient(origin: origin, cookie: "abc", configuration: PortalStub.configuration())
        let status = try await client.setStatus(.doNotDisturb)
        #expect(status.agentStatus == .doNotDisturb)
        let sent = PortalStub.lock.withLock { PortalStub.requests }
        #expect(sent.count == 1 && sent[0].httpMethod == "PUT" && sent[0].value(forHTTPHeaderField: "X-SIPCraft-CSRF") == "1")
    }

    @Test func refusedLoginIsWrongCredentials() async {
        PortalStub.lock.withLock {
            PortalStub.replies["POST /api/v0/me/auth/login"] = .init(status: 401, headers: [:], body: Data())
        }
        await #expect(throws: PortalError.wrongCredentials) {
            _ = try await PortalClient.signIn(origin: origin, login: "anna", password: "bad", configuration: PortalStub.configuration())
        }
    }

    @Test func loginWithoutSessionCookieIsRefused() async {
        PortalStub.lock.withLock {
            PortalStub.replies["POST /api/v0/me/auth/login"] = .init(status: 200, headers: ["Set-Cookie": "other=1; Path=/"], body: Data(profile.utf8))
        }
        await #expect(throws: PortalError.invalidResponse) {
            _ = try await PortalClient.signIn(origin: origin, login: "anna", password: "secret", configuration: PortalStub.configuration())
        }
    }

    @Test func streamsDecodedFrames() async throws {
        let body = ": hello\n\nevent: me.features\ndata: {\"dnd\":true,\"version\":1}\n\nevent: me.unknown\ndata: {}\n\nevent: me.line\ndata: not json\n\nevent: me.voicemail\ndata: {\"enabled\":true,\"counts\":{\"new\":1,\"old\":0,\"saved\":0}}\n\n"
        PortalStub.lock.withLock {
            PortalStub.replies["GET /api/v0/me/events"] = .init(status: 200, headers: ["Content-Type": "text/event-stream"], body: Data(body.utf8))
        }
        let client = PortalClient(origin: origin, cookie: "abc", configuration: PortalStub.configuration())
        var received: [PortalEvent] = []
        for try await event in client.events() { received.append(event) }
        #expect(received == [
            .features(PortalFeatures(dnd: true, version: 1)),
            .unknown("me.unknown"),
            .voicemail(PortalVoicemail(enabled: true, counts: .init(new: 1)))
        ])
    }

    @Test func streamRefusedWithoutSession() async {
        PortalStub.lock.withLock {
            PortalStub.replies["GET /api/v0/me/events"] = .init(status: 401, headers: [:], body: Data())
        }
        let client = PortalClient(origin: origin, cookie: "abc", configuration: PortalStub.configuration())
        await #expect(throws: PortalError.signInRequired) {
            for try await _ in client.events() {}
        }
    }
}
