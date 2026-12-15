import XCTest
@testable import UsageControl

final class RefreshCadenceTests: XCTestCase {
    private let cadence = RefreshCadence(foregroundInterval: 60, backgroundInterval: 300)
    private let now = Date(timeIntervalSince1970: 1_763_000_000)

    func testMissingSnapshotIsAlwaysDue() {
        XCTAssertTrue(cadence.isDue(visible: true, lastUpdated: nil, now: now))
        XCTAssertTrue(cadence.isDue(visible: false, lastUpdated: nil, now: now))
    }

    func testVisibleUsesForegroundInterval() {
        XCTAssertFalse(cadence.isDue(visible: true,
                                     lastUpdated: now.addingTimeInterval(-59),
                                     now: now))
        XCTAssertTrue(cadence.isDue(visible: true,
                                    lastUpdated: now.addingTimeInterval(-60),
                                    now: now))
    }

    func testHiddenUsesBackgroundInterval() {
        // 面板关闭时 60 秒的旧数据不该触发刷新，否则后台等同于前台轮询。
        XCTAssertFalse(cadence.isDue(visible: false,
                                     lastUpdated: now.addingTimeInterval(-60),
                                     now: now))
        XCTAssertTrue(cadence.isDue(visible: false,
                                    lastUpdated: now.addingTimeInterval(-300),
                                    now: now))
    }

    func testReopeningAfterLongIdleIsDue() {
        // 回归：旧实现只在没有快照时刷新，重新打开看到几小时前的数值。
        let stale = now.addingTimeInterval(-3 * 3600)
        XCTAssertTrue(cadence.isDue(visible: true, lastUpdated: stale, now: now))
    }
}
