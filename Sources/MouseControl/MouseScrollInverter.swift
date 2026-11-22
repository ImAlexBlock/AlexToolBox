import ApplicationServices
import CoreGraphics
import Foundation

/// 反转传统滚轮鼠标的纵向滚动。
///
/// 只处理 `isContinuous == 0` 的事件：触控板与 Magic Mouse 的连续滚动不经过这里，
/// 因此不会改写系统「自然滚动」设置，也不会影响触控板。
public final class MouseScrollInverter {
    public enum Status: Equatable {
        case off
        case running
        case needsAccessibility
        case failed
    }

    public private(set) var status: Status = .off
    public var onStatusChange: ((Status) -> Void)?

    private let lock = NSLock()
    private var enabled = false
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    public init() {}

    deinit {
        stop()
    }

    public static var isAccessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }

    /// 弹出系统辅助功能授权提示。返回值表示当前是否已授权。
    @discardableResult
    public static func requestAccessibility() -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    @discardableResult
    public func setEnabled(_ enabled: Bool) -> Status {
        lock.lock()
        self.enabled = enabled
        lock.unlock()

        guard enabled else {
            stop()
            return .off
        }
        return start()
    }

    @discardableResult
    public func start() -> Status {
        if tap != nil {
            updateStatus(.running)
            return .running
        }
        guard Self.isAccessibilityTrusted else {
            updateStatus(.needsAccessibility)
            return .needsAccessibility
        }

        let mask = CGEventMask(1 << CGEventType.scrollWheel.rawValue)
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let inverter = Unmanaged<MouseScrollInverter>
                    .fromOpaque(userInfo)
                    .takeUnretainedValue()
                return inverter.handle(type: type, event: event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            updateStatus(.failed)
            return .failed
        }

        guard let runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
            CFMachPortInvalidate(port)
            updateStatus(.failed)
            return .failed
        }

        tap = port
        source = runLoopSource
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        updateStatus(.running)
        return .running
    }

    public func stop() {
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        source = nil
        tap = nil
        updateStatus(.off)
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }
        guard type == .scrollWheel else {
            return Unmanaged.passUnretained(event)
        }

        lock.lock()
        let isEnabled = enabled
        lock.unlock()
        guard isEnabled, Self.shouldInvert(event) else {
            return Unmanaged.passUnretained(event)
        }

        Self.invert(event)
        return Unmanaged.passUnretained(event)
    }

    /// 传统滚轮为离散事件；触控板的连续滚动不会被拦截。
    static func shouldInvert(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.scrollWheelEventIsContinuous) == 0
    }

    static func invert(_ event: CGEvent) {
        let line = event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
        if line != 0 {
            event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: -line)
            return
        }

        let point = event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
        if point != 0 {
            event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: -point)
        }
        let fixed = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
        if fixed != 0 {
            event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: -fixed)
        }
    }

    private func updateStatus(_ status: Status) {
        guard self.status != status else { return }
        self.status = status
        onStatusChange?(status)
    }
}
