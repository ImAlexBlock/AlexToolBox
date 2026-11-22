import CoreGraphics
import XCTest
@testable import MouseControl

final class MouseScrollInverterTests: XCTestCase {
    private func event(lines: Int32) -> CGEvent {
        CGEvent(scrollWheelEvent2Source: nil,
                units: .line,
                wheelCount: 1,
                wheel1: lines,
                wheel2: 0,
                wheel3: 0)!
    }

    func testDiscreteWheelIsInvertedContinuousIsIgnored() {
        let wheel = event(lines: 3)
        XCTAssertTrue(MouseScrollInverter.shouldInvert(wheel))

        wheel.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        XCTAssertFalse(MouseScrollInverter.shouldInvert(wheel))
    }

    func testLineDeltaIsNegated() {
        let wheel = event(lines: 3)
        wheel.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: 3)

        MouseScrollInverter.invert(wheel)

        XCTAssertEqual(wheel.getIntegerValueField(.scrollWheelEventDeltaAxis1), -3)
    }

    func testPointDeltaIsNegatedWhenLineDeltaIsZero() {
        let wheel = event(lines: 0)
        wheel.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: 0)
        wheel.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: 17)
        wheel.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: 1.5)

        MouseScrollInverter.invert(wheel)

        XCTAssertEqual(wheel.getIntegerValueField(.scrollWheelEventPointDeltaAxis1), -17)
        XCTAssertEqual(wheel.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1), -1.5,
                       accuracy: 1e-12)
    }
}
