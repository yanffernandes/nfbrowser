import AppKit
@testable import NFBrowser
import Testing

@MainActor
struct BrowserPageHostViewTests {
    @Test func attachingFirstContentViewAddsSubview() {
        let host = makeHost()
        let contentView = TrackingContentView()

        host.host(contentView: contentView)

        #expect(host.subviews.count == 1)
        #expect(host.subviews.first === contentView)
        #expect(host.hostedContentView === contentView)
        #expect(contentView.frame == host.bounds)
    }

    @Test func switchingContentViewsParksOldViewAndShowsNewView() {
        let host = makeHost()
        let firstContentView = TrackingContentView()
        let secondContentView = TrackingContentView()

        host.host(contentView: firstContentView)
        host.host(contentView: secondContentView)

        #expect(host.hostedContentView === secondContentView)
        #expect(firstContentView.isHidden == false)
        #expect(firstContentView.alphaValue == 0)
        #expect(firstContentView.superview === host)
        #expect(secondContentView.isHidden == false)
        #expect(secondContentView.alphaValue == 1)
        #expect(secondContentView.superview === host)
        #expect(host.subviews.last === secondContentView)

        let firstRemovals = firstContentView.removeFromSuperviewCalls
        host.host(contentView: firstContentView)

        #expect(host.hostedContentView === firstContentView)
        #expect(firstContentView.alphaValue == 1)
        #expect(firstContentView.isHidden == false)
        #expect(secondContentView.alphaValue == 0)
        #expect(secondContentView.isHidden == false)
        #expect(host.subviews.last === firstContentView)
        #expect(firstContentView.removeFromSuperviewCalls == firstRemovals)
        #expect(secondContentView.removeFromSuperviewCalls == 0)
    }

    @Test func updatingWithSameContentViewIsANoOp() {
        let host = makeHost()
        let contentView = TrackingContentView()

        host.host(contentView: contentView)
        let transitionCountAfterFirstAttach = contentView.superviewTransitions

        host.host(contentView: contentView)

        #expect(host.subviews.count == 1)
        #expect(host.subviews.first === contentView)
        #expect(contentView.superviewTransitions == transitionCountAfterFirstAttach)
    }

    @Test func clearingContentViewRemovesHostedSubview() {
        let host = makeHost()
        let contentView = TrackingContentView()

        host.host(contentView: contentView)
        host.host(contentView: nil)

        #expect(host.subviews.isEmpty)
        #expect(host.hostedContentView == nil)
        #expect(contentView.superview == nil)
    }

    @Test func attachingContentViewFromAnotherHostReparentsItCleanly() {
        let firstHost = makeHost()
        let secondHost = makeHost()
        let contentView = TrackingContentView()

        firstHost.host(contentView: contentView)
        secondHost.host(contentView: contentView)

        #expect(firstHost.subviews.isEmpty)
        #expect(firstHost.hostedContentView == nil)
        #expect(secondHost.subviews.count == 1)
        #expect(secondHost.subviews.first === contentView)
        #expect(secondHost.hostedContentView === contentView)
        #expect(contentView.superview === secondHost)
        #expect(contentView.removeFromSuperviewCalls == 1)
    }

    @Test func switchingToAStaleSubviewAlreadyAttachedToTheSameHostDoesNotReparentIt() {
        let host = makeHost()
        let firstContentView = TrackingContentView()
        let staleContentView = TrackingContentView()

        host.host(contentView: firstContentView)
        host.addSubview(staleContentView)

        let staleSuperviewTransitions = staleContentView.superviewTransitions

        host.host(contentView: staleContentView)

        #expect(host.hostedContentView === staleContentView)
        #expect(firstContentView.isHidden == false)
        #expect(firstContentView.alphaValue == 0)
        #expect(staleContentView.isHidden == false)
        #expect(staleContentView.alphaValue == 1)
        #expect(staleContentView.superview === host)
        #expect(staleContentView.superviewTransitions == staleSuperviewTransitions)
        #expect(staleContentView.removeFromSuperviewCalls == 0)
    }

    @Test func resizingHostResizesHostedContentView() {
        let host = makeHost()
        let contentView = TrackingContentView()
        host.host(contentView: contentView)
        #expect(contentView.frame.size == host.bounds.size)

        host.setFrameSize(NSSize(width: 1200, height: 900))
        #expect(contentView.frame.size == NSSize(width: 1200, height: 900))
    }

    private func makeHost() -> BrowserPageHostView {
        BrowserPageHostView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
    }
}

private final class TrackingContentView: NSView {
    var superviewTransitions = 0
    var removeFromSuperviewCalls = 0

    override func removeFromSuperview() {
        removeFromSuperviewCalls += 1
        super.removeFromSuperview()
    }

    override func viewWillMove(toSuperview newSuperview: NSView?) {
        superviewTransitions += 1
        super.viewWillMove(toSuperview: newSuperview)
    }
}
