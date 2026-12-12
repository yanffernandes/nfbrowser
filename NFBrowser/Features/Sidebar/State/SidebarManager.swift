import SwiftUI

enum SidebarPosition: String, Hashable {
    case primary
    case secondary
}

@MainActor
class SidebarManager: ObservableObject {
    @AppStorage("ui.sidebar.hidden") var isSidebarHidden: Bool = false
    @AppStorage("ui.sidebar.position") var sidebarPosition: SidebarPosition = .primary

    @Published var primaryFraction = FractionHolder.usingUserDefaults(0.24, key: "ui.sidebar.fraction.primary")
    @Published var secondaryFraction = FractionHolder.usingUserDefaults(0.24, key: "ui.sidebar.fraction.secondary")
    @Published var hiddenSidebar = SideHolder.usingUserDefaults(key: "ui.sidebar.visibility")

    init() {
        let saved = UserDefaults.standard.value(forKey: "ui.sidebar.fraction.primary") as? CGFloat
        if saved == nil || (saved ?? 0) < 0.20 {
            UserDefaults.standard.set(0.24, forKey: "ui.sidebar.fraction.primary")
            primaryFraction.value = 0.24
        }
    }

    var currentFraction: FractionHolder {
        sidebarPosition == .primary ? primaryFraction : secondaryFraction
    }

    func updateSidebarHidden() {
        isSidebarHidden = hiddenSidebar.side == .primary || hiddenSidebar.side == .secondary
    }

    func toggleSidebar() {
        let targetSide = sidebarPosition == .primary ? SplitSide.primary : .secondary
        withAnimation(InterfaceMotion.standard) {
            hiddenSidebar.side = (hiddenSidebar.side == targetSide) ? nil : targetSide
            updateSidebarHidden()
        }
    }

    func toggleSidebarPosition() {
        let isCurrentSidebarHidden = hiddenSidebar.side == (sidebarPosition == .primary ? .primary : .secondary)
        sidebarPosition = sidebarPosition == .primary ? .secondary : .primary
        if isCurrentSidebarHidden {
            hiddenSidebar.side = sidebarPosition == .primary ? .primary : .secondary
        }
    }
}
