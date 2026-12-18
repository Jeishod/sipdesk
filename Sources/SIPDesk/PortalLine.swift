import AppKit
import SwiftUI
import SIPCore

/// The SIP line SipDesk got from the portal (SIP-170): which profile it is and which portal device holds its login, so a
/// second "Use my portal line" replaces it instead of adding another, and removing the profile revokes the device.
struct PortalLineLink: Codable, Equatable, Sendable {
    var origin: String
    var deviceID: String
    var accountID: UUID
}

@MainActor
enum PortalLineStore {
    static let filename = "portal-line.json"

    static func load() -> PortalLineLink? { try? LocalStore().load(PortalLineLink.self, from: filename) }

    static func save(_ link: PortalLineLink?) {
        guard let store = try? LocalStore() else { return }
        if let link { try? store.save(link, to: filename) }
        else { try? store.delete(filename) }
    }
}

extension SoftphoneModel {
    /// The name the device gets in the portal: the Mac's name, so the user recognises it in the list.
    static var portalDeviceName: String {
        let host = Host.current().localizedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return String((host.isEmpty ? "SipDesk" : "SipDesk · \(host)").prefix(64))
    }

    var portalLine: PortalLineLink? { PortalLineStore.load() }

    /// Asks the portal for a SIP login of this Mac's own, saves it as the active profile (password in Keychain) and
    /// connects. An earlier portal line of this SipDesk is replaced: same profile, new login, the old device revoked.
    func usePortalLine() async throws {
        guard let client = portal.sessionClient, let origin = portal.origin else { throw PortalError.signInRequired }
        guard portal.profile?.allows(PortalClient.devicesScope) != false else {
            throw ConfigurationError(L("Your portal account may not add devices. Ask the administrator to allow phones and apps."))
        }
        guard canConfigure else { throw ConfigurationError(L("End the current call first.")) }
        let previous = PortalLineStore.load()
        let reuse = previous.flatMap { link in profiles.first { $0.id == link.accountID }?.id }
        let created = try await client.createDevice(name: Self.portalDeviceName)
        do {
            let account = try created.sip.account(name: L("Portal line"), id: reuse ?? UUID())
            try await saveAccount(account, password: created.sip.password, connectAfterSaving: true)
            PortalLineStore.save(PortalLineLink(origin: origin.absoluteString, deviceID: created.device.id, accountID: account.id))
        } catch {
            // Nothing uses the new login: take it back so the portal list does not fill up with dead devices.
            try? await client.revokeDevice(id: created.device.id)
            throw error
        }
        if let previous, previous.origin == origin.absoluteString, previous.deviceID != created.device.id {
            try? await client.revokeDevice(id: previous.deviceID)
        }
    }

    /// The profile `accountID` was removed: revoke its portal device (best effort; the portal user can remove it too).
    func forgetPortalLine(accountID: UUID) {
        guard let link = PortalLineStore.load(), link.accountID == accountID else { return }
        PortalLineStore.save(nil)
        guard let client = portal.sessionClient, portal.origin?.absoluteString == link.origin else { return }
        Task { try? await client.revokeDevice(id: link.deviceID) }
    }
}

/// "SIP line from the portal" in the portal sheet: one button instead of typing server, user name and password.
struct PortalLineSection: View {
    @EnvironmentObject private var model: SoftphoneModel
    @EnvironmentObject private var portal: PortalModel
    @State private var working = false
    @State private var error: String?
    @State private var done = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("SIP line")).font(.system(size: 12, weight: .semibold))
            Text(model.portalLine == nil
                 ? L("SIPDesk can get a SIP login of its own from the portal: no server, user name or password to type. You can remove it in the portal at any time.")
                 : L("This Mac uses a SIP login from the portal. Getting a new one replaces it."))
                .font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            if let error {
                Text(error).font(.system(size: 11)).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true)
            } else if done {
                Text(L("Line saved. SIPDesk is connecting.")).font(.system(size: 11)).foregroundStyle(Theme.ok)
            }
            Button(working ? L("Getting the line…") : (model.portalLine == nil ? L("Use my portal line") : L("Get a new line")), action: run)
                .disabled(working || !model.canConfigure || portal.profile?.allows(PortalClient.devicesScope) == false)
        }
    }

    private func run() {
        guard !working else { return }
        working = true
        error = nil
        done = false
        Task {
            defer { working = false }
            do {
                try await model.usePortalLine()
                done = true
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
