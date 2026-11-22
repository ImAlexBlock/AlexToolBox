import AppKit
import Combine
import Foundation
import MouseControl

/// 鼠标面板状态：设置本身 + 应用结果。
final class MouseModel: ObservableObject {
    enum StatusLevel {
        case ok
        case warning
        case neutral
    }

    @Published var accelerationEnabled: Bool
    @Published var speedPosition: Int
    @Published var reverseMouseScroll: Bool
    @Published private(set) var statusText = "正在检测指针服务"
    @Published private(set) var detailText = ""
    @Published private(set) var statusLevel: StatusLevel = .neutral
    @Published private(set) var needsInputMonitoringPermission = false
    @Published private(set) var scrollStatus: MouseScrollInverter.Status = .off

    private let store: SettingsStore
    private let applier: PointerSettingsApplier
    private let manager: PointerServiceManager
    private let scrollInverter: MouseScrollInverter
    private var activationObserver: NSObjectProtocol?

    init(store: SettingsStore,
         applier: PointerSettingsApplier,
         manager: PointerServiceManager,
         scrollInverter: MouseScrollInverter) {
        self.store = store
        self.applier = applier
        self.manager = manager
        self.scrollInverter = scrollInverter
        let settings = store.settings
        accelerationEnabled = settings.accelerationEnabled
        speedPosition = settings.speedPosition
        reverseMouseScroll = store.reverseMouseScroll
        scrollInverter.onStatusChange = { [weak self] status in
            DispatchQueue.main.async {
                self?.scrollStatus = status
            }
        }
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self,
                  self.reverseMouseScroll,
                  self.scrollStatus == .needsAccessibility else { return }
            self.startScrollInversionIfNeeded()
        }
    }

    deinit {
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
        }
        scrollInverter.stop()
    }

    var scrollHint: String {
        switch scrollStatus {
        case .running:
            return "已启用 · 触控板不受影响"
        case .needsAccessibility:
            return "需要辅助功能权限，授权后重开 App"
        case .failed:
            return "滚轮拦截启动失败"
        case .off:
            return "只反转外接滚轮，不改触控板"
        }
    }

    var needsScrollPermission: Bool {
        scrollStatus == .needsAccessibility || scrollStatus == .failed
    }

    var multiplier: Double {
        WindowsPointerModel.multiplier(forPosition: speedPosition)
    }

    var formattedMultiplier: String {
        String(format: "%.1f", multiplier)
    }

    /// 用户改动后写盘并应用。
    func update() {
        store.settings = WindowsPointerSettings(accelerationEnabled: accelerationEnabled,
                                                speedPosition: speedPosition)
        apply()
    }

    func setSpeed(_ position: Int) {
        let clamped = WindowsPointerModel.clampPosition(position)
        guard clamped != speedPosition else { return }
        speedPosition = clamped
        update()
    }

    func apply() {
        let settings = WindowsPointerSettings(accelerationEnabled: accelerationEnabled,
                                              speedPosition: speedPosition)
        let results = applier.apply(settings)
        updateStatus(results: results)
    }

    /// 恢复系统默认并同步界面。
    func restoreSystemDefault() {
        applier.restoreAll()
        accelerationEnabled = true
        speedPosition = 6
        store.settings = WindowsPointerSettings()
        updateStatus(results: [])
    }

    func setReverseMouseScroll(_ enabled: Bool) {
        reverseMouseScroll = enabled
        store.reverseMouseScroll = enabled

        guard enabled else {
            scrollInverter.setEnabled(false)
            return
        }

        let status = scrollInverter.setEnabled(true)
        scrollStatus = status
        if status == .needsAccessibility {
            _ = MouseScrollInverter.requestAccessibility()
        }
    }

    /// App 启动时按已保存设置恢复；不主动弹权限提示。
    func startScrollInversionIfNeeded() {
        guard reverseMouseScroll else { return }
        scrollStatus = scrollInverter.setEnabled(true)
    }

    func stopScrollInversion() {
        scrollInverter.setEnabled(false)
    }

    func openInputMonitoringSettings() {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
        else { return }
        NSWorkspace.shared.open(url)
    }

    func openAccessibilitySettings() {
        _ = MouseScrollInverter.requestAccessibility()
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        else { return }
        NSWorkspace.shared.open(url)
    }

    private func updateStatus(results: [ServiceApplyResult]) {
        if manager.matchedServiceCount == 0 {
            statusText = "未检测到 HID 指针服务"
            detailText = "请在输入监控设置里授权后重新打开"
            statusLevel = .warning
            needsInputMonitoringPermission = true
            return
        }
        needsInputMonitoringPermission = false
        let targets = manager.targetDevices(includeBuiltIn: false)
        if targets.isEmpty {
            statusText = "未检测到外接鼠标"
            detailText = "只作用于鼠标，不改写内置触控板"
            statusLevel = .neutral
            return
        }
        let verified = results.filter(\.verified).count
        statusText = "\(verified) 个鼠标设备"
        if results.contains(where: { !$0.verified }) {
            detailText = "该设备不支持改写指针参数（驱动固定了加速类型）"
            statusLevel = .warning
        } else if let path = results.first?.path {
            detailText = path == .linear
                ? "线性（无加速）"
                : "Windows 曲线（\(path == .table ? "表式" : "参数化")）"
            statusLevel = .ok
        } else {
            detailText = ""
            statusLevel = .neutral
        }
    }
}
