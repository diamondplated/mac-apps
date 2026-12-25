import XCTest
@testable import DockPeek

final class HoverDismissalStateTests: XCTestCase {
    private let dockFrame = CGRect(x: 400, y: 0, width: 64, height: 64)
    private let panelFrame = CGRect(x: 250, y: 78, width: 400, height: 205)
    private var state = HoverDismissalState()

    private func shouldDismiss(_ point: CGPoint, at time: TimeInterval) -> Bool {
        state.shouldDismiss(
            pointer: point, dockFrame: dockFrame, previewFrame: panelFrame, now: time
        )
    }

    func testStationaryPointerOutsideDismissesWithoutAnExitEvent() {
        XCTAssertFalse(shouldDismiss(CGPoint(x: 450, y: 150), at: 0))

        // The periodic sampler sees departure even if AppKit never delivers mouseExited.
        let outside = CGPoint(x: 800, y: 200)
        XCTAssertFalse(shouldDismiss(outside, at: 1))
        XCTAssertFalse(shouldDismiss(outside, at: 1.5))
        XCTAssertTrue(shouldDismiss(outside, at: 1.7))
    }

    func testEmptySpaceInFormerTransitCorridorDoesNotKeepPreviewOpen() {
        // Both locations were inside the old expanded union of the Dock and panel.
        for outside in [CGPoint(x: 300, y: 40), CGPoint(x: 655, y: 150)] {
            state.reset()
            XCTAssertFalse(shouldDismiss(outside, at: 0))
            XCTAssertTrue(shouldDismiss(outside, at: 0.7))
        }
    }

    func testContinuousOutsideMovementDoesNotPostponeDismissal() {
        XCTAssertFalse(shouldDismiss(CGPoint(x: 800, y: 200), at: 0))
        XCTAssertFalse(shouldDismiss(CGPoint(x: 820, y: 210), at: 0.2))
        XCTAssertFalse(shouldDismiss(CGPoint(x: 840, y: 220), at: 0.4))
        XCTAssertTrue(shouldDismiss(CGPoint(x: 860, y: 230), at: 0.7))
    }

    func testDockAndPreviewRemainOpenWhileActuallyHovered() {
        for inside in [CGPoint(x: 432, y: 32), CGPoint(x: 450, y: 150)] {
            state.reset()
            XCTAssertFalse(shouldDismiss(inside, at: 0))
            XCTAssertFalse(shouldDismiss(inside, at: 60))
        }
    }

    func testReturningToDockOrPreviewCancelsEarlierDeparture() {
        let outside = CGPoint(x: 800, y: 200)
        for inside in [CGPoint(x: 432, y: 32), CGPoint(x: 450, y: 150)] {
            state.reset()
            XCTAssertFalse(shouldDismiss(outside, at: 0))
            XCTAssertFalse(shouldDismiss(inside, at: 0.4))
            XCTAssertFalse(shouldDismiss(outside, at: 0.5))
            XCTAssertFalse(shouldDismiss(outside, at: 0.9))
            XCTAssertTrue(shouldDismiss(outside, at: 1.2))
        }
    }

    func testCrossingGapWorksForBottomLeftAndRightDocks() {
        let layouts: [(dock: CGRect, panel: CGRect, gap: CGPoint)] = [
            (dockFrame, panelFrame, CGPoint(x: 432, y: 70)),
            (CGRect(x: 0, y: 400, width: 64, height: 64),
             CGRect(x: 78, y: 330, width: 400, height: 205), CGPoint(x: 70, y: 432)),
            (CGRect(x: 1000, y: 400, width: 64, height: 64),
             CGRect(x: 586, y: 330, width: 400, height: 205), CGPoint(x: 993, y: 432))
        ]

        for layout in layouts {
            state.reset()
            let samples: [(point: CGPoint, time: TimeInterval)] = [
                (CGPoint(x: layout.dock.midX, y: layout.dock.midY), 0),
                (layout.gap, 0.1),
                (layout.gap, 0.5),
                (CGPoint(x: layout.panel.midX, y: layout.panel.midY), 0.6),
                (CGPoint(x: layout.panel.midX, y: layout.panel.midY), 5)
            ]
            for sample in samples {
                XCTAssertFalse(state.shouldDismiss(
                    pointer: sample.point, dockFrame: layout.dock,
                    previewFrame: layout.panel, now: sample.time
                ))
            }
        }
    }

    func testStoppingInGapEventuallyDismisses() {
        let gap = CGPoint(x: 432, y: 70)
        XCTAssertFalse(shouldDismiss(gap, at: 0))
        XCTAssertTrue(shouldDismiss(gap, at: 0.7))
    }

    func testHiddenOrMovedPreviewDoesNotLeaveStaleHover() {
        let pointer = CGPoint(x: 450, y: 150)
        let movedPanel = panelFrame.offsetBy(dx: 700, dy: 0)
        for newFrame: CGRect? in [nil, movedPanel] {
            state.reset()
            XCTAssertFalse(shouldDismiss(pointer, at: 0))
            XCTAssertFalse(state.shouldDismiss(
                pointer: pointer, dockFrame: dockFrame, previewFrame: newFrame, now: 1
            ))
            XCTAssertTrue(state.shouldDismiss(
                pointer: pointer, dockFrame: dockFrame, previewFrame: newFrame, now: 1.7
            ))
        }
    }

    func testResetGivesNextHoverItsOwnGracePeriod() {
        let outside = CGPoint(x: 800, y: 200)
        XCTAssertFalse(shouldDismiss(outside, at: 0))
        state.reset()
        XCTAssertFalse(shouldDismiss(outside, at: 10))
        XCTAssertFalse(shouldDismiss(outside, at: 10.5))
        XCTAssertTrue(shouldDismiss(outside, at: 10.7))
    }

    func testNegativeScreenCoordinatesUseSameDismissalRules() {
        let secondaryDock = dockFrame.offsetBy(dx: -1500, dy: -900)
        let secondaryPanel = panelFrame.offsetBy(dx: -1500, dy: -900)
        XCTAssertFalse(state.shouldDismiss(
            pointer: CGPoint(x: secondaryPanel.midX, y: secondaryPanel.midY),
            dockFrame: secondaryDock, previewFrame: secondaryPanel, now: 0
        ))
        let outside = CGPoint(x: -700, y: -700)
        XCTAssertFalse(state.shouldDismiss(
            pointer: outside, dockFrame: secondaryDock, previewFrame: secondaryPanel, now: 1
        ))
        XCTAssertTrue(state.shouldDismiss(
            pointer: outside, dockFrame: secondaryDock, previewFrame: secondaryPanel, now: 1.7
        ))
    }

    // MARK: Getting out of the way

    func testMovingOnPastThePreviewDismissesAlmostAtOnce() {
        let layouts: [(dock: CGRect, panel: CGRect, beyond: CGPoint)] = [
            (dockFrame, panelFrame, CGPoint(x: 450, y: 320)),
            (CGRect(x: 0, y: 400, width: 64, height: 64),
             CGRect(x: 78, y: 330, width: 400, height: 205), CGPoint(x: 510, y: 432)),
            (CGRect(x: 1000, y: 400, width: 64, height: 64),
             CGRect(x: 586, y: 330, width: 400, height: 205), CGPoint(x: 550, y: 432))
        ]
        for layout in layouts {
            state.reset()
            func dismisses(at time: TimeInterval) -> Bool {
                state.shouldDismiss(pointer: layout.beyond, dockFrame: layout.dock, previewFrame: layout.panel, now: time)
            }
            XCTAssertFalse(dismisses(at: 0))
            XCTAssertFalse(dismisses(at: 0.1))
            XCTAssertTrue(dismisses(at: 0.13))
        }
    }

    func testOvershootingTheFarEdgeIsForgiven() {
        let justPast = CGPoint(x: 450, y: panelFrame.maxY + 10)
        XCTAssertFalse(shouldDismiss(justPast, at: 0))
        XCTAssertFalse(shouldDismiss(justPast, at: 0.5))
        XCTAssertTrue(shouldDismiss(justPast, at: 0.7))
    }

    func testAShorterDelaySettingStillWinsPastTheFarSide() {
        var quick = HoverDismissalState(gracePeriod: 0.1)
        let beyond = CGPoint(x: 450, y: 400)
        XCTAssertFalse(quick.shouldDismiss(pointer: beyond, dockFrame: dockFrame, previewFrame: panelFrame, now: 0))
        XCTAssertTrue(quick.shouldDismiss(pointer: beyond, dockFrame: dockFrame, previewFrame: panelFrame, now: 0.1))
    }

    func testAPreviewThatShrinksUnderThePointerWaitsForItToMove() {
        // The pointer pressed a control near the top; the preview then lost its tab list.
        let pressed = CGPoint(x: 300, y: 270)
        let shrunk = CGRect(x: 250, y: 78, width: 200, height: 120)
        func dismisses(_ point: CGPoint, in frame: CGRect, at time: TimeInterval) -> Bool {
            state.shouldDismiss(pointer: point, dockFrame: dockFrame, previewFrame: frame, now: time)
        }
        state.hold(at: pressed)
        XCTAssertFalse(dismisses(pressed, in: panelFrame, at: 0), "Still inside while it animates")
        XCTAssertFalse(dismisses(pressed, in: shrunk, at: 1))
        XCTAssertFalse(dismisses(CGPoint(x: 303, y: 272), in: shrunk, at: 30))
        // Moving starts the full grace period, not the quick one for moving on.
        let moving = CGPoint(x: 300, y: 240)
        XCTAssertFalse(dismisses(moving, in: shrunk, at: 31))
        XCTAssertFalse(dismisses(moving, in: shrunk, at: 31.5))
        XCTAssertTrue(dismisses(moving, in: shrunk, at: 31.7))
        // Coming back ends the hold.
        XCTAssertFalse(dismisses(CGPoint(x: 300, y: 100), in: shrunk, at: 32))
        XCTAssertFalse(dismisses(pressed, in: shrunk, at: 33))
        XCTAssertTrue(dismisses(pressed, in: shrunk, at: 33.2))
    }
}

final class HoverIntentTests: XCTestCase {
    func testRestingOnAnIconOpensItsPreview() {
        XCTAssertEqual(HoverIntent.verdict(previewIsShowing: false, pointerIsOnIcon: true, hoveredFor: 0.2), .show)
    }

    func testAPreviewThatIsReadyEarlyWaitsOutTheRest() {
        XCTAssertEqual(HoverIntent.verdict(previewIsShowing: false, pointerIsOnIcon: true, hoveredFor: 0), .wait(HoverIntent.dwell))
    }

    func testBrushingPastTheDockOpensNothing() {
        for hoveredFor in [0.05, 0.3, 2] {
            XCTAssertEqual(HoverIntent.verdict(previewIsShowing: false, pointerIsOnIcon: false, hoveredFor: hoveredFor), .drop)
        }
    }

    func testAnOpenPreviewFollowsThePointerAtOnce() {
        XCTAssertEqual(HoverIntent.verdict(previewIsShowing: true, pointerIsOnIcon: true, hoveredFor: 0), .show)
        XCTAssertEqual(HoverIntent.verdict(previewIsShowing: true, pointerIsOnIcon: false, hoveredFor: 0), .show)
    }
}
