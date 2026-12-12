import SwiftUI

/// Press feedback that eases out and does not bounce.
struct TactileButtonStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.97

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? pressedScale : 1.0)
            .animation(InterfaceMotion.press, value: configuration.isPressed)
    }
}

/// Press feedback for toolbars and small icons.
struct TactileBarButtonStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.97

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? pressedScale : 1.0)
            .animation(InterfaceMotion.press, value: configuration.isPressed)
    }
}

/// Press feedback for cards and selection tiles.
struct TactileCardButtonStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.98

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? pressedScale : 1.0)
            .animation(InterfaceMotion.press, value: configuration.isPressed)
    }
}
