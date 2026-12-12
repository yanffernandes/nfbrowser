import AppKit
import SwiftUI

// swiftlint:disable identifier_name
struct Theme: Equatable {
    let colorScheme: ColorScheme

    var primary: Color {
        Color(hex: "#f3e5d6")
    }

    var primaryDark: Color {
        Color(hex: "#141414")
    }

    var accent: Color {
        colorScheme == .dark ? Color(hex: "#FF9B51") : Color(hex: "#F16D34")
    }

    var background: Color {
        colorScheme == .dark ? Color(hex: "#0F0E0E") : .white
    }

    var foreground: Color {
        colorScheme == .dark ? .white : .black
    }

    var subtleWindowBackgroundColor: Color {
        colorScheme == .dark ? self.primaryDark.opacity(0.3) : self.primary.opacity(0.3)
    }

    var solidWindowBackgroundColor: Color {
        colorScheme == .dark ? self.primaryDark : self.primary
    }

    var invertedSolidWindowBackgroundColor: Color {
        colorScheme == .dark ? self.primary : self.primaryDark
    }

    var activeTabBackground: Color {
        colorScheme == .dark ? .white.opacity(0.15) : self.primaryDark.opacity(0.8)
    }

    var mutedBackground: Color {
        colorScheme == .dark ? .white.opacity(0.17) : self.primaryDark.opacity(0.1)
    }

    var popoverBackground: Color {
        colorScheme == .dark ? Color(hex: "#242424") : .white
    }

    var popoverMutedBackground: Color {
        colorScheme == .dark ? Color(hex: "#1d1d1d") : self.primaryDark.opacity(0.1)
    }

    var mutedForeground: Color {
        .secondary
    }

    var disabledBackground: Color {
        colorScheme == .dark ? .black.opacity(0.3) : .white.opacity(0.3)
    }

    var disabledForeground: Color {
        colorScheme == .dark ? .white.opacity(0.3) : Color(.disabledControlTextColor)
    }

    var launcherMainBackground: Color {
        colorScheme == .dark ? self.popoverBackground.opacity(0.75) : .white.opacity(0.8)
    }

    var placeholder: Color {
        Color(.placeholderTextColor)
    }

    var border: Color {
        Color(.separatorColor)
    }

    var destructive: Color {
        Color(hex: "#FF6969")
    }

    var success: Color {
        Color(hex: "#93DA97")
    }

    var warning: Color {
        Color(hex: "#FFBF78")
    }

    var info: Color {
        Color(hex: "#799EFF")
    }

    /// Search engine colors
    var grok: Color {
        colorScheme == .dark ? .white : .black
    }

    var claude: Color {
        Color(hex: "#d97757")
    }

    var openai: Color {
        colorScheme == .dark ? .white : .black
    }

    var t3chat: Color {
        Color(hex: "#960971")
    }

    var perplexity: Color {
        Color(hex: "#20808D")
    }

    var reddit: Color {
        Color(hex: "#FF4500")
    }

    var x: Color {
        colorScheme == .dark ? .white : .black
    }

    var google: Color {
        .blue
    }

    var youtube: Color {
        Color(hex: "#FC0D1B")
    }

    var github: Color {
        colorScheme == .dark ? .white : Color(hex: "#181717")
    }

    /// The tab you're on: a light card of the sidebar, with the title left in its own ink.
    var sidebarCard: Color {
        colorScheme == .dark ? Color.white.opacity(0.18) : Color.white.opacity(0.96)
    }

    var sidebarCardEdge: Color {
        colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08)
    }

    var sidebarHover: Color {
        colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05)
    }

    var sidebarField: Color {
        colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.04)
    }
}

/// Short motion that eases out and does not bounce. Hover arrives at once and fades as the pointer leaves.
enum InterfaceMotion {
    static let hoverOut = Animation.easeOut(duration: 0.15)
    static let standard = Animation.easeOut(duration: 0.20)
    static let press = Animation.easeOut(duration: 0.18)

    static func hover(_ hovering: Bool) -> Animation? {
        hovering ? nil : hoverOut
    }
}

/// A quiet color for each space, stable for that space. The sidebar wears it; the page does not.
enum SpaceWash {
    private static let hues: [Double] = [0.585, 0.29, 0.11, 0.935, 0.765, 0.46, 0.055]

    static func fill(for id: UUID?, scheme: ColorScheme) -> Color {
        guard let id else {
            return scheme == .dark ? Color(hex: "#1F1F21") : Color(hex: "#E4E4E2")
        }
        let hue = hue(for: id)
        if scheme == .dark {
            return Color(hue: hue, saturation: 0.45, brightness: 0.30)
        }
        return Color(hue: hue, saturation: 0.16, brightness: 0.93)
    }

    static func accent(for id: UUID, scheme: ColorScheme) -> Color {
        let hue = hue(for: id)
        if scheme == .dark {
            return Color(hue: hue, saturation: 0.45, brightness: 0.82)
        }
        return Color(hue: hue, saturation: 0.42, brightness: 0.52)
    }

    private static func hue(for id: UUID) -> Double {
        let bytes = withUnsafeBytes(of: id.uuid) { Array($0) }
        var hash: UInt32 = 2_166_136_261
        for byte in bytes {
            hash ^= UInt32(byte)
            hash &*= 16_777_619
        }
        return hues[Int(hash % UInt32(hues.count))]
    }
}

private struct ThemeKey: EnvironmentKey {
    static let defaultValue = Theme(colorScheme: .light)  // fallback
}

extension EnvironmentValues {
    var theme: Theme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}

struct ThemeProvider: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.environment(\.theme, Theme(colorScheme: colorScheme))
    }
}
