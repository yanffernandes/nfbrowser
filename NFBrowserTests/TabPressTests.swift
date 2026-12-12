@testable import NFBrowser
import Testing

struct TabPressTests {
    @Test func jitterWhileTheButtonIsDownStaysAClick() {
        let drag = TabPress.isDrag(moved: 14, elapsed: 0.05, stillDown: true, canDrag: true)
        #expect(!drag)
    }

    @Test func aHeldMoveStartsADrag() {
        let drag = TabPress.isDrag(moved: 20, elapsed: 0.2, stillDown: true, canDrag: true)
        #expect(drag)
    }

    @Test func releasingTheButtonIsAClick() {
        let drag = TabPress.isDrag(moved: 40, elapsed: 0.4, stillDown: false, canDrag: true)
        #expect(!drag)
    }

    @Test func aRowWithoutADragHandlerNeverDrags() {
        let drag = TabPress.isDrag(moved: 30, elapsed: 0.3, stillDown: true, canDrag: false)
        #expect(!drag)
    }
}
