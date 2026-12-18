import Foundation

// Bodies of the SIPCraft portal API (`/api/v0/me`, docs/portal.md in SIPCraft) and of the frames of its event
// stream (`GET /api/v0/me/events`, ADR 0018). Unknown fields are ignored and unknown enum values are kept as text,
// so a newer server does not break an older SipDesk.

/// `GET /api/v0/me` and the answer of `POST /api/v0/me/auth/login`.
public struct PortalProfile: Codable, Equatable, Sendable {
    public struct Extension: Codable, Equatable, Sendable {
        public var id: String
        public var number: String
        public var displayName: String

        public init(id: String, number: String, displayName: String) {
            self.id = id
            self.number = number
            self.displayName = displayName
        }

        enum CodingKeys: String, CodingKey {
            case id, number
            case displayName = "display_name"
        }
    }

    public var login: String
    public var `extension`: Extension
    public var scopes: [String]

    public init(login: String, extension: Extension, scopes: [String]) {
        self.login = login
        self.extension = `extension`
        self.scopes = scopes
    }

    /// Whether the account holds `scope` (`me:*` holds every scope).
    public func allows(_ scope: String) -> Bool { scopes.contains("me:*") || scopes.contains(scope) }
}

/// How an inbound call reached the extension: the caller card context of a line call.
public struct CallCardContext: Codable, Equatable, Sendable {
    /// The number the caller dialled.
    public var did: String?
    /// The menus the call passed, joined with ` > `.
    public var ivr: String?
    public var queueID: String?
    public var queueName: String?
    /// Seconds the caller had waited in the queue when this ring started.
    public var queueWaitSeconds: Int?

    public init(did: String? = nil, ivr: String? = nil, queueID: String? = nil, queueName: String? = nil, queueWaitSeconds: Int? = nil) {
        self.did = did
        self.ivr = ivr
        self.queueID = queueID
        self.queueName = queueName
        self.queueWaitSeconds = queueWaitSeconds
    }

    public var isEmpty: Bool { did == nil && ivr == nil && queueName == nil && queueWaitSeconds == nil }

    enum CodingKeys: String, CodingKey {
        case did, ivr
        case queueID = "queue_id"
        case queueName = "queue_name"
        case queueWaitSeconds = "queue_wait_secs"
    }
}

/// One call on the user's extension, on any device (`me.line`).
public struct PortalLineCall: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    /// `ringing` or `talking`.
    public var state: String
    public var outbound: Bool
    public var remoteNumber: String
    public var remoteName: String?
    public var context: CallCardContext?

    public init(id: String, state: String, outbound: Bool, remoteNumber: String, remoteName: String? = nil, context: CallCardContext? = nil) {
        self.id = id
        self.state = state
        self.outbound = outbound
        self.remoteNumber = remoteNumber
        self.remoteName = remoteName
        self.context = context
    }

    public var isRinging: Bool { state == "ringing" }
    public var title: String { remoteName.flatMap { $0.isEmpty ? nil : $0 } ?? remoteNumber }

    enum CodingKeys: String, CodingKey {
        case id = "call_id"
        case state, outbound, context
        case remoteNumber = "remote_number"
        case remoteName = "remote_name"
    }
}

/// `me.line` / `GET /api/v0/me/line`.
public struct PortalLine: Codable, Equatable, Sendable {
    public var calls: [PortalLineCall]
    /// Some cluster cores did not answer: the calls are what the others know.
    public var partial: Bool

    public init(calls: [PortalLineCall] = [], partial: Bool = false) {
        self.calls = calls
        self.partial = partial
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        calls = try container.decodeIfPresent([PortalLineCall].self, forKey: .calls) ?? []
        partial = try container.decodeIfPresent(Bool.self, forKey: .partial) ?? false
    }

    /// The portal call that is the same call as a SIP call SipDesk itself handles, matched on the other party's
    /// number. Falls back to the only call in the same direction, because the PBX may rewrite the number
    /// (a prefix, E.164) between the portal view and the SIP `From`.
    public func call(matching remoteUser: String, outbound: Bool) -> PortalLineCall? {
        let candidates = calls.filter { $0.outbound == outbound }
        let digits = Self.digits(remoteUser)
        if !digits.isEmpty {
            if let exact = candidates.first(where: { Self.digits($0.remoteNumber) == digits }) { return exact }
            // National and international forms of one number (030…, +4930…) share their last digits.
            if digits.count >= 7 {
                let tail = digits.suffix(7)
                let matches = candidates.filter {
                    let other = Self.digits($0.remoteNumber)
                    return other.count >= 7 && other.suffix(7) == tail
                }
                if matches.count == 1 { return matches[0] }
            }
        }
        return candidates.count == 1 ? candidates[0] : nil
    }

    static func digits(_ value: String) -> String { String(value.filter(\.isASCII).filter(\.isNumber)) }
}

/// Queue load counts (`load` of a queue in `me.queues`).
public struct QueueLoad: Codable, Equatable, Sendable {
    public var waiting: Int
    public var longestWaitSeconds: Int
    public var available: Int
    public var busy: Int

    public init(waiting: Int = 0, longestWaitSeconds: Int = 0, available: Int = 0, busy: Int = 0) {
        self.waiting = waiting
        self.longestWaitSeconds = longestWaitSeconds
        self.available = available
        self.busy = busy
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        waiting = try container.decodeIfPresent(Int.self, forKey: .waiting) ?? 0
        longestWaitSeconds = try container.decodeIfPresent(Int.self, forKey: .longestWaitSeconds) ?? 0
        available = try container.decodeIfPresent(Int.self, forKey: .available) ?? 0
        busy = try container.decodeIfPresent(Int.self, forKey: .busy) ?? 0
    }

    enum CodingKeys: String, CodingKey {
        case waiting, available, busy
        case longestWaitSeconds = "longest_wait_secs"
    }
}

/// One queue the user's extension serves (`me.queues` items).
public struct AgentQueue: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var number: String?
    public var loggedIn: Bool
    public var paused: Bool
    public var pauseReason: String?
    public var pauseReasonLabel: String?
    public var autoPaused: Bool
    /// `available`, `ringing`, `busy`, `wrap_up`, `unavailable`, `logged_out` or `paused`; nil where the answering
    /// node does not serve the queue.
    public var state: String?
    public var load: QueueLoad?

    public init(id: String, name: String, number: String? = nil, loggedIn: Bool = true, paused: Bool = false,
                pauseReason: String? = nil, pauseReasonLabel: String? = nil, autoPaused: Bool = false,
                state: String? = nil, load: QueueLoad? = nil) {
        self.id = id
        self.name = name
        self.number = number
        self.loggedIn = loggedIn
        self.paused = paused
        self.pauseReason = pauseReason
        self.pauseReasonLabel = pauseReasonLabel
        self.autoPaused = autoPaused
        self.state = state
        self.load = load
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        number = try container.decodeIfPresent(String.self, forKey: .number)
        loggedIn = try container.decodeIfPresent(Bool.self, forKey: .loggedIn) ?? false
        paused = try container.decodeIfPresent(Bool.self, forKey: .paused) ?? false
        pauseReason = try container.decodeIfPresent(String.self, forKey: .pauseReason)
        pauseReasonLabel = try container.decodeIfPresent(String.self, forKey: .pauseReasonLabel)
        autoPaused = try container.decodeIfPresent(Bool.self, forKey: .autoPaused) ?? false
        state = try container.decodeIfPresent(String.self, forKey: .state)
        load = try container.decodeIfPresent(QueueLoad.self, forKey: .load)
    }

    enum CodingKeys: String, CodingKey {
        case id = "queue_id"
        case name, number, paused, state, load
        case loggedIn = "logged_in"
        case pauseReason = "pause_reason"
        case pauseReasonLabel = "pause_reason_label"
        case autoPaused = "auto_paused"
    }
}

/// A pause reason of the tenant: the code is what is sent, the label what is shown.
public struct PauseReason: Codable, Equatable, Hashable, Sendable {
    public var code: String
    public var label: String

    public init(code: String, label: String) {
        self.code = code
        self.label = label
    }
}

/// `me.queues` / `GET /api/v0/me/queues`.
public struct AgentQueues: Codable, Equatable, Sendable {
    public var items: [AgentQueue]
    public var pauseReasons: [PauseReason]

    public init(items: [AgentQueue] = [], pauseReasons: [PauseReason] = []) {
        self.items = items
        self.pauseReasons = pauseReasons
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decodeIfPresent([AgentQueue].self, forKey: .items) ?? []
        pauseReasons = try container.decodeIfPresent([PauseReason].self, forKey: .pauseReasons) ?? []
    }

    enum CodingKeys: String, CodingKey {
        case items
        case pauseReasons = "pause_reasons"
    }
}

/// `me.presence` (only the fields SipDesk shows).
public struct PortalPresence: Codable, Equatable, Sendable {
    /// `offline`, `online`, `ringing` or `busy`.
    public var state: String
    public var dnd: Bool

    public init(state: String, dnd: Bool) {
        self.state = state
        self.dnd = dnd
    }
}

/// `me.features` (only the fields SipDesk changes).
public struct PortalFeatures: Codable, Equatable, Sendable {
    public var dnd: Bool
    public var version: Int?

    public init(dnd: Bool, version: Int? = nil) {
        self.dnd = dnd
        self.version = version
    }
}

/// `me.voicemail`.
public struct PortalVoicemail: Codable, Equatable, Sendable {
    public struct Counts: Codable, Equatable, Sendable {
        public var new: Int
        public var old: Int
        public var saved: Int

        public init(new: Int = 0, old: Int = 0, saved: Int = 0) {
            self.new = new
            self.old = old
            self.saved = saved
        }
    }

    public var enabled: Bool
    public var counts: Counts

    public init(enabled: Bool, counts: Counts) {
        self.enabled = enabled
        self.counts = counts
    }
}

/// `me.message`: a text a colleague sent to the extension.
public struct PortalMessage: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var fromNumber: String
    public var fromName: String?
    public var text: String

    public init(id: String, fromNumber: String, fromName: String? = nil, text: String) {
        self.id = id
        self.fromNumber = fromNumber
        self.fromName = fromName
        self.text = text
    }

    enum CodingKeys: String, CodingKey {
        case id, text
        case fromNumber = "from_number"
        case fromName = "from_name"
    }
}

/// `GET|PUT /api/v0/me/status` and the `me.status` frame (SIP-152): one agent status for all queues.
public struct PortalStatus: Codable, Equatable, Sendable {
    public struct WrapUp: Codable, Equatable, Sendable {
        public var remainingSeconds: Int
        public var queueIDs: [String]

        public init(remainingSeconds: Int, queueIDs: [String] = []) {
            self.remainingSeconds = remainingSeconds
            self.queueIDs = queueIDs
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            remainingSeconds = try container.decodeIfPresent(Int.self, forKey: .remainingSeconds) ?? 0
            queueIDs = try container.decodeIfPresent([String].self, forKey: .queueIDs) ?? []
        }

        enum CodingKeys: String, CodingKey {
            case remainingSeconds = "remaining_secs"
            case queueIDs = "queue_ids"
        }
    }

    /// `available`, `paused` or `dnd`.
    public var status: String
    public var reason: String?
    public var reasonLabel: String?
    public var dnd: Bool
    /// The queues disagree (some paused, some not).
    public var mixed: Bool
    public var wrapUp: WrapUp?
    public var pauseReasons: [PauseReason]

    public init(status: String, reason: String? = nil, reasonLabel: String? = nil, dnd: Bool = false, mixed: Bool = false,
                wrapUp: WrapUp? = nil, pauseReasons: [PauseReason] = []) {
        self.status = status
        self.reason = reason
        self.reasonLabel = reasonLabel
        self.dnd = dnd
        self.mixed = mixed
        self.wrapUp = wrapUp
        self.pauseReasons = pauseReasons
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        status = try container.decode(String.self, forKey: .status)
        reason = try container.decodeIfPresent(String.self, forKey: .reason)
        reasonLabel = try container.decodeIfPresent(String.self, forKey: .reasonLabel)
        dnd = try container.decodeIfPresent(Bool.self, forKey: .dnd) ?? false
        mixed = try container.decodeIfPresent(Bool.self, forKey: .mixed) ?? false
        wrapUp = try container.decodeIfPresent(WrapUp.self, forKey: .wrapUp)
        pauseReasons = try container.decodeIfPresent([PauseReason].self, forKey: .pauseReasons) ?? []
    }

    enum CodingKeys: String, CodingKey {
        case status, reason, dnd, mixed
        case reasonLabel = "reason_label"
        case wrapUp = "wrap_up"
        case pauseReasons = "pause_reasons"
    }

    /// The same status as `AgentStatus`; nil for a value this version does not know.
    public var agentStatus: AgentStatus? {
        switch status {
        case "available": .available
        case "paused": .paused(reason: reason)
        case "dnd": .doNotDisturb
        default: nil
        }
    }
}

/// One frame of `GET /api/v0/me/events`.
public enum PortalEvent: Equatable, Sendable {
    case line(PortalLine)
    case presence(PortalPresence)
    case queues(AgentQueues)
    case features(PortalFeatures)
    case voicemail(PortalVoicemail)
    case message(PortalMessage)
    case status(PortalStatus)
    /// A frame this version does not know; ignored.
    case unknown(String)

    public init(_ event: ServerSentEvent) throws {
        let decoder = JSONDecoder()
        let data = Data(event.data.utf8)
        switch event.name {
        case "me.line": self = .line(try decoder.decode(PortalLine.self, from: data))
        case "me.presence": self = .presence(try decoder.decode(PortalPresence.self, from: data))
        case "me.queues": self = .queues(try decoder.decode(AgentQueues.self, from: data))
        case "me.features": self = .features(try decoder.decode(PortalFeatures.self, from: data))
        case "me.voicemail": self = .voicemail(try decoder.decode(PortalVoicemail.self, from: data))
        case "me.message": self = .message(try decoder.decode(PortalMessage.self, from: data))
        case "me.status": self = .status(try decoder.decode(PortalStatus.self, from: data))
        default: self = .unknown(event.name)
        }
    }
}
