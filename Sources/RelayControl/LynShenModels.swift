import Foundation

/// 中转站用户资料（`/api/desktop/oauth/me` 的 `user`）。
public struct LynShenUser: Equatable, Sendable {
    public let id: String
    public let username: String
    public let email: String?

    public init(id: String, username: String, email: String? = nil) {
        self.id = id
        self.username = username
        self.email = email
    }
}

/// 本机保存的一个中转站账号。设备密钥另存钥匙串，用 `id` 作钥匙串 account。
public struct LynShenAccount: Identifiable, Codable, Equatable, Sendable {
    /// 网关 `user.id`（UUID）。同一用户重复登录只覆盖，不新增。
    public let id: String
    public var username: String
    /// 登录返回的 `key_id`。
    public var keyID: String
    public var addedAt: Date

    public init(id: String, username: String, keyID: String, addedAt: Date = Date()) {
        self.id = id
        self.username = username
        self.keyID = keyID
        self.addedAt = addedAt
    }
}

/// 余额（美元为主，赠送额按网关给出的原值保留）。
public struct LynShenBalance: Equatable, Sendable {
    public let totalUSD: Decimal?
    public let bonusUSD: Decimal?
    public let bonusCNY: Decimal?
    public let unlimited: Bool

    public init(totalUSD: Decimal?,
                bonusUSD: Decimal?,
                bonusCNY: Decimal?,
                unlimited: Bool) {
        self.totalUSD = totalUSD
        self.bonusUSD = bonusUSD
        self.bonusCNY = bonusCNY
        self.unlimited = unlimited
    }
}

/// 60 秒窗口的实时用量。
public struct LynShenLiveUsage: Equatable, Sendable {
    public let rpm: Int
    public let tpm: Int
    /// 0…1；`nil` 表示窗口内没有输入 token（网关返回 null）。
    public let cacheHitRate: Double?
    public let windowSeconds: Int

    public init(rpm: Int, tpm: Int, cacheHitRate: Double?, windowSeconds: Int) {
        self.rpm = rpm
        self.tpm = tpm
        self.cacheHitRate = cacheHitRate
        self.windowSeconds = windowSeconds
    }
}

/// 计费方式（`/api/desktop/oauth/plan`）。
public struct LynShenPlan: Equatable, Sendable {
    /// `balance` / `plan`。
    public let bucket: String
    public let planName: String?
    /// `plan` / `balance`。
    public let funding: String

    public init(bucket: String, planName: String?, funding: String) {
        self.bucket = bucket
        self.planName = planName
        self.funding = funding
    }
}

/// 一次完整读取：余额 + 实时用量 + 计费方式。
public struct LynShenSnapshot: Equatable, Sendable {
    public let balance: LynShenBalance
    public let live: LynShenLiveUsage
    public let plan: LynShenPlan
    public let fetchedAt: Date

    public init(balance: LynShenBalance,
                live: LynShenLiveUsage,
                plan: LynShenPlan,
                fetchedAt: Date = Date()) {
        self.balance = balance
        self.live = live
        self.plan = plan
        self.fetchedAt = fetchedAt
    }
}

/// 设备码登录的第一步结果。
public struct LynShenDeviceAuthorization: Equatable, Sendable {
    public let deviceCode: String
    public let userCode: String
    public let interval: Int
    public let expiresIn: Int
    /// 用户授权页，已带 `user_code` 查询项。
    public let verificationURL: URL

    public init(deviceCode: String,
                userCode: String,
                interval: Int,
                expiresIn: Int,
                verificationURL: URL) {
        self.deviceCode = deviceCode
        self.userCode = userCode
        self.interval = interval
        self.expiresIn = expiresIn
        self.verificationURL = verificationURL
    }
}

/// 设备码轮询的一步结果。
public enum LynShenDeviceToken: Equatable, Sendable {
    case pending
    case slowDown
    case expired
    case denied
    case authorized(key: String, keyID: String, user: LynShenUser)
}

/// 中转站接口的失败分类。
public enum LynShenError: LocalizedError, Equatable, Sendable {
    case invalidResponse
    case unauthorized
    case rateLimited
    case server(Int)
    case transport(String)
    case deviceDenied
    case deviceExpired

    public var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "中转站响应格式无法解析"
        case .unauthorized:
            return "设备密钥无效或已被吊销"
        case .rateLimited:
            return "请求过于频繁，请稍后重试"
        case .server(let code):
            return "中转站暂时不可用（HTTP \(code)）"
        case .transport(let message):
            return "网络请求失败：\(message)"
        case .deviceDenied:
            return "浏览器中拒绝了授权"
        case .deviceExpired:
            return "授权码已过期，请重新登录"
        }
    }

    public static func from(statusCode: Int) -> LynShenError {
        switch statusCode {
        case 401, 403: return .unauthorized
        case 429: return .rateLimited
        default: return .server(statusCode)
        }
    }
}
