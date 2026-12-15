import Foundation

/// 额度类数据的刷新节拍：面板可见时按前台间隔，关闭后降到后台间隔。
///
/// 抽成纯类型是因为这里最容易写错：旧实现只在「没有快照」时刷新，于是重新打开面板
/// 看到的仍是上次打开那一刻的数值；后台轮询也只在面板可见时跑，长时间不打开就一直是旧数据。
public struct RefreshCadence: Equatable, Sendable {
    /// 面板可见时的刷新间隔。
    public let foregroundInterval: TimeInterval
    /// 面板关闭后仍继续轮询的间隔。
    public let backgroundInterval: TimeInterval

    public init(foregroundInterval: TimeInterval = 60,
                backgroundInterval: TimeInterval = 300) {
        self.foregroundInterval = foregroundInterval
        self.backgroundInterval = backgroundInterval
    }

    /// 快照缺失，或已超过当前节奏允许的年龄，就该刷新。
    public func isDue(visible: Bool, lastUpdated: Date?, now: Date = Date()) -> Bool {
        guard let lastUpdated else { return true }
        let interval = visible ? foregroundInterval : backgroundInterval
        return now.timeIntervalSince(lastUpdated) >= interval
    }
}
