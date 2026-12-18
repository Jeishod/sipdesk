import Foundation

/// What a link opened in SipDesk asks for (SIP-172): `sip:` / `sips:` / `tel:` numbers, and the app's own `sipdesk://`
/// links that the SIPCraft portal and other apps open.
///
/// | Link | Action |
/// |---|---|
/// | `sip:1002@pbx.example.com`, `sips:…`, `tel:+44…` | put the address in the dialer |
/// | `sipdesk://dial?to=<number or SIP address>` (also `sipdesk://call?to=…`) | put it in the dialer |
/// | `sipdesk://open` | open the SipDesk panel |
/// | `sipdesk://portal?url=<https portal address>` | open the portal sign-in with the address filled in |
///
/// A link never places a call on its own: the user checks the number and presses Call. A link is text from another app
/// or a web page, so its target is checked like a typed one and a link that does not parse is refused.
public enum AppLink: Equatable, Sendable {
    case dial(String)
    case open
    case portalSignIn(URL)

    public static let scheme = "sipdesk"

    public init?(_ url: URL) {
        guard let scheme = url.scheme?.lowercased() else { return nil }
        switch scheme {
        case "sip", "sips", "tel":
            guard let target = Self.target(url.absoluteString) else { return nil }
            self = .dial(target)
        case Self.scheme:
            guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
            // `sipdesk://dial?…` has the action as its host; `sipdesk:dial?…` as its path.
            let action = (parts.host ?? parts.path).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let query = parts.queryItems ?? []
            guard Set(query.map(\.name)).count == query.count else { return nil }
            func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
            switch action {
            case "dial", "call":
                guard let raw = value("to"), let target = Self.target(raw) else { return nil }
                self = .dial(target)
            case "open", "":
                self = .open
            case "portal":
                guard let raw = value("url"), let origin = try? PortalClient.origin(from: raw) else { return nil }
                self = .portalSignIn(origin)
            default:
                return nil
            }
        default:
            return nil
        }
    }

    /// A dial target from a link: at most 256 characters, no control characters or SIP header syntax.
    static func target(_ raw: String) -> String? {
        let value = raw.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty, value.count <= 256,
              !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              !value.contains(where: { "<>\"\\".contains($0) }) else { return nil }
        let lower = value.lowercased()
        if lower.hasPrefix("sip:") || lower.hasPrefix("sips:") || lower.hasPrefix("tel:") { return value }
        // A bare target is a number or user@host as the dialer accepts it.
        let allowed = CharacterSet(charactersIn: "0123456789+*#()-. ").union(.letters).union(CharacterSet(charactersIn: "@_:[]"))
        guard value.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        return value
    }
}
