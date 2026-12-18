import AppKit
import Combine
import SIPCore

/// SipDesk as a client of the SIPCraft portal (SIP-171): the portal session, the live state from
/// `GET /api/v0/me/events` (calls on the user's line with the caller card, queues, do-not-disturb, voicemail, colleagues'
/// messages) and the one agent status for all queues.
///
/// The portal is optional and separate from the SIP line: SipDesk still registers with its own SIP profile, and the
/// portal adds what the PBX knows about the user's calls on every device.
@MainActor
final class PortalModel: ObservableObject {
    enum Connection: Equatable {
        case signedOut
        case connecting
        case live
        /// The stream is down and is being retried; the text says why.
        case retrying(String)
    }

    struct Settings: Codable, Equatable, Sendable {
        var server: String?
        var login: String?
        /// Open the panel with the caller card when a call rings on another device of the user (a desk phone).
        var cardForOtherDevices = true
    }

    @Published private(set) var connection: Connection = .signedOut
    @Published private(set) var origin: URL?
    @Published private(set) var profile: PortalProfile?
    @Published private(set) var line = PortalLine()
    @Published private(set) var queues = AgentQueues()
    @Published private(set) var dnd = false
    @Published private(set) var voicemail: PortalVoicemail?
    /// The server's own status (SIP-152), when SIPCraft has `/api/v0/me/status`.
    @Published private(set) var serverStatus: PortalStatus?
    @Published private(set) var settings = Settings()
    @Published private(set) var changingStatus = false
    @Published var showingSignIn = false
    /// The address a `sipdesk://portal` link put in the sign-in form.
    @Published var proposedServer: String?

    /// A call started ringing on the user's line (on any device).
    var onRing: ((PortalLineCall) -> Void)?
    /// A colleague sent a text message.
    var onMessage: ((PortalMessage) -> Void)?
    /// Something the user should read (session ended, a status change failed).
    var onNotice: ((String) -> Void)?

    private let isPreview: Bool
    private let files: LocalStore?
    private let keychain = KeychainCredentials(service: "io.github.jeishod.sipdesk.portal", label: "SIPDesk · portal session")
    private var client: PortalClient?
    private var streamTask: Task<Void, Never>?

    init(preview: Bool = false) {
        isPreview = preview
        files = preview ? nil : (try? LocalStore())
        guard !preview else { return }
        settings = (try? files?.load(Settings.self, from: "portal.json")) ?? Settings()
        restore()
    }

    var isSignedIn: Bool { client != nil }
    /// The signed-in session, for the portal line (SIP-170, PortalLine.swift).
    var sessionClient: PortalClient? { client }
    var canUseQueues: Bool { profile?.allows("me:queues") == true }
    var canUseDND: Bool { profile?.allows("me:features") == true }
    var hasQueues: Bool { canUseQueues && !queues.items.isEmpty }
    var status: AgentStatus { serverStatus?.agentStatus ?? AgentStatus(queues: queues.items, dnd: dnd) }
    /// Seconds of wrap-up left after a queue call, when the server reports it (SIP-154).
    var wrapUpSeconds: Int? { serverStatus?.wrapUp.map(\.remainingSeconds) }
    var ringingElsewhere: [PortalLineCall] { line.calls.filter { $0.isRinging && !$0.outbound } }

    var statusTitle: String {
        switch status {
        case .available: return L("Available")
        case .doNotDisturb: return L("Do not disturb")
        case .paused(let reason):
            guard let reason else { return L("Paused") }
            if reason == "auto" { return L("Paused automatically") }
            let label = serverStatus?.reasonLabel ?? queues.pauseReasons.first { $0.code == reason }?.label
                ?? queues.items.first { $0.pauseReason == reason }?.pauseReasonLabel
            return label.map { L("Paused · {0}", $0) } ?? L("Paused")
        }
    }

    var connectionTitle: String {
        switch connection {
        case .signedOut: L("Not signed in")
        case .connecting: L("Connecting…")
        case .live: L("Live")
        case .retrying: L("Reconnecting…")
        }
    }

    // MARK: - Session

    func signIn(server: String, login: String, password: String) async throws {
        guard !isPreview else { throw ConfigurationError(L("Settings are currently unavailable.")) }
        let origin = try PortalClient.origin(from: server)
        let login = login.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !login.isEmpty, login.count <= 256, !password.isEmpty, password.utf8.count <= 1024 else {
            throw PortalError.wrongCredentials
        }
        let (client, profile) = try await PortalClient.signIn(origin: origin, login: login, password: password)
        if let previous = self.client { endSession(clearing: previous) }
        try keychain.write(client.cookie, account: origin.absoluteString)
        settings.server = origin.absoluteString
        settings.login = login
        saveSettings()
        self.client = client
        self.origin = origin
        self.profile = profile
        showingSignIn = false
        startStream()
    }

    func signOut() {
        guard let client else { return }
        endSession(clearing: client)
        Task { try? await client.signOut() }
    }

    func setCardForOtherDevices(_ enabled: Bool) {
        settings.cardForOtherDevices = enabled
        saveSettings()
    }

    func openSignIn(proposing origin: URL? = nil) {
        if let origin { proposedServer = origin.absoluteString }
        showingSignIn = true
    }

    /// After sleep or a network change the old connection may be dead without an error; start a fresh one now.
    func reconnect() {
        guard client != nil else { return }
        startStream()
    }

    func shutdown() {
        streamTask?.cancel()
        streamTask = nil
    }

    private func restore() {
        guard let server = settings.server, let origin = try? PortalClient.origin(from: server),
              let cookie = try? keychain.read(account: origin.absoluteString), !cookie.isEmpty else { return }
        client = PortalClient(origin: origin, cookie: cookie)
        self.origin = origin
        startStream()
    }

    private func endSession(clearing client: PortalClient) {
        streamTask?.cancel()
        streamTask = nil
        try? keychain.remove(account: client.origin.absoluteString)
        self.client = nil
        profile = nil
        line = PortalLine()
        queues = AgentQueues()
        dnd = false
        voicemail = nil
        serverStatus = nil
        connection = .signedOut
    }

    private func saveSettings() {
        guard let files else { return }
        try? files.save(settings, to: "portal.json")
    }

    // MARK: - Live state

    private func startStream() {
        streamTask?.cancel()
        guard let client else { return }
        connection = .connecting
        streamTask = Task { [weak self] in
            var delay = 2.0
            while !Task.isCancelled {
                do {
                    if self?.profile == nil {
                        let profile = try await client.profile()
                        guard let self, self.client?.cookie == client.cookie else { return }
                        self.profile = profile
                    }
                    for try await event in client.events() {
                        guard let self, !Task.isCancelled else { return }
                        if self.connection != .live { self.connection = .live; delay = 2 }
                        self.apply(event)
                    }
                    // The server closed the stream (a restart, a stream limit): reconnect after the pause.
                } catch PortalError.signInRequired {
                    guard let self, !Task.isCancelled, self.client?.cookie == client.cookie else { return }
                    self.endSession(clearing: client)
                    self.onNotice?(PortalError.signInRequired.localizedDescription)
                    return
                } catch {
                    guard let self, !Task.isCancelled else { return }
                    self.connection = .retrying(error.localizedDescription)
                }
                guard let self, !Task.isCancelled else { return }
                // Calls seen before the drop may have ended meanwhile; the next snapshot brings the real ones.
                self.line = PortalLine()
                if self.connection == .live { self.connection = .retrying(L("The portal closed the connection.")) }
                try? await Task.sleep(for: .seconds(delay))
                delay = min(delay * 2, 60)
            }
        }
    }

    private func apply(_ event: PortalEvent) {
        switch event {
        case .line(let next):
            let known = Set(ringingElsewhere.map(\.id))
            line = next
            for call in ringingElsewhere where !known.contains(call.id) {
                if settings.cardForOtherDevices { onRing?(call) }
            }
        case .presence(let presence):
            if !canUseDND { dnd = presence.dnd }
        case .features(let features):
            dnd = features.dnd
        case .queues(let next):
            queues = next
        case .voicemail(let counts):
            voicemail = counts
        case .message(let message):
            onMessage?(message)
        case .status(let next):
            serverStatus = next
            dnd = next.dnd
        case .unknown:
            break
        }
    }

    // MARK: - Agent status and queues

    func setStatus(_ target: AgentStatus) {
        guard let client, !changingStatus else { return }
        let steps = target.plan(queues: queues.items, dnd: dnd)
        guard serverStatus != nil || !steps.isEmpty else { return }
        changingStatus = true
        Task {
            defer { changingStatus = false }
            do {
                // One request where SIPCraft has it (SIP-152); the per-queue plan on an older server.
                do {
                    serverStatus = try await client.setStatus(target)
                } catch PortalError.server(let code) where code == 404 || code == 405 {
                    serverStatus = nil
                    for step in steps { try await client.perform(step) }
                }
                try await refresh(client)
            } catch {
                report(error)
                try? await refresh(client)
            }
        }
    }

    func perform(_ action: QueueAction, queue: AgentQueue, reason: String? = nil) {
        guard let client, !changingStatus else { return }
        changingStatus = true
        Task {
            defer { changingStatus = false }
            do {
                if action == .pause, queue.paused { try await client.queue(queue.id, .unpause) }
                let updated = try await client.queue(queue.id, action, reason: reason)
                if let index = queues.items.firstIndex(where: { $0.id == updated.id }) { queues.items[index] = updated }
            } catch {
                report(error)
                try? await refresh(client)
            }
        }
    }

    /// Ends wrap-up in every queue (SIP-154).
    func ready() {
        guard let client, !changingStatus else { return }
        changingStatus = true
        Task {
            defer { changingStatus = false }
            do { serverStatus = try await client.ready() }
            catch { report(error) }
        }
    }

    /// Reads the state again right after a change, so the menu is right even while the stream is down.
    private func refresh(_ client: PortalClient) async throws {
        if canUseQueues { queues = try await client.queues() }
        if canUseDND { dnd = try await client.features().dnd }
    }

    private func report(_ error: Error) {
        if (error as? PortalError) == .signInRequired, let client {
            endSession(clearing: client)
        }
        onNotice?(error.localizedDescription)
    }
}
