import XCTest
import Foundation
import RelayControl

/// 用本地 HTTP 服务验证传输层：base 回退、Content-Type 校验、状态码映射、
/// 快照三段拼装。不依赖真实网关。
final class LynShenClientTests: XCTestCase {
    private var server: StubServer!

    override func setUpWithError() throws {
        server = try StubServer()
    }

    override func tearDown() {
        server.stop()
        server = nil
    }

    private func makeClient(bases: [URL]? = nil) -> LynShenClient {
        LynShenClient(timeout: 5, bases: bases ?? [server.baseURL])
    }

    func testStartDeviceAuthorizationUsesReachableBase() async throws {
        server.route("/api/desktop/oauth/device") { _ in
            (200, "application/json", """
            {"device_code":"dc1","expires_in":600,"interval":5,
             "user_code":"E09F89C84259"}
            """)
        }

        let auth = try await makeClient().startDeviceAuthorization()
        XCTAssertEqual(auth.deviceCode, "dc1")
        XCTAssertEqual(auth.userCode, "E09F89C84259")
        XCTAssertEqual(auth.interval, 5)
        XCTAssertEqual(auth.verificationURL.absoluteString,
                       server.baseURL.absoluteString
                       + "/oauth/authorize?user_code=E09F89C84259")
    }

    /// 网关未知路径返回 SPA HTML 200：必须回退到下一个 base。
    func testFallsBackWhenFirstBaseReturnsHTML() async throws {
        let broken = server.baseURL.appendingPathComponent("broken")
        server.route("/broken/api/desktop/oauth/device") { _ in
            (200, "text/html; charset=utf-8", "<!doctype html><html></html>")
        }
        server.route("/api/desktop/oauth/device") { _ in
            (200, "application/json", """
            {"device_code":"dc2","expires_in":600,"interval":5,
             "user_code":"ACD171FE8CC7"}
            """)
        }

        let auth = try await makeClient(bases: [broken, server.baseURL])
            .startDeviceAuthorization()
        XCTAssertEqual(auth.deviceCode, "dc2")
    }

    func testHTMLOnEveryBaseIsInvalidResponse() async {
        server.route("/api/desktop/oauth/device") { _ in
            (200, "text/html", "<html></html>")
        }
        do {
            _ = try await makeClient().startDeviceAuthorization()
            XCTFail("expected failure")
        } catch {
            XCTAssertEqual(error as? LynShenError, .invalidResponse)
        }
    }

    func testUnauthorizedMapsAndDoesNotRetrySecondBase() async {
        server.route("/api/desktop/oauth/me") { _ in
            (401, "application/json", #"{"error":"invalid_token"}"#)
        }
        let counter = Counter()
        server.onRequest = { _ in counter.increment() }

        do {
            _ = try await makeClient(bases: [server.baseURL, server.baseURL])
                .fetchSnapshot(key: "bad")
            XCTFail("expected unauthorized")
        } catch {
            XCTAssertEqual(error as? LynShenError, .unauthorized)
        }
        XCTAssertEqual(counter.value, 1, "401 不应换 base 重试")
    }

    func testSnapshotAssemblesThreeEndpoints() async throws {
        server.route("/api/desktop/oauth/me") { _ in
            (200, "application/json", LynShenAccountParserTests.meJSON)
        }
        server.route("/api/desktop/oauth/live-usage") { _ in
            (200, "application/json", """
            {"cache_hit_rate":0.9732560939058484,"rpm":10,"tpm":1230027,
             "window_seconds":60}
            """)
        }
        server.route("/api/desktop/oauth/plan") { _ in
            (200, "application/json", """
            {"balance_until":null,"bucket":"balance","plan":null,
             "plan_funding":"balance"}
            """)
        }

        let snapshot = try await makeClient().fetchSnapshot(key: "ls_live_ok")
        XCTAssertEqual(snapshot.balance.totalUSD, Decimal(string: "2.307493639"))
        XCTAssertEqual(snapshot.live.rpm, 10)
        XCTAssertEqual(snapshot.live.tpm, 1230027)
        XCTAssertEqual(snapshot.plan.bucket, "balance")
        XCTAssertNil(snapshot.plan.planName)
    }

    func testSnapshotFailsWhenLiveUsageIsMissing() async {
        server.route("/api/desktop/oauth/me") { _ in
            (200, "application/json", LynShenAccountParserTests.meJSON)
        }
        server.route("/api/desktop/oauth/live-usage") { _ in
            (404, "application/json", #"{"error":"not_found"}"#)
        }
        do {
            _ = try await makeClient().fetchSnapshot(key: "k")
            XCTFail("expected failure")
        } catch {
            XCTAssertEqual(error as? LynShenError, .server(404))
        }
    }

    func testBearerHeaderIsSent() async throws {
        let seen = HeaderBox()
        server.route("/api/desktop/oauth/revoke") { request in
            seen.value = request.value(forHTTPHeaderField: "Authorization")
            return (200, "application/json", #"{"success":true}"#)
        }
        try await makeClient().revoke(key: "ls_live_secret")
        XCTAssertEqual(seen.value, "Bearer ls_live_secret")
    }

    func testEmptyKeyNeverHitsNetwork() async {
        do {
            _ = try await makeClient().fetchSnapshot(key: "   ")
            XCTFail("expected unauthorized")
        } catch {
            XCTAssertEqual(error as? LynShenError, .unauthorized)
        }
    }
}

// MARK: - 测试支撑

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func increment() {
        lock.lock(); count += 1; lock.unlock()
    }

    var value: Int {
        lock.lock(); defer { lock.unlock() }; return count
    }
}

private final class HeaderBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: String?

    var value: String? {
        get { lock.lock(); defer { lock.unlock() }; return storage }
        set { lock.lock(); storage = newValue; lock.unlock() }
    }
}

/// 最小 HTTP/1.1 服务：按路径返回固定响应。
final class StubServer: @unchecked Sendable {
    struct Response {
        let status: Int
        let contentType: String
        let body: String
    }

    private let listener: FileHandle
    private let lock = NSLock()
    private var routes: [String: (URLRequest) -> (Int, String, String)] = [:]
    private var isRunning = true
    private let queue = DispatchQueue(label: "stub-server", attributes: .concurrent)

    let port: UInt16
    var onRequest: ((String) -> Void)?

    var baseURL: URL { URL(string: "http://127.0.0.1:\(port)")! }

    init() throws {
        // 绑定端口 0 让系统选空闲端口。
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian

        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw StubError.socket }
        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        let bound = withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, listen(fd, 16) == 0 else {
            close(fd)
            throw StubError.bind
        }

        var actual = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &actual) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &length)
            }
        }
        port = actual.sin_port.bigEndian
        listener = FileHandle(fileDescriptor: fd, closeOnDealloc: true)

        Thread.detachNewThread { [weak self] in self?.acceptLoop(fd: fd) }
    }

    func route(_ path: String,
               _ handler: @escaping (URLRequest) -> (Int, String, String)) {
        lock.lock(); routes[path] = handler; lock.unlock()
    }

    func stop() {
        lock.lock(); isRunning = false; lock.unlock()
        try? listener.close()
    }

    private func acceptLoop(fd: Int32) {
        while true {
            lock.lock(); let running = isRunning; lock.unlock()
            guard running else { return }

            let client = accept(fd, nil, nil)
            guard client >= 0 else { return }
            let handle = FileHandle(fileDescriptor: client, closeOnDealloc: true)
            queue.async { [weak self] in self?.serve(handle) }
        }
    }

    private func serve(_ handle: FileHandle) {
        defer { try? handle.close() }

        var buffer = Data()
        while !buffer.contains(Data("\r\n\r\n".utf8)) {
            let chunk = handle.availableData
            if chunk.isEmpty { return }
            buffer.append(chunk)
        }

        let head = String(decoding: buffer, as: UTF8.self)
        let requestLine = head.split(separator: "\r\n").first ?? ""
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return }
        let path = String(parts[1])
        let headers = parseHeaders(head)

        // 读掉 body（POST 才有，长度按 Content-Length）。
        if let raw = headers["content-length"], let length = Int(raw), length > 0 {
            var body = Data()
            let bodyStart = buffer.range(of: Data("\r\n\r\n".utf8))!.upperBound
            body.append(buffer[bodyStart...])
            while body.count < length {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                body.append(chunk)
            }
        }

        onRequest?(path)

        var request = URLRequest(url: URL(string: "http://127.0.0.1\(path)")!)
        request.httpMethod = String(parts[0])
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }

        lock.lock()
        let handler = routes[path]
        lock.unlock()

        let (status, contentType, body) = handler?(request)
            ?? (404, "application/json", #"{"error":"not_found"}"#)

        let payload = Data(body.utf8)
        let response = "HTTP/1.1 \(status) X\r\n"
            + "Content-Type: \(contentType)\r\n"
            + "Content-Length: \(payload.count)\r\n"
            + "Connection: close\r\n\r\n"
        var out = Data(response.utf8)
        out.append(payload)
        try? handle.write(contentsOf: out)
    }

    private func parseHeaders(_ head: String) -> [String: String] {
        var result: [String: String] = [:]
        for line in head.split(separator: "\r\n").dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[line.startIndex..<colon].lowercased()
            let value = line[line.index(after: colon)...]
                .trimmingCharacters(in: .whitespaces)
            result[key] = value
        }
        return result
    }

    enum StubError: Error {
        case socket
        case bind
    }
}
