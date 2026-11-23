import XCTest
@testable import MouseCraftCore

// MARK: - Fake clock

final class FakeScheduler: Scheduler {
    final class Token: Cancellable {
        var cancelled = false
        func cancel() { cancelled = true }
    }

    private(set) var now = 0.0
    private var items: [(time: Double, token: Token, block: () -> Void)] = []

    func schedule(after delay: Double, _ block: @escaping () -> Void) -> Cancellable {
        let token = Token()
        items.append((now + delay, token, block))
        return token
    }

    func advance(_ seconds: Double) {
        now += seconds
        while let index = items.indices.filter({ items[$0].time <= now }).min(by: { items[$0].time < items[$1].time }) {
            let item = items.remove(at: index)
            if !item.token.cancelled { item.block() }
        }
    }
}

final class ButtonGestureRecognizerTests: XCTestCase {
    var scheduler: FakeScheduler!
    var recognizer: ButtonGestureRecognizer!
    var actions: [MouseAction] = []
    var scrolled: (Double, Double) = (0, 0)
    var scrollEnded = false

    override func setUp() {
        scheduler = FakeScheduler()
        recognizer = ButtonGestureRecognizer(scheduler: scheduler)
        actions = []
        scrolled = (0, 0)
        scrollEnded = false
        recognizer.onAction = { [unowned self] action, _ in actions.append(action) }
        recognizer.onDragScroll = { [unowned self] dx, dy in scrolled.0 += dx; scrolled.1 += dy }
        recognizer.onDragScrollEnded = { [unowned self] in scrollEnded = true }
    }

    func testUnmappedButtonPassesThrough() {
        XCTAssertFalse(recognizer.buttonDown(5, mapping: nil))
        XCTAssertFalse(recognizer.buttonDragged(5, dx: 100, dy: 0))
        XCTAssertFalse(recognizer.buttonUp(5))
        XCTAssertEqual(actions, [])
    }

    func testNativeOnlyMappingPassesThrough() {
        let m = ButtonMapping(button: 2)
        XCTAssertFalse(recognizer.buttonDown(2, mapping: m))
        XCTAssertFalse(recognizer.buttonUp(2))
        XCTAssertEqual(actions, [])
    }

    func testClickOnlyFiresOnPress() {
        let m = ButtonMapping(button: 3, click: .back)
        XCTAssertTrue(recognizer.buttonDown(3, mapping: m))
        XCTAssertEqual(actions, [.back], "click-only mappings fire immediately on press")
        XCTAssertTrue(recognizer.buttonUp(3), "the matching release is swallowed too")
        XCTAssertEqual(actions, [.back])
    }

    func testHoldVersusClick() {
        let m = ButtonMapping(button: 2, click: .missionControl, hold: .showDesktop)
        XCTAssertTrue(recognizer.buttonDown(2, mapping: m))
        scheduler.advance(0.1)
        XCTAssertTrue(recognizer.buttonUp(2))
        XCTAssertEqual(actions, [.missionControl])

        actions = []
        XCTAssertTrue(recognizer.buttonDown(2, mapping: m))
        scheduler.advance(0.4)
        XCTAssertEqual(actions, [.showDesktop])
        XCTAssertTrue(recognizer.buttonUp(2))
        XCTAssertEqual(actions, [.showDesktop], "releasing after a hold does not also click")
    }

    func testDoubleClick() {
        let m = ButtonMapping(button: 2, click: .lookUp, doubleClick: .launchpad)
        _ = recognizer.buttonDown(2, mapping: m)
        _ = recognizer.buttonUp(2)
        XCTAssertEqual(actions, [], "single click waits for a possible second click")
        scheduler.advance(0.1)
        _ = recognizer.buttonDown(2, mapping: m)
        _ = recognizer.buttonUp(2)
        XCTAssertEqual(actions, [.launchpad])
        scheduler.advance(1)
        XCTAssertEqual(actions, [.launchpad])

        actions = []
        _ = recognizer.buttonDown(2, mapping: m)
        _ = recognizer.buttonUp(2)
        scheduler.advance(0.3)
        XCTAssertEqual(actions, [.lookUp], "single click fires once the interval expires")
    }

    func testDragGestureDirections() {
        var m = AppConfig.defaultButtons[0]
        m.smoothSpaces = false
        m.smoothMissionControl = false
        let cases: [(Double, Double, MouseAction)] = [
            (0, -60, .missionControl), (0, 60, .appExpose), (-60, 5, .spaceRight), (60, -5, .spaceLeft),
        ]
        for (dx, dy, expected) in cases {
            actions = []
            XCTAssertTrue(recognizer.buttonDown(2, mapping: m))
            XCTAssertFalse(recognizer.buttonDragged(2, dx: dx / 4, dy: dy / 4), "small moves pass through")
            XCTAssertTrue(recognizer.buttonDragged(2, dx: dx, dy: dy))
            XCTAssertTrue(recognizer.buttonDragged(2, dx: dx, dy: dy), "later moves are swallowed")
            XCTAssertTrue(recognizer.buttonUp(2))
            XCTAssertEqual(actions, [expected])
        }
    }

    func testDragGestureClickWithoutMovementIsNativeClick() {
        let m = AppConfig.defaultButtons[0]
        XCTAssertTrue(recognizer.buttonDown(2, mapping: m))
        _ = recognizer.buttonDragged(2, dx: 3, dy: 2)
        XCTAssertTrue(recognizer.buttonUp(2))
        XCTAssertEqual(actions, [.native], "the app re-emits a normal middle click")
    }

    func testDragScroll() {
        let m = ButtonMapping(button: 2, click: .native, dragMode: .scroll)
        XCTAssertTrue(recognizer.buttonDown(2, mapping: m))
        XCTAssertTrue(recognizer.buttonDragged(2, dx: 2, dy: 1))
        XCTAssertEqual(scrolled.0, 0)
        XCTAssertTrue(recognizer.buttonDragged(2, dx: 4, dy: 10))
        XCTAssertTrue(recognizer.isDragScrolling)
        XCTAssertTrue(recognizer.buttonDragged(2, dx: 1, dy: 1))
        XCTAssertEqual(scrolled.0, 7)
        XCTAssertEqual(scrolled.1, 12)
        XCTAssertTrue(recognizer.buttonUp(2))
        XCTAssertTrue(scrollEnded)
        XCTAssertEqual(actions, [], "a drag-scroll is not a click")
    }

    func testSmoothSpaceSwipe() {
        var began: [SwipeAxis] = []
        var follows: [Bool] = []
        var moved: [Double] = []
        var ended = 0
        recognizer.onSwipeBegan = { began.append($0); follows.append($1) }
        recognizer.onSwipeMoved = { moved.append($0) }
        recognizer.onSwipeEnded = { ended += 1 }

        let m = AppConfig.defaultButtons[0]
        XCTAssertTrue(m.smoothSpaces)
        XCTAssertTrue(recognizer.buttonDown(2, mapping: m))
        XCTAssertFalse(recognizer.buttonDragged(2, dx: -3, dy: 1), "tiny moves still pass through")
        XCTAssertTrue(recognizer.buttonDragged(2, dx: -7, dy: 0))
        XCTAssertEqual(began, [.horizontal])
        XCTAssertEqual(follows, [true])
        XCTAssertEqual(moved, [-10], "the swipe starts with the distance already travelled")
        XCTAssertTrue(recognizer.buttonDragged(2, dx: -20, dy: 15), "vertical noise is ignored once swiping")
        XCTAssertEqual(moved, [-10, -20])
        XCTAssertTrue(recognizer.buttonUp(2))
        XCTAssertEqual(ended, 1)
        XCTAssertEqual(actions, [], "neither a click nor a discrete action")
    }

    func testSmoothMissionControlSwipe() {
        var began: [SwipeAxis] = []
        var moved: [Double] = []
        recognizer.onSwipeBegan = { axis, _ in began.append(axis) }
        recognizer.onSwipeMoved = { moved.append($0) }
        let m = AppConfig.defaultButtons[0]
        XCTAssertTrue(m.smoothMissionControl)
        _ = recognizer.buttonDown(2, mapping: m)
        _ = recognizer.buttonDragged(2, dx: 1, dy: -12)
        _ = recognizer.buttonDragged(2, dx: 9, dy: -5)
        _ = recognizer.buttonUp(2)
        XCTAssertEqual(began, [.vertical])
        XCTAssertEqual(moved, [-12, -5], "follows the vertical movement only")
        XCTAssertEqual(actions, [])
    }

    func testVerticalDragIsDiscreteWhenSmoothMissionControlIsOff() {
        var began = 0
        recognizer.onSwipeBegan = { _, _ in began += 1 }
        var m = AppConfig.defaultButtons[0]
        m.smoothMissionControl = false
        _ = recognizer.buttonDown(2, mapping: m)
        _ = recognizer.buttonDragged(2, dx: 2, dy: -20)
        _ = recognizer.buttonDragged(2, dx: 1, dy: -30)
        _ = recognizer.buttonUp(2)
        XCTAssertEqual(began, 0)
        XCTAssertEqual(actions, [.missionControl])
    }

    func testHoldIsCancelledByDrag() {
        let m = ButtonMapping(button: 2, click: .native, hold: .showDesktop, dragMode: .gestures, dragUp: .missionControl)
        _ = recognizer.buttonDown(2, mapping: m)
        _ = recognizer.buttonDragged(2, dx: 0, dy: -80)
        scheduler.advance(1)
        _ = recognizer.buttonUp(2)
        XCTAssertEqual(actions, [.missionControl])
    }
}

final class SmoothScrollerTests: XCTestCase {
    func run(_ s: inout SmoothScroller, frames: Int, dt: Double = 1.0 / 120, duration: Double = 0.22) -> (Int, Int, Int) {
        var x = 0, y = 0, used = 0
        for i in 0..<frames {
            let (dx, dy) = s.step(dt: dt, duration: duration)
            x += dx; y += dy
            if s.isIdle { used = i + 1; break }
        }
        return (x, y, used)
    }

    func testEmitsExactDistanceAndStops() {
        var s = SmoothScroller()
        s.add(dx: 0, dy: 60)
        let (x, y, frames) = run(&s, frames: 1000)
        XCTAssertEqual(x, 0)
        XCTAssertEqual(y, 60)
        XCTAssertGreaterThan(frames, 5, "spreads over several frames")
        XCTAssertLessThan(frames, 120, "finishes in well under a second")
        XCTAssertTrue(s.isIdle)
    }

    func testEaseOut() {
        var s = SmoothScroller()
        s.add(dx: 0, dy: -300)
        let first = s.step(dt: 1.0 / 120, duration: 0.22).dy
        _ = run(&s, frames: 10)
        let later = s.step(dt: 1.0 / 120, duration: 0.22).dy
        XCTAssertLessThan(first, 0)
        XCTAssertGreaterThan(abs(first), abs(later), "starts fast, ends slow")
    }

    func testReversalCancelsRemainder() {
        var s = SmoothScroller()
        s.add(dx: 0, dy: 100)
        _ = s.step(dt: 1.0 / 120, duration: 0.22)
        s.add(dx: 0, dy: -50)
        XCTAssertEqual(s.remainingY, -50)
    }

    func testFractionalDistanceIsNotLost() {
        var s = SmoothScroller()
        for _ in 0..<7 { s.add(dx: 6.5, dy: 0) }
        let (x, _, _) = run(&s, frames: 1000)
        XCTAssertEqual(Double(x), 45.5, accuracy: 1)
    }
}

final class ScrollAcceleratorTests: XCTestCase {
    func testSlowTicksAreNotAccelerated() {
        var a = ScrollAccelerator()
        for i in 0..<10 {
            XCTAssertEqual(a.multiplier(at: Double(i) * 0.5, direction: 1, strength: 1), 1)
        }
    }

    func testFastTicksAccelerateUpToCap() {
        var a = ScrollAccelerator()
        var values: [Double] = []
        for i in 0..<60 { values.append(a.multiplier(at: Double(i) * 0.03, direction: 1, strength: 1)) }
        XCTAssertEqual(values.first, 1)
        XCTAssertGreaterThan(values[10], 1.5)
        XCTAssertEqual(values.last!, 5, accuracy: 0.0001)
        XCTAssertEqual(values, values.sorted(), "never slows down during a streak")
    }

    func testDirectionChangeResets() {
        var a = ScrollAccelerator()
        for i in 0..<20 { _ = a.multiplier(at: Double(i) * 0.03, direction: 1, strength: 1) }
        XCTAssertEqual(a.multiplier(at: 0.63, direction: -1, strength: 1), 1)
    }

    func testZeroStrengthDisables() {
        var a = ScrollAccelerator()
        for i in 0..<30 { XCTAssertEqual(a.multiplier(at: Double(i) * 0.02, direction: 1, strength: 0), 1) }
    }
}

final class DockSwipeTrackerTests: XCTestCase {
    func testPhasesAndProgress() {
        var t = DockSwipeTracker()
        XCTAssertEqual(t.move(0.1)?.phase, .began)
        XCTAssertNil(t.move(0), "no event when nothing moved")
        let changed = t.move(0.2)
        XCTAssertEqual(changed?.phase, .changed)
        XCTAssertEqual(changed!.progress, 0.3, accuracy: 1e-9)
        let end = t.end()
        XCTAssertEqual(end?.phase, .ended, "last move in the swipe direction commits")
        XCTAssertEqual(end!.exitSpeed, 20, accuracy: 1e-9)
        XCTAssertEqual(t.end()?.phase, .ended, "the end event can be re-sent identically")
    }

    func testSwipingBackCancels() {
        var t = DockSwipeTracker()
        _ = t.move(-0.5)
        _ = t.move(0.05)
        XCTAssertEqual(t.end()?.phase, .cancelled)
    }

    func testScaleFollowsPointer() {
        // Dragging one screen width (+ gap) moves exactly one Space.
        let width = 1920.0
        for n in [1, 2, 3, 5, 8] {
            let s = DockSwipeTracker.scale(screenWidth: width, spaceCount: n)
            XCTAssertEqual(s * (width + 63), DockSwipeTracker.progressPerSpace(spaceCount: n), accuracy: 1e-9)
        }
        XCTAssertEqual(DockSwipeTracker.progressPerSpace(spaceCount: 2), 2.0)
        XCTAssertEqual(DockSwipeTracker.progressPerSpace(spaceCount: 3), 1.5)
        XCTAssertEqual(DockSwipeTracker.progressPerSpace(spaceCount: 5), 1.25)
    }
}

final class ConfigTests: XCTestCase {
    func testV1DefaultsMigrateToSmoothFollowingSwipe() throws {
        let v1 = #"{"buttons":[{"button":2,"click":{"type":"native"},"dragMode":"gestures","dragUp":{"type":"missionControl"},"dragDown":{"type":"appExpose"},"dragLeft":{"type":"spaceLeft"},"dragRight":{"type":"spaceRight"}}]}"#
        let c = try JSONDecoder().decode(AppConfig.self, from: Data(v1.utf8))
        let m = try XCTUnwrap(c.mapping(for: 2))
        XCTAssertTrue(m.smoothSpaces)
        XCTAssertTrue(m.spacesFollowMouse)
        XCTAssertEqual(m.dragLeft, .spaceRight)
        XCTAssertEqual(m.dragUp, .missionControl)
        XCTAssertTrue(m.smoothMissionControl)
        XCTAssertEqual(c.version, AppConfig.currentVersion)
    }

    func testGestureSpeedDefaultsWhenMissing() throws {
        let c = try JSONDecoder().decode(AppConfig.self, from: Data(#"{"gestures": {"spacesSpeed": 0.5}}"#.utf8))
        XCTAssertEqual(c.gestures.spacesSpeed, 0.5)
        XCTAssertEqual(c.gestures.missionControlSpeed, 0.6)
        XCTAssertEqual(try JSONDecoder().decode(AppConfig.self, from: Data("{}".utf8)).gestures, GestureConfig())
    }

    func testCustomV1MappingIsLeftAlone() throws {
        let v1 = #"{"buttons":[{"button":2,"click":{"type":"native"},"dragMode":"gestures","dragLeft":{"type":"playPause"},"dragRight":{"type":"mute"}}]}"#
        let m = try XCTUnwrap(JSONDecoder().decode(AppConfig.self, from: Data(v1.utf8)).mapping(for: 2))
        XCTAssertFalse(m.smoothSpaces)
        XCTAssertEqual(m.dragLeft, .playPause)
    }

    func testRoundTrip() throws {
        var c = AppConfig()
        c.scroll.reverseVertical = true
        c.buttons.append(ButtonMapping(button: 5, click: .keyboardShortcut(keyCode: 12, modifiers: 0x100000),
                                       hold: .openApp(path: "/System/Applications/Calculator.app")))
        let data = try JSONEncoder().encode(c)
        XCTAssertEqual(try JSONDecoder().decode(AppConfig.self, from: data), c)
    }

    func testPartialFileKeepsDefaults() throws {
        let json = #"{"scroll": {"reverseVertical": true}, "enabled": false}"#
        let c = try JSONDecoder().decode(AppConfig.self, from: Data(json.utf8))
        XCTAssertFalse(c.enabled)
        XCTAssertTrue(c.scroll.reverseVertical)
        XCTAssertEqual(c.scroll.speed, 1)
        XCTAssertEqual(c.buttons, AppConfig.defaultButtons)
    }

    func testModifierDetection() {
        let flags: UInt64 = 0x0010_0000 | 0x0002_0000 // ⌘ + ⇧
        XCTAssertTrue(ModifierKey.command.isPressed(in: flags))
        XCTAssertTrue(ModifierKey.shift.isPressed(in: flags))
        XCTAssertFalse(ModifierKey.option.isPressed(in: flags))
        XCTAssertFalse(ModifierKey.none.isPressed(in: flags))
    }

    func testDragDirection() {
        XCTAssertEqual(DragDirection.of(dx: 10, dy: 3), .right)
        XCTAssertEqual(DragDirection.of(dx: -10, dy: 3), .left)
        XCTAssertEqual(DragDirection.of(dx: 1, dy: -30), .up)
        XCTAssertEqual(DragDirection.of(dx: 1, dy: 30), .down)
    }
}
