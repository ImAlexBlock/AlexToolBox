import Foundation
import UsageControl

/// 中转站账号元数据（UserDefaults）与设备密钥（钥匙串）的持久化。
///
/// 元数据与密钥分开写：登录时先 `saveKey` 成功，再 `upsert`，避免出现
/// 有账号行但取不到 key 的半成品状态。
public final class LynShenAccountStore {
    private static let accountsKey = "lynshenAccounts"
    private static let selectedKey = "lynshenSelectedAccount"

    private let defaults: UserDefaults
    private let keychainService: String

    public init(defaults: UserDefaults = .standard,
                keychainService: String = "dev.alexblock.alextoolbox.lynshen") {
        self.defaults = defaults
        self.keychainService = keychainService
    }

    public var accounts: [LynShenAccount] {
        guard let data = defaults.data(forKey: Self.accountsKey) else { return [] }
        return (try? JSONDecoder().decode([LynShenAccount].self, from: data)) ?? []
    }

    public func upsert(_ account: LynShenAccount) {
        var list = accounts
        if let index = list.firstIndex(where: { $0.id == account.id }) {
            list[index] = account
        } else {
            list.append(account)
        }
        save(list)
    }

    public func remove(id: String) {
        var list = accounts
        list.removeAll { $0.id == id }
        save(list)
        keychain(for: id).delete()
        if selectedID == id {
            setSelectedID(nil)
        }
    }

    public func key(for id: String) throws -> String? {
        try keychain(for: id).load()
    }

    public func saveKey(_ key: String, for id: String) throws {
        try keychain(for: id).save(key)
    }

    public var selectedID: String? {
        defaults.string(forKey: Self.selectedKey)
    }

    public func setSelectedID(_ id: String?) {
        if let id {
            defaults.set(id, forKey: Self.selectedKey)
        } else {
            defaults.removeObject(forKey: Self.selectedKey)
        }
    }

    private func save(_ list: [LynShenAccount]) {
        guard !list.isEmpty else {
            defaults.removeObject(forKey: Self.accountsKey)
            return
        }
        guard let data = try? JSONEncoder().encode(list) else { return }
        defaults.set(data, forKey: Self.accountsKey)
    }

    private func keychain(for id: String) -> KeychainStore {
        KeychainStore(service: keychainService, account: id)
    }
}
