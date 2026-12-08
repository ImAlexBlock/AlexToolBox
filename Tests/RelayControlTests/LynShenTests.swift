import XCTest
import Foundation
import RelayControl
import UsageControl

final class LynShenDeviceAuthorizationParserTests: XCTestCase {
    func testParsesDeviceCodeResponse() throws {
        let json = """
        {"device_code":"59b4a1c2d3e4f5061728394a5b6c7d8e",
         "expires_in":600,"interval":5,"user_code":"E09F89C84259"}
        """
        let base = URL(string: "https://www.lynshen.org")!
        let auth = try LynShenDeviceAuthorizationParser.parse(Data(json.utf8),
                                                             base: base)

        XCTAssertEqual(auth.deviceCode, "59b4a1c2d3e4f5061728394a5b6c7d8e")
        XCTAssertEqual(auth.userCode, "E09F89C84259")
        XCTAssertEqual(auth.interval, 5)
        XCTAssertEqual(auth.expiresIn, 600)

        let components = try XCTUnwrap(
            URLComponents(url: auth.verificationURL, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.host, "www.lynshen.org")
        XCTAssertEqual(components.path, "/oauth/authorize")
        XCTAssertEqual(components.queryItems,
                       [URLQueryItem(name: "user_code", value: "E09F89C84259")])
    }

    func testRejectsMalformedUserCode() {
        let json = """
        {"device_code":"abc","expires_in":600,"interval":5,"user_code":"nope"}
        """
        XCTAssertThrowsError(
            try LynShenDeviceAuthorizationParser.parse(Data(json.utf8),
                                                       base: URL(string: "https://a.b")!)
        ) { error in
            XCTAssertEqual(error as? LynShenError, .invalidResponse)
        }
    }
}

final class LynShenDeviceTokenParserTests: XCTestCase {
    private func parse(_ json: String) throws -> LynShenDeviceToken {
        try LynShenDeviceTokenParser.parse(Data(json.utf8))
    }

    func testPending() throws {
        XCTAssertEqual(try parse(#"{"error":"authorization_pending"}"#), .pending)
    }

    func testSlowDown() throws {
        XCTAssertEqual(try parse(#"{"error":"slow_down"}"#), .slowDown)
    }

    func testExpired() throws {
        XCTAssertEqual(try parse(#"{"error":"expired_token"}"#), .expired)
    }

    func testDenied() throws {
        XCTAssertEqual(try parse(#"{"error":"access_denied"}"#), .denied)
    }

    func testAuthorized() throws {
        let json = """
        {"access_token":"ls_live_abc123","key_id":"a1a3f7aa-0000-4000-8000-00000000abcd",
         "user":{"id":"51be8269-1111-4000-8000-00000000ef01",
                 "username":"AlexBlock","email":"admin@alexblock.org"}}
        """
        guard case let .authorized(key, keyID, user) = try parse(json) else {
            return XCTFail("expected authorized")
        }
        XCTAssertEqual(key, "ls_live_abc123")
        XCTAssertEqual(keyID, "a1a3f7aa-0000-4000-8000-00000000abcd")
        XCTAssertEqual(user.id, "51be8269-1111-4000-8000-00000000ef01")
        XCTAssertEqual(user.username, "AlexBlock")
        XCTAssertEqual(user.email, "admin@alexblock.org")
    }

    func testUnknownErrorFallsBackToExpired() throws {
        XCTAssertEqual(try parse(#"{"error":"something_new"}"#), .expired)
    }
}

final class LynShenAccountParserTests: XCTestCase {
    static let meJSON = """
    {"key_id":"a1a3f7aa-1111-4000-8000-00000000abcd",
     "user":{"avatar_url":null,"balance_unlimited":false,
      "balance_usd":"-0.022583173","bonus_balance_cny":"15.66",
      "bonus_balance_nano_usd":"2330076812","bonus_balance_usd":"2.330076812",
      "email":"admin@alexblock.org","id":"51be8269-1111-4000-8000-00000000ef01",
      "role":"user","total_balance_cny":"15.51",
      "total_balance_nano_usd":"2307493639",
      "total_balance_usd":"2.307493639","username":"AlexBlock"}}
    """

    func testParsesBalance() throws {
        let result = try LynShenAccountParser.parse(Data(Self.meJSON.utf8))

        XCTAssertEqual(result.keyID, "a1a3f7aa-1111-4000-8000-00000000abcd")
        XCTAssertEqual(result.user.username, "AlexBlock")
        XCTAssertEqual(result.balance.totalUSD, Decimal(string: "2.307493639"))
        XCTAssertEqual(result.balance.bonusUSD, Decimal(string: "2.330076812"))
        XCTAssertEqual(result.balance.bonusCNY, Decimal(string: "15.66"))
        XCTAssertFalse(result.balance.unlimited)
    }

    func testMissingBalanceFieldsDegradeToNil() throws {
        let json = """
        {"user":{"id":"u1","username":"Someone","balance_unlimited":true}}
        """
        let result = try LynShenAccountParser.parse(Data(json.utf8))
        XCTAssertNil(result.balance.totalUSD)
        XCTAssertNil(result.balance.bonusUSD)
        XCTAssertNil(result.balance.bonusCNY)
        XCTAssertTrue(result.balance.unlimited)
    }
}

final class LynShenLiveUsageParserTests: XCTestCase {
    func testParsesLiveUsage() throws {
        let json = """
        {"cache_hit_rate":0.9732560939058484,"cache_read_tokens":1188480,
         "input_tokens":1221138,"output_tokens":8889,"rpm":10,"tpm":1230027,
         "window_seconds":60}
        """
        let live = try LynShenLiveUsageParser.parse(Data(json.utf8))

        XCTAssertEqual(live.rpm, 10)
        XCTAssertEqual(live.tpm, 1230027)
        XCTAssertEqual(live.windowSeconds, 60)
        XCTAssertEqual(try XCTUnwrap(live.cacheHitRate),
                       0.9732560939058484, accuracy: 1e-12)
    }

    func testNullCacheHitRate() throws {
        let json = """
        {"cache_hit_rate":null,"rpm":0,"tpm":0,"window_seconds":60}
        """
        let live = try LynShenLiveUsageParser.parse(Data(json.utf8))
        XCTAssertNil(live.cacheHitRate)
        XCTAssertEqual(live.rpm, 0)
        XCTAssertEqual(live.tpm, 0)
    }

    func testNumericStrings() throws {
        let json = """
        {"cache_hit_rate":"0.5","rpm":"10","tpm":"1230027","window_seconds":"60"}
        """
        let live = try LynShenLiveUsageParser.parse(Data(json.utf8))
        XCTAssertEqual(live.rpm, 10)
        XCTAssertEqual(live.tpm, 1230027)
        XCTAssertEqual(live.windowSeconds, 60)
        XCTAssertEqual(try XCTUnwrap(live.cacheHitRate), 0.5, accuracy: 1e-9)
    }

    func testMissingRPMThrows() {
        let json = #"{"tpm":1,"cache_hit_rate":null,"window_seconds":60}"#
        XCTAssertThrowsError(try LynShenLiveUsageParser.parse(Data(json.utf8))) {
            XCTAssertEqual($0 as? LynShenError, .invalidResponse)
        }
    }
}

final class LynShenPlanParserTests: XCTestCase {
    func testBalanceBucket() throws {
        let json = """
        {"balance_until":null,"bucket":"balance","plan":null,"plan_funding":"balance"}
        """
        let plan = try LynShenPlanParser.parse(Data(json.utf8))
        XCTAssertEqual(plan.bucket, "balance")
        XCTAssertNil(plan.planName)
        XCTAssertEqual(plan.funding, "balance")
    }

    func testPlanBucket() throws {
        let json = #"{"bucket":"plan","plan":"Pro","plan_funding":"plan"}"#
        let plan = try LynShenPlanParser.parse(Data(json.utf8))
        XCTAssertEqual(plan.bucket, "plan")
        XCTAssertEqual(plan.planName, "Pro")
        XCTAssertEqual(plan.funding, "plan")
    }
}

final class LynShenErrorTests: XCTestCase {
    func testDescriptionsAreLocalizedChinese() {
        let errors: [LynShenError] = [
            .invalidResponse, .unauthorized, .rateLimited, .server(500),
            .transport("offline"), .deviceDenied, .deviceExpired,
        ]
        for error in errors {
            let text = error.localizedDescription
            XCTAssertFalse(text.isEmpty)
            XCTAssertNotNil(text.range(of: "\\p{Han}", options: .regularExpression),
                            "\(error) 的描述缺少中文")
        }
    }

    func testStatusMapping() {
        XCTAssertEqual(LynShenError.from(statusCode: 401), .unauthorized)
        XCTAssertEqual(LynShenError.from(statusCode: 403), .unauthorized)
        XCTAssertEqual(LynShenError.from(statusCode: 429), .rateLimited)
        XCTAssertEqual(LynShenError.from(statusCode: 502), .server(502))
    }
}

final class LynShenAccountStoreTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!
    private var service = ""

    override func setUp() {
        super.setUp()
        suiteName = "dev.alexblock.alextoolbox.relay.tests"
        defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        service = "dev.alexblock.alextoolbox.lynshen.tests.\(UUID().uuidString)"
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        for account in ["u1", "u2"] {
            KeychainStore(service: service, account: account).delete()
        }
        super.tearDown()
    }

    private func makeStore() -> LynShenAccountStore {
        LynShenAccountStore(defaults: defaults, keychainService: service)
    }

    func testAccountsRoundTrip() {
        let store = makeStore()
        XCTAssertTrue(store.accounts.isEmpty)

        let first = LynShenAccount(id: "u1", username: "AlexBlock",
                                   keyID: "k1", addedAt: Date(timeIntervalSince1970: 100))
        store.upsert(first)
        XCTAssertEqual(store.accounts, [first])

        // 同一 user.id 覆盖而不新增。
        var renamed = first
        renamed.username = "Alex"
        renamed.keyID = "k2"
        store.upsert(renamed)
        XCTAssertEqual(store.accounts, [renamed])

        let second = LynShenAccount(id: "u2", username: "Other", keyID: "k3")
        store.upsert(second)
        XCTAssertEqual(store.accounts.count, 2)
    }

    func testSelectedIDRoundTrip() {
        let store = makeStore()
        XCTAssertNil(store.selectedID)
        store.setSelectedID("u1")
        XCTAssertEqual(store.selectedID, "u1")
        store.setSelectedID(nil)
        XCTAssertNil(store.selectedID)
    }

    func testRemoveClearsAccountAndSelection() {
        let store = makeStore()
        store.upsert(LynShenAccount(id: "u1", username: "A", keyID: "k1"))
        store.setSelectedID("u1")
        store.remove(id: "u1")
        XCTAssertTrue(store.accounts.isEmpty)
        XCTAssertNil(store.selectedID)
    }

    func testKeychainRoundTrip() throws {
        let store = makeStore()
        store.upsert(LynShenAccount(id: "u1", username: "A", keyID: "k1"))
        XCTAssertNil(try store.key(for: "u1"))

        try store.saveKey("ls_live_secret", for: "u1")
        XCTAssertEqual(try store.key(for: "u1"), "ls_live_secret")

        store.remove(id: "u1")
        XCTAssertNil(try store.key(for: "u1"))
    }
}
