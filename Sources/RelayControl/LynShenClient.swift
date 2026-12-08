import Foundation

/// 中转站 HTTP 传输：设备码登录、吊销、读取余额与实时用量。
///
/// 网关未知路径会返回 SPA HTML（HTTP 200 `text/html`），所以每次响应都校验
/// `Content-Type` 含 `json`，否则换下一个 base 重试。
public final class LynShenClient: @unchecked Sendable {
    public static let bases: [URL] = [
        URL(string: "https://www.lynshen.org")!,
        URL(string: "https://api.lynshen.org")!,
    ]

    private static let clientID = "lynshen-desktop"

    private let session: URLSession
    private let timeout: TimeInterval
    private let now: () -> Date
    /// 依次尝试的网关主机；默认两个等价域名。
    private let bases: [URL]

    public init(timeout: TimeInterval = 20,
                bases: [URL] = LynShenClient.bases,
                now: @escaping () -> Date = Date.init) {
        self.timeout = timeout
        self.bases = bases
        self.now = now

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.waitsForConnectivity = false

        // 不跟随重定向，避免 Bearer 凭据被转发到其他主机。
        session = URLSession(configuration: configuration,
                             delegate: NoRedirectDelegate(),
                             delegateQueue: nil)
    }

    // MARK: - 设备码登录

    public func startDeviceAuthorization() async throws -> LynShenDeviceAuthorization {
        let body: [String: Any] = ["client_id": Self.clientID]
        var lastError: LynShenError?

        // send(path:...) 已按 base 顺序回退；这里再试一次是为了用命中的 base
        // 拼出授权页 URL（两个域名等价，任一均可）。
        for base in bases {
            do {
                let data = try await sendOnce(path: Path.device, method: "POST",
                                              body: body, bearer: nil, base: base)
                return try LynShenDeviceAuthorizationParser.parse(data, base: base)
            } catch let error as LynShenError {
                lastError = error
                if error == .unauthorized || error == .rateLimited { throw error }
            }
        }
        throw lastError ?? .invalidResponse
    }

    public func pollDeviceToken(deviceCode: String) async throws -> LynShenDeviceToken {
        let body: [String: Any] = [
            "client_id": Self.clientID,
            "device_code": deviceCode,
        ]
        let data = try await send(path: Path.token, method: "POST", body: body,
                                  bearer: nil)
        return try LynShenDeviceTokenParser.parse(data)
    }

    public func cancelDeviceAuthorization(deviceCode: String) async throws {
        let body: [String: Any] = [
            "client_id": Self.clientID,
            "device_code": deviceCode,
        ]
        _ = try await send(path: Path.cancel, method: "POST", body: body,
                           bearer: nil)
    }

    public func revoke(key: String) async throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw LynShenError.unauthorized }
        _ = try await send(path: Path.revoke, method: "POST", body: [:],
                           bearer: trimmed)
    }

    // MARK: - 账号数据

    /// 依次读取余额、实时用量、计费方式；任一失败整次失败。
    public func fetchSnapshot(key: String) async throws -> LynShenSnapshot {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw LynShenError.unauthorized }

        let meData = try await send(path: Path.me, method: "GET", body: nil,
                                    bearer: trimmed)
        let liveData = try await send(path: Path.liveUsage, method: "GET",
                                      body: nil, bearer: trimmed)
        let planData = try await send(path: Path.plan, method: "GET", body: nil,
                                      bearer: trimmed)

        let account = try LynShenAccountParser.parse(meData)
        let live = try LynShenLiveUsageParser.parse(liveData)
        let plan = try LynShenPlanParser.parse(planData)
        return LynShenSnapshot(balance: account.balance,
                               live: live,
                               plan: plan,
                               fetchedAt: now())
    }

    // MARK: - 请求

    private enum Path {
        static let device = "/api/desktop/oauth/device"
        static let token = "/api/desktop/oauth/token"
        static let cancel = "/api/desktop/oauth/cancel"
        static let revoke = "/api/desktop/oauth/revoke"
        static let me = "/api/desktop/oauth/me"
        static let liveUsage = "/api/desktop/oauth/live-usage"
        static let plan = "/api/desktop/oauth/plan"
    }

    /// 依次尝试各 base；网络错误或非 JSON 响应时换下一个。
    private func send(path: String,
                      method: String,
                      body: [String: Any]?,
                      bearer: String?) async throws -> Data {
        var lastError: LynShenError?
        for base in bases {
            do {
                return try await sendOnce(path: path, method: method, body: body,
                                          bearer: bearer, base: base)
            } catch let error as LynShenError {
                lastError = error
                if error == .unauthorized || error == .rateLimited { throw error }
            }
        }
        throw lastError ?? .invalidResponse
    }

    private func sendOnce(path: String,
                          method: String,
                          body: [String: Any]?,
                          bearer: String?,
                          base: URL) async throws -> Data {
        guard let url = URL(string: path, relativeTo: base) else {
            throw LynShenError.invalidResponse
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("AlexToolBox/1.0 (macOS)", forHTTPHeaderField: "User-Agent")
        if let bearer, !bearer.isEmpty {
            request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw LynShenError.transport(error.localizedDescription)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw LynShenError.transport(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw LynShenError.invalidResponse
        }

        guard (200...299).contains(http.statusCode) else {
            throw LynShenError.from(statusCode: http.statusCode)
        }

        // 未知路径会落到 SPA，返回 HTML 200：必须当失败处理并换 base。
        let contentType = http.value(forHTTPHeaderField: "Content-Type") ?? ""
        guard contentType.lowercased().contains("json") else {
            throw LynShenError.invalidResponse
        }
        return data
    }
}

private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate,
    @unchecked Sendable
{
    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
