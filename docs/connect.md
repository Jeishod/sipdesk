# Connecting SipDesk to SIPCraft or any SIP PBX

SipDesk is a standard SIP user agent (PJSIP). It registers one extension of a PBX or
one account of a SIP provider and needs no SipDesk server or account. This page lists
the settings for [SIPCraft](https://github.com/Jeishod/sipcraft) and for other
platforms. Every field below is in **Settings → Profiles → Add profile**.

## SIPCraft

Ask the SIPCraft administrator for the extension number, its SIP password and the
server address. The SIP password is the extension secret, not the portal password.

| Field | Value |
|-------|-------|
| Server | The SIPCraft host, for example `pbx.example.com`. If your tenant has its own SIP domain, enter that domain here and the host in **Outbound proxy**. |
| Transport and port | **TLS, 5061** when the server has a TLS certificate (the usual case). Otherwise **UDP, 5060**. TCP is off on SIPCraft unless the administrator turned it on. |
| Username | The extension's SIP username, usually its number, for example `1001` (without `@server`). |
| Auth username | Empty. |
| Password | The extension SIP secret. |
| Voice encryption | **SRTP if supported** with TLS. Choose **SRTP only** when the extension's SRTP policy is `required`. SIPCraft refuses SRTP keys over UDP for such an extension. |
| DTMF | RTP · RFC 4733. |
| STUN / ICE | Not needed. SIPCraft relays the call audio and learns your address from the first packet. |

Good to know:

- Ten wrong passwords from one IP address within a minute ban that address on the
  SIPCraft server for 15 minutes (default settings). If SipDesk stays **Offline**
  after a password change, check the password before retrying many times; the
  administrator can lift a ban.
- With a self-signed or private-CA certificate on the server, trust that CA in
  macOS Keychain Access first. SipDesk has no "ignore certificate" option.
- SipDesk, the SIPCraft portal phone and a desk phone can be registered on the same
  extension at once; an incoming call rings all of them, up to the extension's
  device limit (`max_contacts`).

## Other PBXs and SIP providers

SipDesk works with any server that accepts a normal SIP REGISTER with digest
authentication: Asterisk / FreePBX, FreeSWITCH, 3CX, Kamailio / OpenSIPS based
platforms, cloud PBXs and SIP trunking providers that offer user accounts.

| Field | Where to find it |
|-------|------------------|
| Server, port | The registrar or SIP domain from the provider. Ports are usually 5060 (UDP/TCP) and 5061 (TLS). |
| Username | The SIP user or extension. |
| Auth username | Only if the provider gives an auth ID that differs from the user (3CX and many providers do). |
| Outbound proxy | Only if the provider names a proxy separate from the domain. |
| Transport | What the provider supports; prefer TLS. |
| Voice encryption | SRTP needs TLS. Use it if the provider supports SDES-SRTP. |
| STUN / ICE | Only behind NAT where the provider does not relay audio, and only with a STUN server you trust. |
| Codecs | SipDesk offers G.722, G.711 μ-law and A-law. Opus and G.729 are not supported. |

## Check the line

1. Save the profile and connect. The status must turn **Online**.
2. Make a test call and check that both sides hear each other.
3. If the status stays **Offline**, open **Session diagnostics** in Settings: `401`/`403`
   mean wrong credentials, a timeout usually means a wrong port, transport or a
   firewall, and a TLS error means the server certificate is not trusted.
