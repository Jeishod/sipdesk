import Foundation
import Testing
@testable import SIPCore

// SIP-170: the SIP line SipDesk gets from the portal (SIPCraft SIP-157).

@Test func decodesTheCreatedDevice() throws {
    let created = try JSONDecoder().decode(PortalDeviceCreated.self, from: Data("""
    {"device":{"id":"0193a1b2-4c5d-7e6f-8a9b-0c1d2e3f4a51","extension_id":"e","name":"SipDesk · Mac","sip_username":"dv-3f9a0c41d2e87b6a5c10",
    "account_id":null,"created_at":"2026-12-18T10:15:00Z"},
    "sip":{"username":"dv-3f9a0c41d2e87b6a5c10","password":"s3cret","number":"1001","display_name":"Ana","domain":"acme.example.com",
    "server":"acme.example.com","transport":"udp"},"provision":{"path":"/api/v0/me/provision/x","expires_in":600}}
    """.utf8))
    #expect(created.device.sipUsername == "dv-3f9a0c41d2e87b6a5c10")
    #expect(created.sip.password == "s3cret")
    #expect(created.sip.displayName == "Ana")
}

private func sip(server: String, transport: String = "udp") -> PortalDeviceSIP {
    PortalDeviceSIP(username: "dv-3f9a0c41d2e87b6a5c10", password: "s3cret", number: "1001", displayName: "Ana",
                    domain: "acme.example.com", server: server, transport: transport)
}

@Test func theLineRegistersAsTheExtensionWithTheDeviceLogin() throws {
    let account = try sip(server: "acme.example.com").account(name: "Portal line")
    #expect(account.server == "acme.example.com")
    #expect(account.port == 5060)
    #expect(account.username == "1001")
    #expect(account.authUsername == "dv-3f9a0c41d2e87b6a5c10")
    #expect(account.authenticationUser == "dv-3f9a0c41d2e87b6a5c10")
    #expect(account.outboundProxy.isEmpty)
    #expect(account.transport == .udp)
    #expect(account.connectOnLaunch)
    #expect(account.identityURI == "\"Ana\" <sip:1001@acme.example.com>")
}

@Test func aPortOnTheDomainIsTheRegistrarPort() throws {
    let account = try sip(server: "acme.example.com:5070", transport: "tcp").account(name: "Portal line")
    #expect(account.port == 5070)
    #expect(account.transport == .tcp)
    #expect(account.outboundProxy.isEmpty)
}

@Test func anotherServerIsTheOutboundProxy() throws {
    let id = UUID()
    let account = try sip(server: "sip.example.com:5061", transport: "tls").account(name: "Portal line", id: id)
    #expect(account.id == id)
    #expect(account.server == "acme.example.com")
    #expect(account.port == 5061)
    #expect(account.outboundProxy == "sip.example.com:5061")
    #expect(account.mediaEncryption == .disabled)
}

@Test func anUnknownTransportIsRefused() {
    #expect(throws: PortalError.invalidResponse) { _ = try sip(server: "acme.example.com", transport: "sctp").account(name: "x") }
}
