import Foundation

/// One status for the agent across every queue, as the menu-bar switch shows it (SIP-171).
///
/// SIPCraft keeps the state per queue (`me.queues`) plus do-not-disturb (`me.features`); this type folds them into one
/// value and plans the requests that move every queue to a chosen status. When SIPCraft offers
/// `PUT /api/v0/me/status` (SIP-152) the plan collapses into that one request.
public enum AgentStatus: Equatable, Hashable, Sendable {
    /// Logged in and taking calls in every queue that is logged in.
    case available
    /// Paused in the queues, with the tenant's reason code (nil for a plain pause).
    case paused(reason: String?)
    /// Do not disturb: the PBX sends no call to the extension.
    case doNotDisturb

    /// Folds the stream state into one status. DND wins; then a pause in any logged-in queue (an automatic pause
    /// after missed rings included) shows as paused, so the agent sees that some queue is not sending calls.
    public init(queues: [AgentQueue], dnd: Bool) {
        if dnd { self = .doNotDisturb; return }
        let paused = queues.filter { $0.loggedIn && $0.paused }
        if let first = paused.first {
            let reasons = Set(paused.map(\.pauseReason))
            self = .paused(reason: reasons.count == 1 ? first.pauseReason : nil)
        } else {
            self = .available
        }
    }

    /// One request that changes the server state.
    public enum Step: Equatable, Sendable {
        case setDoNotDisturb(Bool)
        case pause(queueID: String, reason: String?)
        case unpause(queueID: String)
    }

    /// The requests that move the agent from the current state to `self`, in order. Queues the agent is logged out of
    /// are left alone: logging in and out is a per-queue decision, not part of the status.
    public func plan(queues: [AgentQueue], dnd: Bool) -> [Step] {
        let loggedIn = queues.filter(\.loggedIn)
        switch self {
        case .available:
            var steps: [Step] = dnd ? [.setDoNotDisturb(false)] : []
            steps += loggedIn.filter(\.paused).map { .unpause(queueID: $0.id) }
            return steps
        case .paused(let reason):
            var steps: [Step] = dnd ? [.setDoNotDisturb(false)] : []
            // A queue already paused with the chosen reason stays. One paused with another reason (the automatic one
            // included) is resumed first, because repeating `pause` on a paused queue changes nothing on the server.
            for queue in loggedIn where !queue.paused || queue.pauseReason != reason {
                if queue.paused { steps.append(.unpause(queueID: queue.id)) }
                steps.append(.pause(queueID: queue.id, reason: reason))
            }
            return steps
        case .doNotDisturb:
            return dnd ? [] : [.setDoNotDisturb(true)]
        }
    }
}
