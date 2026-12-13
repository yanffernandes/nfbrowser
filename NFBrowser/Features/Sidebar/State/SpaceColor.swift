import SwiftUI

/// Presets follow the system appearance. A custom color is the actual sRGB sidebar background.
enum SpaceColor: Equatable {
    case automatic
    case preset(Preset)
    case custom(String)

    enum Preset: String, CaseIterable {
        case graphite, blue, teal, green, amber, coral, rose, violet

        var swatch: Color {
            switch self {
            case .graphite: Color(hex: "#747783")
            case .blue: Color(hex: "#397EDF")
            case .teal: Color(hex: "#138E90")
            case .green: Color(hex: "#4B9453")
            case .amber: Color(hex: "#D99827")
            case .coral: Color(hex: "#E56A43")
            case .rose: Color(hex: "#DB5382")
            case .violet: Color(hex: "#8D64CE")
            }
        }
    }

    init(storedValue: String?) {
        if let storedValue, let preset = Preset(rawValue: storedValue) {
            self = .preset(preset)
        } else if let storedValue, storedValue.count == 7, storedValue.first == "#",
                  storedValue.dropFirst().allSatisfy(\.isHexDigit)
        {
            self = .custom(storedValue.uppercased())
        } else {
            self = .automatic
        }
    }

    var storedValue: String? {
        switch self {
        case .automatic: nil
        case let .preset(preset): preset.rawValue
        case let .custom(hex): hex
        }
    }

    var label: String {
        switch self {
        case .automatic: "Automatic"
        case let .preset(preset): preset.rawValue.capitalized
        case let .custom(hex): hex
        }
    }

    func fill(for id: UUID?, scheme: ColorScheme) -> Color {
        guard let id else { return SpaceWash.fill(for: nil, scheme: scheme) }
        switch self {
        case .automatic:
            return SpaceWash.fill(for: id, scheme: scheme)
        case let .preset(preset):
            return scheme == .dark
                ? preset.swatch.mix(with: Color(hex: "#16191E"), by: 0.71)
                : preset.swatch.mix(with: Color(hex: "#FBFAF9"), by: 0.80)
        case let .custom(hex):
            return Color(hex: hex)
        }
    }

    func accent(for id: UUID, scheme: ColorScheme) -> Color {
        switch self {
        case .automatic:
            return SpaceWash.accent(for: id, scheme: scheme)
        case let .preset(preset):
            return preset.swatch.mix(with: scheme == .dark ? .white : .black, by: 0.36)
        case .custom:
            return sidebarScheme(for: scheme) == .dark ? .white : .black
        }
    }

    /// Choose the more legible of black and white without changing the web page or app appearance.
    func sidebarScheme(for scheme: ColorScheme) -> ColorScheme {
        guard case let .custom(hex) = self, let rgb = UInt32(hex.dropFirst(), radix: 16) else { return scheme }
        func linear(_ component: UInt32) -> Double {
            let value = Double(component & 255) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(rgb >> 16) + 0.7152 * linear(rgb >> 8) + 0.0722 * linear(rgb)
        return luminance < 0.179 ? .dark : .light
    }
}

/// Sidebar views should only redraw on appearance changes, never on background privacy or filter updates.
@MainActor
final class SpaceColorStore: ObservableObject {
    static let shared = SpaceColorStore()
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    nonisolated static func key(for id: UUID) -> String {
        "settings.container.\(id.uuidString).sidebarColor"
    }

    func color(for id: UUID) -> SpaceColor {
        SpaceColor(storedValue: defaults.string(forKey: Self.key(for: id)))
    }

    func set(_ value: SpaceColor, for id: UUID) {
        guard value != color(for: id) else { return }
        objectWillChange.send()
        defaults.set(value.storedValue, forKey: Self.key(for: id))
    }
}
