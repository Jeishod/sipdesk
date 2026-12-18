import AppKit
import SIPCore

/// The status menu of the header. Without a portal session it switches the SIP line (available, do not disturb,
/// offline). With one it is the agent status for all queues (SIP-171): available, paused with a tenant reason, or do
/// not disturb on the PBX, plus connecting and disconnecting the SIP line.
@MainActor
final class PresenceMenu: NSMenu {
    private enum Action {
        case presence(SoftphoneModel.Presence)
        case agent(AgentStatus)
    }

    private let model: SoftphoneModel
    private var actions: [Action] = []

    init(model: SoftphoneModel) {
        self.model = model
        super.init(title: L("Status"))
        autoenablesItems = false
        if model.portal.isSignedIn { buildAgentMenu() } else { buildLineMenu() }
    }

    required init(coder: NSCoder) { fatalError("Not used") }

    private func buildLineMenu() {
        for status in SoftphoneModel.Presence.allCases {
            let item = add(status.title, action: .presence(status), color: Self.color(for: status))
            item.state = model.presence == status ? .on : .off
            item.isEnabled = status != .offline || model.canConfigure
        }
    }

    private func buildAgentMenu() {
        let portal = model.portal
        let current = portal.status
        let ready = portal.connection == .live && !portal.changingStatus
        addItem(NSMenuItem.sectionHeader(title: L("Agent status")))

        let available = add(L("Available"), action: .agent(.available), color: NSColor(token: DesignTokens.ok))
        available.state = current == .available ? .on : .off
        available.isEnabled = ready

        let reasons = portal.queues.pauseReasons
        let canPause = ready && portal.canUseQueues && portal.queues.items.contains(where: \.loggedIn)
        let paused: Bool = if case .paused = current { true } else { false }
        if reasons.isEmpty {
            let pause = add(L("Paused"), action: .agent(.paused(reason: nil)), color: NSColor(token: DesignTokens.warn))
            pause.state = paused ? .on : .off
            pause.isEnabled = canPause
        } else {
            let pause = NSMenuItem(title: paused ? portal.statusTitle : L("Paused"), action: nil, keyEquivalent: "")
            pause.image = Self.dot(NSColor(token: DesignTokens.warn))
            pause.state = paused ? .on : .off
            pause.isEnabled = canPause
            let submenu = NSMenu(title: L("Paused"))
            submenu.autoenablesItems = false
            for reason in [PauseReason(code: "", label: L("No reason"))] + reasons {
                let code: String? = reason.code.isEmpty ? nil : reason.code
                let item = NSMenuItem(title: reason.label, action: #selector(select(_:)), keyEquivalent: "")
                item.target = self
                item.tag = actions.count
                actions.append(.agent(.paused(reason: code)))
                item.state = current == .paused(reason: code) ? .on : .off
                submenu.addItem(item)
            }
            pause.submenu = submenu
            addItem(pause)
        }

        let dnd = add(L("Do not disturb"), action: .agent(.doNotDisturb), color: NSColor(token: DesignTokens.danger))
        dnd.state = current == .doNotDisturb ? .on : .off
        dnd.isEnabled = ready && portal.canUseDND

        addItem(.separator())
        addItem(NSMenuItem.sectionHeader(title: L("SIP line · {0}", model.presenceTitle)))
        if model.presence == .offline {
            let connect = add(L("Connect line"), action: .presence(.available), color: NSColor(token: DesignTokens.ok))
            connect.isEnabled = model.engineReady && !model.configurationBusy
        } else {
            let disconnect = add(L("Disconnect line"), action: .presence(.offline), color: NSColor(token: DesignTokens.offline))
            disconnect.isEnabled = model.canConfigure
        }
    }

    @discardableResult
    private func add(_ title: String, action: Action, color: NSColor) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(select(_:)), keyEquivalent: "")
        item.image = Self.dot(color)
        item.target = self
        item.tag = actions.count
        actions.append(action)
        addItem(item)
        return item
    }

    @objc private func select(_ item: NSMenuItem) {
        guard actions.indices.contains(item.tag) else { return }
        switch actions[item.tag] {
        case .presence(let status): model.selectPresence(status)
        case .agent(let status): model.portal.setStatus(status)
        }
    }

    static func color(for status: SoftphoneModel.Presence) -> NSColor {
        switch status {
        case .available: NSColor(token: DesignTokens.ok)
        case .busy: NSColor(token: DesignTokens.warn)
        case .offline: NSColor(token: DesignTokens.offline)
        }
    }

    private static func dot(_ color: NSColor) -> NSImage {
        let dot = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 2, dy: 2)).fill()
            return true
        }
        dot.isTemplate = false
        return dot
    }
}
