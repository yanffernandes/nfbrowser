import SwiftUI

enum SidebarPosition: String, Hashable {
    case primary
    case secondary

    var edge: Edge {
        self == .primary ? .leading : .trailing
    }

    var alignment: Alignment {
        self == .primary ? .leading : .trailing
    }

    var direction: CGFloat {
        self == .primary ? 1 : -1
    }
}

enum SidebarStyle {
    case standard, narrow, icons

    init(width: CGFloat) {
        self = width < 112 ? .icons : width < 200 ? .narrow : .standard
    }
}

extension EnvironmentValues {
    @Entry var sidebarStyle: SidebarStyle = .standard
    @Entry var needsWindowControls = false
}

@MainActor
final class SidebarManager: ObservableObject {
    @Published private(set) var isSidebarHidden: Bool
    @Published private(set) var sidebarPosition: SidebarPosition
    @Published private var preferredWidth: CGFloat?

    private let defaults: UserDefaults
    private static let defaultFraction: CGFloat = 0.24
    private var legacyFraction: CGFloat = defaultFraction

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isSidebarHidden = defaults.bool(forKey: "ui.sidebar.hidden")
        sidebarPosition = SidebarPosition(rawValue: defaults.string(forKey: "ui.sidebar.position") ?? "") ?? .primary
        loadWidth()
    }

    private var widthKey: String {
        "ui.sidebar.width.\(sidebarPosition.rawValue)"
    }

    private func loadWidth() {
        let fraction = defaults.double(forKey: "ui.sidebar.fraction.\(sidebarPosition.rawValue)")
        legacyFraction = fraction > 0 && fraction < 1 ? CGFloat(fraction) : Self.defaultFraction
        let saved = (defaults.object(forKey: widthKey) as? NSNumber)?.doubleValue
        preferredWidth = saved.flatMap { $0.isFinite && $0 >= 0 ? CGFloat($0) : nil }
    }

    /// Fit temporarily smaller windows without overwriting the last deliberate resize.
    func width(in available: CGFloat, translation: CGFloat = 0) -> CGFloat {
        guard available.isFinite, available > 0 else { return 0 }
        let start = min(preferredWidth ?? available * legacyFraction, available)
        guard translation.isFinite else { return start }
        return min(available, max(0, start + sidebarPosition.direction * translation))
    }

    func finishResize(translation: CGFloat, in available: CGFloat) {
        guard translation.isFinite, translation != 0, available.isFinite, available > 0 else { return }
        save(width: width(in: available, translation: translation))
    }

    func resetWidth(in available: CGFloat) {
        guard available.isFinite, available > 0 else { return }
        save(width: available * Self.defaultFraction)
    }

    private func save(width: CGFloat) {
        preferredWidth = width
        defaults.set(Double(width), forKey: widthKey)
    }

    func toggleSidebar() {
        withAnimation(InterfaceMotion.standard) {
            isSidebarHidden.toggle()
            defaults.set(isSidebarHidden, forKey: "ui.sidebar.hidden")
        }
    }

    func toggleSidebarPosition() {
        sidebarPosition = sidebarPosition == .primary ? .secondary : .primary
        defaults.set(sidebarPosition.rawValue, forKey: "ui.sidebar.position")
        loadWidth()
    }
}
