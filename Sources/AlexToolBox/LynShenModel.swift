import AppKit
import Combine
import Foundation
import RelayControl

/// LynShen 中转站多账号状态：设备码登录、按账号快照、60 秒自动刷新。
@MainActor
final class LynShenModel: ObservableObject {
    enum LoginState: Equatable {
        case waiting(userCode: String, url: URL, expiresAt: Date)
    }

    static let refreshInterval: TimeInterval = 60
    static let pollInterval: TimeInterval = 5
    static let slowPollInterval: TimeInterval = 10

    static let unauthorizedMessage = "设备密钥已失效，请重新登录"
    static let missingKeyMessage = "缺少设备密钥，请重新登录"

    @Published private(set) var accounts: [LynShenAccount]
    @Published private(set) var selectedID: String?
    @Published private(set) var snapshots: [String: LynShenSnapshot] = [:]
    @Published private(set) var errors: [String: String] = [:]
    @Published private(set) var refreshingIDs: Set<String> = []
    @Published private(set) var login: LoginState?
    @Published private(set) var loginError: String?

    private let store: LynShenAccountStore
    private let client: LynShenClient
    private var autoTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var loginTask: Task<Void, Never>?
    private var pendingDeviceCode: String?
    private var isPageVisible = false
    private var didInitialRefresh = false

    init(store: LynShenAccountStore = LynShenAccountStore(),
         client: LynShenClient = LynShenClient()) {
        let loaded = store.accounts
        let stored = store.selectedID
        self.store = store
        self.client = client
        self.accounts = loaded
        if let stored, loaded.contains(where: { $0.id == stored }) {
            self.selectedID = stored
        } else {
            self.selectedID = loaded.first?.id
        }
        startAutoRefresh()
    }

    deinit {
        autoTask?.cancel()
        refreshTask?.cancel()
        loginTask?.cancel()
    }

    func stop() {
        autoTask?.cancel()
        autoTask = nil
        refreshTask?.cancel()
        refreshTask = nil
        loginTask?.cancel()
        loginTask = nil
        login = nil
    }

    // MARK: - 页面可见性

    func setPageVisible(_ visible: Bool) {
        isPageVisible = visible
        guard visible else { return }
        if !didInitialRefresh {
            didInitialRefresh = true
            refreshAll()
        }
    }

    // MARK: - 账号选择

    func select(_ id: String) {
        guard accounts.contains(where: { $0.id == id }) else { return }
        selectedID = id
        store.setSelectedID(id)
        if snapshots[id] == nil, !refreshingIDs.contains(id) {
            refreshInBackground(id)
        }
    }

    func removeAccount(_ id: String) {
        store.remove(id: id)
        accounts = store.accounts
        snapshots[id] = nil
        errors[id] = nil
        refreshingIDs.remove(id)
        guard selectedID == id else { return }
        selectedID = accounts.first?.id
        store.setSelectedID(selectedID)
        if let selectedID, snapshots[selectedID] == nil {
            refreshInBackground(selectedID)
        }
    }

    // MARK: - 刷新

    func refreshSelected() {
        guard let id = selectedID else { return }
        refreshInBackground(id)
    }

    func refreshAll() {
        guard !accounts.isEmpty else { return }
        refreshTask?.cancel()
        let ids = accounts.map(\.id)
        refreshTask = Task { [weak self] in
            await withTaskGroup(of: Void.self) { group in
                for id in ids {
                    group.addTask { [weak self] in
                        await self?.refresh(id)
                    }
                }
            }
        }
    }

    private func refreshInBackground(_ id: String) {
        Task { [weak self] in await self?.refresh(id) }
    }

    private func refresh(_ id: String) async {
        guard !refreshingIDs.contains(id) else { return }
        refreshingIDs.insert(id)
        defer { refreshingIDs.remove(id) }

        let key: String?
        do {
            key = try store.key(for: id)
        } catch {
            errors[id] = error.localizedDescription
            return
        }

        guard let key, !key.isEmpty else {
            errors[id] = Self.missingKeyMessage
            snapshots[id] = nil
            return
        }

        do {
            let snapshot = try await client.fetchSnapshot(key: key)
            guard !Task.isCancelled else { return }
            snapshots[id] = snapshot
            errors[id] = nil
        } catch is CancellationError {
            // 被新的刷新替换，保留原状态。
        } catch {
            guard !Task.isCancelled else { return }
            if (error as? LynShenError) == .unauthorized {
                errors[id] = Self.unauthorizedMessage
                snapshots[id] = nil
            } else {
                // 其他失败保留已有数值，只提示。
                errors[id] = error.localizedDescription
            }
        }
    }

    // MARK: - 设备码登录

    func beginLogin() {
        guard login == nil, loginTask == nil else { return }
        loginError = nil
        loginTask = Task { [weak self] in await self?.performLogin() }
    }

    func cancelLogin() {
        let deviceCode = pendingDeviceCode
        pendingDeviceCode = nil
        loginTask?.cancel()
        loginTask = nil
        login = nil
        loginError = nil
        guard let deviceCode else { return }
        let client = self.client
        Task {
            try? await client.cancelDeviceAuthorization(deviceCode: deviceCode)
        }
    }

    private func performLogin() async {
        let authorization: LynShenDeviceAuthorization
        do {
            authorization = try await client.startDeviceAuthorization()
        } catch is CancellationError {
            loginTask = nil
            return
        } catch {
            loginError = error.localizedDescription
            loginTask = nil
            return
        }

        pendingDeviceCode = authorization.deviceCode
        let expiresAt = Date().addingTimeInterval(TimeInterval(authorization.expiresIn))
        login = .waiting(userCode: authorization.userCode,
                         url: authorization.verificationURL,
                         expiresAt: expiresAt)
        NSWorkspace.shared.open(authorization.verificationURL)

        await pollDeviceToken(deviceCode: authorization.deviceCode, expiresAt: expiresAt)
    }

    private func pollDeviceToken(deviceCode: String, expiresAt: Date) async {
        var interval = Self.pollInterval

        while !Task.isCancelled {
            if Date() >= expiresAt {
                loginError = LynShenError.deviceExpired.localizedDescription
                login = nil
                pendingDeviceCode = nil
                loginTask = nil
                return
            }

            do {
                try await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }

            let result: LynShenDeviceToken
            do {
                result = try await client.pollDeviceToken(deviceCode: deviceCode)
            } catch is CancellationError {
                return
            } catch {
                // 网络抖动不结束登录：保持等待态，下一轮重试。
                continue
            }

            switch result {
            case .pending:
                interval = Self.pollInterval
            case .slowDown:
                interval = Self.slowPollInterval
            case .expired:
                loginError = LynShenError.deviceExpired.localizedDescription
                login = nil
                pendingDeviceCode = nil
                loginTask = nil
                return
            case .denied:
                loginError = LynShenError.deviceDenied.localizedDescription
                login = nil
                pendingDeviceCode = nil
                loginTask = nil
                return
            case let .authorized(key, keyID, user):
                await finishLogin(key: key, keyID: keyID, user: user)
                return
            }
        }
    }

    private func finishLogin(key: String, keyID: String, user: LynShenUser) async {
        do {
            try store.saveKey(key, for: user.id)
        } catch {
            loginError = error.localizedDescription
            login = nil
            pendingDeviceCode = nil
            loginTask = nil
            return
        }

        store.upsert(LynShenAccount(id: user.id,
                                    username: user.username,
                                    keyID: keyID))
        accounts = store.accounts
        selectedID = user.id
        store.setSelectedID(user.id)
        login = nil
        loginError = nil
        pendingDeviceCode = nil
        errors[user.id] = nil
        await refresh(user.id)
        loginTask = nil
    }

    // MARK: - 自动刷新

    private func startAutoRefresh() {
        autoTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(
                    nanoseconds: UInt64(Self.refreshInterval * 1_000_000_000))
                guard !Task.isCancelled, let self else { return }
                guard self.isPageVisible, !self.accounts.isEmpty else { continue }
                self.refreshAll()
            }
        }
    }
}
