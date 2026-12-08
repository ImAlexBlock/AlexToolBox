import Foundation

// MARK: - 设备授权

/// `POST /api/desktop/oauth/device` 的响应解析。
public enum LynShenDeviceAuthorizationParser {
    public static func parse(_ data: Data,
                             base: URL) throws -> LynShenDeviceAuthorization {
        let object = try Fields.object(data)

        guard let deviceCode = Fields.string(object["device_code"]),
              let userCode = Fields.string(object["user_code"]),
              Self.isUserCode(userCode) else {
            throw LynShenError.invalidResponse
        }

        var components = URLComponents(
            url: base.appendingPathComponent("oauth/authorize"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [URLQueryItem(name: "user_code", value: userCode)]
        guard let verificationURL = components?.url else {
            throw LynShenError.invalidResponse
        }

        return LynShenDeviceAuthorization(
            deviceCode: deviceCode,
            userCode: userCode,
            interval: Fields.int(object["interval"]) ?? 5,
            expiresIn: Fields.int(object["expires_in"]) ?? 600,
            verificationURL: verificationURL
        )
    }

    /// 网关给的是 12 位大写十六进制。
    static func isUserCode(_ value: String) -> Bool {
        value.count == 12 && value.allSatisfy { $0.isHexDigit && !$0.isLowercase }
    }
}

// MARK: - 设备码轮询

/// `POST /api/desktop/oauth/token` 的响应解析。错误分支也走 HTTP 200。
public enum LynShenDeviceTokenParser {
    public static func parse(_ data: Data) throws -> LynShenDeviceToken {
        let object = try Fields.object(data)

        if let error = Fields.string(object["error"]) {
            switch error {
            case "authorization_pending": return .pending
            case "slow_down": return .slowDown
            case "access_denied": return .denied
            default: return .expired
            }
        }

        guard let key = Fields.string(object["access_token"]),
              !key.isEmpty,
              let keyID = Fields.string(object["key_id"]),
              let rawUser = object["user"] as? [String: Any],
              let userID = Fields.string(rawUser["id"]) else {
            throw LynShenError.invalidResponse
        }

        let user = LynShenUser(
            id: userID,
            username: Fields.string(rawUser["username"]) ?? "LynShen",
            email: Fields.string(rawUser["email"])
        )
        return .authorized(key: key, keyID: keyID, user: user)
    }
}

// MARK: - 账号资料

/// `GET /api/desktop/oauth/me` 的响应解析。
public enum LynShenAccountParser {
    public static func parse(_ data: Data) throws
        -> (keyID: String?, user: LynShenUser, balance: LynShenBalance) {
        let object = try Fields.object(data)

        guard let rawUser = object["user"] as? [String: Any],
              let userID = Fields.string(rawUser["id"]) else {
            throw LynShenError.invalidResponse
        }

        let user = LynShenUser(
            id: userID,
            username: Fields.string(rawUser["username"]) ?? "LynShen",
            email: Fields.string(rawUser["email"])
        )
        let balance = LynShenBalance(
            totalUSD: Fields.decimal(rawUser["total_balance_usd"]),
            bonusUSD: Fields.decimal(rawUser["bonus_balance_usd"]),
            bonusCNY: Fields.decimal(rawUser["bonus_balance_cny"]),
            unlimited: Fields.bool(rawUser["balance_unlimited"]) ?? false
        )
        return (Fields.string(object["key_id"]), user, balance)
    }
}

// MARK: - 实时用量

/// `GET /api/desktop/oauth/live-usage` 的响应解析。
public enum LynShenLiveUsageParser {
    public static func parse(_ data: Data) throws -> LynShenLiveUsage {
        let object = try Fields.object(data)

        guard let rpm = Fields.int(object["rpm"]),
              let tpm = Fields.int(object["tpm"]) else {
            throw LynShenError.invalidResponse
        }

        var rate = Fields.double(object["cache_hit_rate"])
        if let value = rate, !value.isFinite {
            rate = nil
        }

        return LynShenLiveUsage(
            rpm: rpm,
            tpm: tpm,
            cacheHitRate: rate,
            windowSeconds: Fields.int(object["window_seconds"]) ?? 60
        )
    }
}

// MARK: - 计费方式

/// `GET /api/desktop/oauth/plan` 的响应解析。
public enum LynShenPlanParser {
    public static func parse(_ data: Data) throws -> LynShenPlan {
        let object = try Fields.object(data)

        guard let bucket = Fields.string(object["bucket"]) else {
            throw LynShenError.invalidResponse
        }

        let planName = Fields.string(object["plan"]).flatMap { value in
            value.isEmpty ? nil : value
        }
        return LynShenPlan(
            bucket: bucket,
            planName: planName,
            funding: Fields.string(object["plan_funding"]) ?? "balance"
        )
    }
}

// MARK: - 宽松字段读取

/// 网关的数字字段时而为数字、时而为字符串，缺失时降级为 nil 而不是抛错。
private enum Fields {
    static func object(_ data: Data) throws -> [String: Any] {
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let dictionary = object as? [String: Any] else {
            throw LynShenError.invalidResponse
        }
        return dictionary
    }

    static func string(_ any: Any?) -> String? {
        switch any {
        case let value as String:
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        case let value as NSNumber:
            return value.stringValue
        default:
            return nil
        }
    }

    static func double(_ any: Any?) -> Double? {
        switch any {
        case let value as NSNumber: return value.doubleValue
        case let value as String: return Double(value)
        default: return nil
        }
    }

    static func int(_ any: Any?) -> Int? {
        switch any {
        case let value as NSNumber: return value.intValue
        case let value as String: return Int(value) ?? Double(value).map(Int.init)
        default: return nil
        }
    }

    /// 先按字符串取原始数字，避免经过 Double 丢精度。
    static func decimal(_ any: Any?) -> Decimal? {
        guard let text = string(any) else { return nil }
        return Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))
    }

    static func bool(_ any: Any?) -> Bool? {
        switch any {
        case let value as NSNumber: return value.boolValue
        case let value as String:
            switch value.lowercased() {
            case "true", "1": return true
            case "false", "0": return false
            default: return nil
            }
        default:
            return nil
        }
    }
}
