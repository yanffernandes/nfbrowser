import Foundation

struct QAPreviewContext: Hashable {
    let tabID: UUID
    let spaceID: UUID
    let engineKind: BrowserEngineKind
    let isPrivate: Bool
    private let stateID: ObjectIdentifier

    @MainActor
    init(tab: Tab, qaState: QAModeState) {
        tabID = tab.id
        spaceID = tab.container.id
        engineKind = tab.container.engineKind
        isPrivate = tab.isPrivate || tab.tabManager?.isPrivateWindow == true
        stateID = ObjectIdentifier(qaState)
    }
}
