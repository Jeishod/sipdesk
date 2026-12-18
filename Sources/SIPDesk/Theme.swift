import AppKit
import SwiftUI
import SIPCore

/// Colours of the app, taken from the SIPCraft portal UI kit (`DesignTokens`, SIP-173). Every colour follows the light
/// or dark appearance of the view that draws it, so the panel switches with the theme choice without rebuilding.
enum Theme {
    static let ink = Color(token: DesignTokens.text)
    static let muted = Color(token: DesignTokens.muted)
    static let accent = Color(token: DesignTokens.accent)
    static let accentText = Color(token: DesignTokens.accentText)
    static let paleAccent = Color(token: DesignTokens.accentSoft)
    static let background = Color(token: DesignTokens.bg)
    static let border = Color(token: DesignTokens.line)
    static let sidebar = Color(token: DesignTokens.panel)
    static let panel2 = Color(token: DesignTokens.panel2)
    static let sidebarText = Color(token: DesignTokens.text2)
    static let ok = Color(token: DesignTokens.ok)
    static let okSoft = Color(token: DesignTokens.okSoft)
    static let danger = Color(token: DesignTokens.danger)
    static let dangerSoft = Color(token: DesignTokens.dangerSoft)
    static let warning = Color(token: DesignTokens.warn)
    static let warningSoft = Color(token: DesignTokens.warnSoft)
    static let offline = Color(token: DesignTokens.offline)

    static let radiusSmall = DesignTokens.radiusS
    static let radius = DesignTokens.radius
    static let radiusLarge = DesignTokens.radiusL
}

extension NSColor {
    /// A colour that resolves to the token's light or dark value for the appearance it is drawn in.
    convenience init(token: DesignTokens.Pair) {
        self.init(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(hex: dark ? token.dark : token.light)
        }
    }

    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                  blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

extension Color {
    init(token: DesignTokens.Pair) { self.init(nsColor: NSColor(token: token)) }

    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 255) / 255,
                  green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255, opacity: 1)
    }
}

extension AppAppearance {
    /// The AppKit appearance for windows and popovers; nil follows macOS.
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    /// The SwiftUI scheme; nil follows macOS.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

struct Card<Content: View>: View {
    var padding: CGFloat = 22
    @ViewBuilder var content: Content

    var body: some View {
        content.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.sidebar, in: RoundedRectangle(cornerRadius: Theme.radius))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.border, lineWidth: 1))
    }
}

struct ActionButtonStyle: ButtonStyle {
    var color: Color = Theme.accent
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 14, weight: .semibold))
            .foregroundStyle(enabled ? Theme.accentText : Theme.muted)
            .frame(maxWidth: .infinity).frame(height: 46)
            .background(enabled ? color.opacity(configuration.isPressed ? 0.8 : 1) : Theme.border,
                        in: RoundedRectangle(cornerRadius: Theme.radiusSmall + 2))
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
    }
}

/// A small coloured label, like `.badge` of the portal kit.
struct Badge: View {
    enum Tone { case ok, warning, danger, accent, neutral }
    let text: String
    var tone: Tone = .neutral

    var body: some View {
        Text(text).font(.system(size: 10, weight: .semibold)).lineLimit(1)
            .foregroundStyle(foreground).padding(.horizontal, 7).padding(.vertical, 3)
            .background(background, in: Capsule())
    }

    private var foreground: Color {
        switch tone {
        case .ok: Theme.ok
        case .warning: Theme.warning
        case .danger: Theme.danger
        case .accent: Theme.accent
        case .neutral: Theme.muted
        }
    }

    private var background: Color {
        switch tone {
        case .ok: Theme.okSoft
        case .warning: Theme.warningSoft
        case .danger: Theme.dangerSoft
        case .accent: Theme.paleAccent
        case .neutral: Theme.panel2
        }
    }
}

struct ConnectionBadge: View {
    let state: ConnectionState

    private var color: Color {
        switch state {
        case .online: Theme.ok
        case .connecting: Theme.warning
        case .failed: Theme.danger
        case .offline: Theme.offline
        }
    }

    var body: some View {
        HStack(spacing: 7) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(state.title).font(.system(size: 12, weight: .medium))
        }
        .foregroundStyle(color).padding(.horizontal, 12).padding(.vertical, 8)
        .background(color.opacity(0.075), in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

struct EmptyState: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 25, weight: .light)).foregroundStyle(Theme.muted)
                .frame(width: 56, height: 56).background(Theme.panel2, in: RoundedRectangle(cornerRadius: Theme.radiusLarge))
            Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.ink)
            Text(detail).font(.system(size: 12)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity).padding(.vertical, 15)
    }
}
