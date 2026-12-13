import AppKit
@testable import NFBrowser
import SwiftData
import SwiftUI
import Testing

@MainActor
struct SidebarCustomizationTests {
    private let suite = "org.nflab.tests.sidebar.\(UUID().uuidString)"

    private func preferences() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: suite))
    }

    @Test func smallLegacyFractionIsHonoredUntilAnExplicitDrag() throws {
        let defaults = try preferences()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(0.135, forKey: "ui.sidebar.fraction.primary")
        let sidebar = SidebarManager(defaults: defaults)
        #expect(sidebar.width(in: 1000) == 135)
        #expect(sidebar.width(in: 1000, translation: -60) == 75)
        #expect(sidebar.width(in: 1000, translation: -61) == 74)
        #expect(defaults.object(forKey: "ui.sidebar.width.primary") == nil)
        sidebar.finishResize(translation: -61, in: 1000)

        let reopened = try SidebarManager(defaults: preferences())
        #expect(reopened.width(in: 1800) == 74)
        #expect(reopened.width(in: 55) == 55)
        #expect(reopened.width(in: 920) == 74)
    }

    @Test func dockedAndFloatingShareWidthsButLeftAndRightAreIndependent() throws {
        let defaults = try preferences()
        defer { defaults.removePersistentDomain(forName: suite) }
        let sidebar = SidebarManager(defaults: defaults)
        sidebar.finishResize(translation: 430, in: 1000)
        #expect(sidebar.width(in: 1000) == 670)
        sidebar.toggleSidebar()
        #expect(sidebar.isSidebarHidden)
        #expect(sidebar.width(in: 1550) == 670)
        sidebar.finishResize(translation: -470.5, in: 1550)
        sidebar.toggleSidebarPosition()
        #expect(sidebar.sidebarPosition == .secondary)
        sidebar.finishResize(translation: 160, in: 1000)
        let reopened = try SidebarManager(defaults: preferences())
        #expect(reopened.isSidebarHidden)
        #expect(reopened.sidebarPosition == .secondary)
        #expect(reopened.width(in: 1200) == 80)
        reopened.toggleSidebar()
        #expect(reopened.width(in: 1000) == 80)
        reopened.toggleSidebarPosition()
        #expect(reopened.width(in: 1000) == 199.5)
    }

    @Test func bothWindowEdgesAreReachableAndResettable() throws {
        let defaults = try preferences()
        defer { defaults.removePersistentDomain(forName: suite) }
        let sidebar = SidebarManager(defaults: defaults)
        sidebar.finishResize(translation: -1234, in: 1000)
        #expect(SidebarManager(defaults: defaults).width(in: 1080) == 0)
        sidebar.finishResize(translation: 1234, in: 1000)
        #expect(sidebar.width(in: 1000) == 1000)
        sidebar.resetWidth(in: 1000)
        #expect(SidebarManager(defaults: defaults).width(in: 1080) == 240)
        sidebar.finishResize(translation: 20, in: 0)
        sidebar.finishResize(translation: .nan, in: 1000)
        #expect(sidebar.width(in: 1000) == 240)
        #expect(sidebar.width(in: .infinity) == 0)
    }

    @Test func invalidPreferencesFallBackToAnAvailableLayout() throws {
        let defaults = try preferences()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(-25, forKey: "ui.sidebar.width.primary")
        defaults.set(125, forKey: "ui.sidebar.fraction.primary")
        #expect(SidebarManager(defaults: defaults).width(in: 1000) == 240)
        #expect(SidebarStyle(width: 54) == .icons)
        #expect(SidebarStyle(width: 160) == .narrow)
        #expect(SidebarStyle(width: 280) == .standard)
    }

    @Test func colorsPersistIndependentlyAndAutomaticRemovesOnlyThatOverride() throws {
        let defaults = try preferences()
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = UUID()
        let second = UUID()
        let colors = SpaceColorStore(defaults: defaults)
        #expect(colors.color(for: first) == .automatic)
        colors.set(.preset(.rose), for: first)
        colors.set(.custom("#701A58"), for: second)
        let reopened = try SpaceColorStore(defaults: preferences())
        #expect(reopened.color(for: first) == .preset(.rose))
        #expect(reopened.color(for: second) == .custom("#701A58"))
        reopened.set(.automatic, for: first)
        #expect(defaults.object(forKey: SpaceColorStore.key(for: first)) == nil)
        #expect(reopened.color(for: second) == .custom("#701A58"))
    }

    @Test func customColorsAreExactReadableAndIgnoredInPrivateWindows() {
        let id = UUID()
        let light = SpaceColor(storedValue: "#ffe0ee")
        let dark = SpaceColor(storedValue: "#420c18")
        #expect(light.sidebarScheme(for: .dark) == .light)
        #expect(dark.sidebarScheme(for: .light) == .dark)
        #expect(light.fill(for: id, scheme: .dark).toHex() == "#FFE0EE")
        #expect(dark.fill(for: id, scheme: .light).toHex() == "#420C18")
        #expect(light.fill(for: nil, scheme: .dark) == SpaceColor.automatic.fill(for: nil, scheme: .dark))
        #expect(SpaceColor(storedValue: "unknown") == .automatic)
        #expect(SpaceColor(storedValue: "#ZZZZZZ") == .automatic)
        for preset in SpaceColor.Preset.allCases {
            let choice = SpaceColor.preset(preset)
            #expect(SpaceColor(storedValue: choice.storedValue) == choice)
            #expect(choice.fill(for: id, scheme: .dark) != choice.fill(for: id, scheme: .light))
        }
    }

    @Test func editingAnExistingSpaceKeepsTabsAndAppliesChangesOnlyOnSave() throws {
        let store = try ModelConfiguration.createNFBrowserContainer(isPrivate: true)
        let context = ModelContext(store)
        let manager = TabManager(modelContainer: store, modelContext: context, mediaController: MediaController())
        var draft = SpaceDraft()
        defer { SettingsStore.shared.removeContainerSettings(for: draft.id) }
        draft.name = "  Research  "
        draft.icon = "books.vertical.fill"
        draft.color = .preset(.blue)
        try draft.save(in: manager)
        let space = try #require(manager.activeContainer)
        #expect(space.id == draft.id)
        #expect(space.name == "Research")
        #expect(space.systemImage == draft.icon)
        #expect(SpaceDraft(space).color == .preset(.blue))
        let tab = try Tab(
            url: #require(URL(string: "about:blank")), title: "Saved", container: space,
            type: .normal, order: 0, isPrivate: true
        )
        context.insert(tab)
        manager.activeTab = tab
        try context.save()
        var edit = SpaceDraft(space)
        edit.name = "  "
        edit.color = .custom("#332211")
        #expect(throws: SpaceDraft.SaveError.invalidName) { try edit.save(in: manager) }
        #expect(SpaceDraft(space).color == .preset(.blue))
        #expect(space.name == "Research")
        edit.name = "Reading"
        try edit.save(in: manager)
        #expect(manager.activeTab?.id == tab.id)
        #expect(space.tabs.map(\.id) == [tab.id])
        #expect(SpaceDraft(space).color == .custom("#332211"))
        #expect(SpaceDraft(space).name == "Reading")
        SettingsStore.shared.removeContainerSettings(for: space.id)
        #expect(SpaceDraft(space).color == .automatic)
    }
}
