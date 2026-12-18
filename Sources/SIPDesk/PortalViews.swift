import SwiftUI
import SIPCore

/// What the PBX said about how a call reached the user (SIP-171): the queue and the wait, the number dialled, the menus.
struct CallerContextRows: View {
    let context: CallCardContext

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let queue = context.queueName {
                row("person.3", context.queueWaitSeconds.map {
                    L("Queue {0} · waited {1}", queue, CallRecord.formattedDuration(TimeInterval($0)))
                } ?? L("Queue {0}", queue))
            }
            if let did = context.did { row("number", L("Dialled {0}", did)) }
            if let ivr = context.ivr { row("arrow.triangle.branch", L("Menu: {0}", ivr)) }
        }
    }

    private func row(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).frame(width: 14).foregroundStyle(Theme.accent)
            Text(text).lineLimit(1).truncationMode(.middle)
        }.font(.system(size: 11)).foregroundStyle(Theme.sidebarText)
    }
}

/// Calls on the user's line that SipDesk does not handle itself, such as a desk phone ringing (SIP-171).
struct LineCallsCard: View {
    let calls: [PortalLineCall]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("ON YOUR LINE")).font(.system(size: 10, weight: .semibold)).tracking(1.3).foregroundStyle(Theme.muted)
            ForEach(calls.prefix(2)) { call in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: call.outbound ? "phone.arrow.up.right" : "phone.arrow.down.left")
                            .foregroundStyle(call.isRinging ? Theme.warning : Theme.ok)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(call.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            if call.remoteName != nil {
                                Text(call.remoteNumber).environment(\.layoutDirection, .leftToRight)
                                    .font(.system(size: 10)).foregroundStyle(Theme.muted).lineLimit(1).textSelection(.enabled)
                            }
                        }
                        Spacer(minLength: 4)
                        Badge(text: call.isRinging ? L("Ringing") : L("Talking"), tone: call.isRinging ? .warning : .ok)
                    }
                    if let context = call.context, !context.isEmpty { CallerContextRows(context: context) }
                }
            }
            if calls.count > 2 {
                Text(L("{0} more calls", String(calls.count - 2))).font(.system(size: 10)).foregroundStyle(Theme.muted)
            }
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.sidebar, in: RoundedRectangle(cornerRadius: Theme.radius))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.border))
            .accessibilityElement(children: .combine)
    }
}

/// The queues the user's extension serves, with login, pause and resume per queue (SIP-171).
struct QueuesView: View {
    @EnvironmentObject private var portal: PortalModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L("QUEUES")).font(.system(size: 10, weight: .semibold)).tracking(1.3).foregroundStyle(Theme.muted)
                Spacer()
                if portal.changingStatus { ProgressView().controlSize(.mini) }
                Badge(text: portal.statusTitle, tone: tone(portal.status))
            }.padding(.top, 19).padding(.bottom, 12)
            if let seconds = portal.wrapUpSeconds {
                HStack {
                    Text(L("Wrap-up · {0}", CallRecord.formattedDuration(TimeInterval(seconds))))
                        .font(.system(size: 11)).foregroundStyle(Theme.warning)
                    Spacer()
                    Button(L("Ready")) { portal.ready() }.controlSize(.small).disabled(portal.changingStatus)
                }.padding(.bottom, 8)
            }
            if portal.connection != .live {
                Text(L("The live state is unavailable. It may be out of date."))
                    .font(.system(size: 10)).foregroundStyle(Theme.warning).padding(.bottom, 8)
            }
            if portal.queues.items.isEmpty {
                EmptyState(symbol: "person.3", title: L("No queues"), detail: L("Your extension is not a member of any queue."))
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(portal.queues.items) { queue in row(queue) }
                    }.padding(1)
                }.scrollIndicators(.hidden)
            }
        }.padding(.horizontal, 20).padding(.bottom, 12)
    }

    private func row(_ queue: AgentQueue) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(queue.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if let number = queue.number {
                        Text(number).font(.system(size: 10)).foregroundStyle(Theme.muted).environment(\.layoutDirection, .leftToRight)
                    }
                }
                Spacer(minLength: 4)
                Badge(text: stateTitle(queue), tone: stateTone(queue))
            }
            if let load = queue.load {
                Text(L("Waiting {0} · longest {1} · free agents {2}", String(load.waiting),
                       CallRecord.formattedDuration(TimeInterval(load.longestWaitSeconds)), String(load.available)))
                    .font(.system(size: 10)).foregroundStyle(load.waiting > 0 ? Theme.warning : Theme.muted).lineLimit(1)
            }
            HStack(spacing: 8) {
                if queue.loggedIn {
                    if queue.paused {
                        Button(queue.autoPaused ? L("Resume (clear automatic pause)") : L("Resume")) {
                            portal.perform(.unpause, queue: queue)
                        }
                    } else if portal.queues.pauseReasons.isEmpty {
                        Button(L("Pause")) { portal.perform(.pause, queue: queue) }
                    } else {
                        Menu(L("Pause")) {
                            Button(L("No reason")) { portal.perform(.pause, queue: queue) }
                            ForEach(portal.queues.pauseReasons, id: \.code) { reason in
                                Button(reason.label) { portal.perform(.pause, queue: queue, reason: reason.code) }
                            }
                        }.fixedSize()
                    }
                    Button(L("Log out")) { portal.perform(.logout, queue: queue) }
                } else {
                    Button(L("Log in")) { portal.perform(.login, queue: queue) }
                }
            }.controlSize(.small).disabled(portal.changingStatus || portal.connection == .signedOut)
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.sidebar, in: RoundedRectangle(cornerRadius: Theme.radius))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.border))
    }

    private func stateTitle(_ queue: AgentQueue) -> String {
        if !queue.loggedIn { return L("Logged out") }
        if queue.paused {
            if queue.autoPaused { return L("Paused automatically") }
            return queue.pauseReasonLabel.map { L("Paused · {0}", $0) } ?? L("Paused")
        }
        switch queue.state {
        case "ringing": return L("Ringing")
        case "busy": return L("On a call")
        case "wrap_up": return L("Wrap-up")
        case "unavailable": return L("Unavailable")
        default: return L("Available")
        }
    }

    private func stateTone(_ queue: AgentQueue) -> Badge.Tone {
        if !queue.loggedIn { return .neutral }
        if queue.paused { return .warning }
        switch queue.state {
        case "ringing", "busy": return .accent
        case "unavailable": return .danger
        case "wrap_up": return .warning
        default: return .ok
        }
    }

    private func tone(_ status: AgentStatus) -> Badge.Tone {
        switch status {
        case .available: .ok
        case .paused: .warning
        case .doNotDisturb: .danger
        }
    }
}

/// One settings row for the portal: who is signed in and how the live connection is, or the way to sign in.
struct PortalSettingsRow: View {
    @EnvironmentObject private var portal: PortalModel

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "person.crop.circle.badge.checkmark").foregroundStyle(portal.isSignedIn ? Theme.accent : Theme.muted)
            VStack(alignment: .leading, spacing: 3) {
                Text(L("SIPCraft portal")).fontWeight(.medium)
                Text(subtitle).font(.system(size: 10)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 6)
            Button(portal.isSignedIn ? L("Account") : L("Sign in")) { portal.openSignIn() }
                .accessibilityIdentifier("portalSignIn")
        }
    }

    private var subtitle: String {
        guard portal.isSignedIn else { return L("Caller card, status and queues from your PBX") }
        let who = portal.profile.map { "\($0.login) · \($0.extension.number)" } ?? (portal.origin?.host ?? "")
        return "\(who) · \(portal.connectionTitle)"
    }
}

/// Sign in to the SIPCraft portal, or see and end the session (SIP-171).
struct PortalSheet: View {
    @EnvironmentObject private var portal: PortalModel
    @State private var server = ""
    @State private var login = ""
    @State private var password = ""
    @State private var working = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 13) {
                Image(systemName: "person.crop.circle").font(.system(size: 23)).foregroundStyle(Theme.accent)
                    .frame(width: 46, height: 46).background(Theme.paleAccent, in: RoundedRectangle(cornerRadius: Theme.radiusLarge))
                VStack(alignment: .leading, spacing: 5) {
                    Text(L("SIPCraft portal")).font(.system(size: 20, weight: .semibold))
                    Text(L("Your portal account brings the caller card, your status and your queues to SIPDesk."))
                        .font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }.padding(22)
            Divider()
            Group {
                if portal.isSignedIn { account } else { form }
            }.padding(22)
        }
        .frame(width: 420)
        .background(Theme.background)
        .foregroundStyle(Theme.ink)
        .tint(Theme.accent)
        .onAppear {
            server = portal.proposedServer ?? portal.settings.server ?? ""
            login = portal.settings.login ?? ""
            portal.proposedServer = nil
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 14) {
            field(L("Portal address")) {
                TextField("https://pbx.example.com", text: $server).environment(\.layoutDirection, .leftToRight)
                    .accessibilityIdentifier("portalServer")
            }
            field(L("Login")) { TextField(L("Portal login"), text: $login).environment(\.layoutDirection, .leftToRight) }
            field(L("Password")) { SecureField(L("Portal password"), text: $password).privacySensitive().onSubmit(submit) }
            Text(L("SIPDesk keeps only the portal session in Keychain, not the password. Your SIP line settings do not change."))
                .font(.system(size: 10)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            if let error {
                Text(error).font(.system(size: 11)).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button(L("Cancel")) { portal.showingSignIn = false }.keyboardShortcut(.cancelAction)
                Button(working ? L("Signing in…") : L("Sign in"), action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(working || server.isEmpty || login.isEmpty || password.isEmpty)
            }
        }
    }

    private var account: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let profile = portal.profile {
                info(L("Login"), profile.login)
                info(L("Extension"), profile.extension.displayName.isEmpty
                     ? profile.extension.number : "\(profile.extension.number) · \(profile.extension.displayName)")
            }
            info(L("Portal address"), portal.origin?.absoluteString ?? "")
            info(L("Connection"), portal.connectionTitle)
            if case .retrying(let reason) = portal.connection {
                Text(reason).font(.system(size: 10)).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
            }
            Toggle(L("Show the caller card when a call rings on my other devices"), isOn: Binding(
                get: { portal.settings.cardForOtherDevices },
                set: { portal.setCardForOtherDevices($0) }
            ))
            Divider()
            PortalLineSection()
            HStack {
                Button(L("Sign out"), role: .destructive) { portal.signOut() }
                Spacer()
                Button(L("Done")) { portal.showingSignIn = false }.keyboardShortcut(.defaultAction)
            }
        }.font(.system(size: 12))
    }

    private func submit() {
        guard !working, !server.isEmpty, !login.isEmpty, !password.isEmpty else { return }
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                try await portal.signIn(server: server, login: login, password: password)
                password = ""
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 12, weight: .medium))
            content().textFieldStyle(.roundedBorder)
        }
    }

    private func info(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(label).foregroundStyle(Theme.muted).frame(width: 110, alignment: .leading)
            Text(value).textSelection(.enabled).lineLimit(2)
            Spacer(minLength: 0)
        }
    }
}
