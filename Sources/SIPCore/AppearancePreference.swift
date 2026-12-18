import Foundation

/// The colour theme of the panel, as in the SIPCraft portal: follow macOS, or always light or dark (SIP-173).
public enum AppAppearance: String, CaseIterable, Codable, Sendable {
    case system, light, dark

    public var title: String {
        switch self {
        case .system: L("System")
        case .light: L("Light")
        case .dark: L("Dark")
        }
    }
}

/// Kept apart from profiles and audio like the language, so it loads before the model boots.
public struct AppearancePreferenceStore: Sendable {
    private struct Preference: Codable, Sendable { let appearance: String }
    private let files: LocalStore
    public init(files: LocalStore) { self.files = files }
    public func load() throws -> AppAppearance {
        guard let saved = try files.load(Preference.self, from: "appearance.json") else { return .system }
        return AppAppearance(rawValue: saved.appearance) ?? .system
    }
    public func save(_ appearance: AppAppearance) throws {
        try files.save(Preference(appearance: appearance.rawValue), to: "appearance.json")
    }
}
