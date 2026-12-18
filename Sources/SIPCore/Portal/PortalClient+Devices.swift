import Foundation

// SIP-170: SipDesk gets a SIP login of its own from the portal (SIPCraft SIP-157, docs/portal.md#devices), so the user
// never types the SIP server, user name or password and the extension's own SIP secret is never needed.

/// A device of the user's extension with SIP credentials of its own (`GET /api/v0/me/devices`). Never carries a secret.
public struct PortalDevice: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var sipUsername: String
    public var createdAt: String

    public init(id: String, name: String, sipUsername: String, createdAt: String) {
        self.id = id
        self.name = name
        self.sipUsername = sipUsername
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id, name
        case sipUsername = "sip_username"
        case createdAt = "created_at"
    }
}

/// What a new device registers with. The password is returned once, when the device is added.
public struct PortalDeviceSIP: Codable, Equatable, Sendable {
    /// Digest user name of the device (`dv-…`), not the extension's.
    public var username: String
    public var password: String
    /// The extension number: the user part of the address of record.
    public var number: String
    public var displayName: String
    /// The SIP domain (digest realm, host of the address of record).
    public var domain: String
    /// `host[:port]` to send to.
    public var server: String
    /// `udp`, `tcp` or `tls`.
    public var transport: String

    public init(username: String, password: String, number: String, displayName: String, domain: String,
                server: String, transport: String) {
        self.username = username
        self.password = password
        self.number = number
        self.displayName = displayName
        self.domain = domain
        self.server = server
        self.transport = transport
    }

    enum CodingKeys: String, CodingKey {
        case username, password, number, domain, server, transport
        case displayName = "display_name"
    }

    /// The SipDesk profile for this login: registers as the extension number at the tenant's domain with the device's
    /// digest user name. When the server to send to is not the domain itself, it becomes the outbound proxy.
    public func account(name: String, id: UUID = UUID()) throws -> SIPAccount {
        guard let transport = SIPTransport(rawValue: transport.lowercased()) else {
            throw PortalError.invalidResponse
        }
        let domain = try SIPAddress.validatedHost(domain)
        let (host, port) = try SIPAddress.hostAndPort(server)
        var account = SIPAccount(
            id: id, name: name, displayName: displayName, server: domain, port: transport.defaultPort,
            username: number, authUsername: username, transport: transport,
            connectOnLaunch: true
        )
        if host.lowercased() == domain.lowercased() {
            account.port = port ?? transport.defaultPort
        } else {
            account.outboundProxy = port.map { "\(host):\($0)" } ?? host
        }
        return try account.validated()
    }
}

/// The answer of `POST /api/v0/me/devices`.
public struct PortalDeviceCreated: Codable, Equatable, Sendable {
    public var device: PortalDevice
    public var sip: PortalDeviceSIP

    public init(device: PortalDevice, sip: PortalDeviceSIP) {
        self.device = device
        self.sip = sip
    }
}

struct PortalDevices: Codable, Sendable {
    var items: [PortalDevice]
}

extension PortalClient {
    /// Scope a portal account needs to manage its devices.
    public static let devicesScope = "me:devices"

    /// `GET /api/v0/me/devices`.
    public func devices() async throws -> [PortalDevice] {
        try await get("api/v0/me/devices", as: PortalDevices.self).items
    }

    /// `POST /api/v0/me/devices {"name"}`: a new device with SIP credentials of its own. `name` is cut to 64 characters.
    public func createDevice(name: String) async throws -> PortalDeviceCreated {
        let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64))
        guard !trimmed.isEmpty else { throw PortalError.invalidResponse }
        let data = try await send("POST", "api/v0/me/devices", body: try JSONEncoder().encode(["name": trimmed]))
        return try Self.decode(PortalDeviceCreated.self, from: data)
    }

    /// `DELETE /api/v0/me/devices/{id}`. A device that is already gone counts as revoked.
    public func revokeDevice(id: String) async throws {
        guard UUID(uuidString: id) != nil else { throw PortalError.invalidResponse }
        do { _ = try await send("DELETE", "api/v0/me/devices/\(id.lowercased())", body: nil) }
        catch PortalError.server(404) { return }
    }
}
