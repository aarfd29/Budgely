import XCTest
import Foundation
import CoreContracts
import BudgelySecurity

private actor MockBiometricAuthProvider: BiometricAuthProvider {
    private var nextResult: BiometricAuthResult
    private let available: Bool

    init(available: Bool = true, nextResult: BiometricAuthResult = .authenticated) {
        self.available = available
        self.nextResult = nextResult
    }

    func setResult(_ result: BiometricAuthResult) {
        nextResult = result
    }

    func canEvaluateBiometrics() async -> Bool {
        available
    }

    func authenticate(reason: String, allowPasscodeFallback: Bool) async -> BiometricAuthResult {
        nextResult
    }
}

final class BiometricAndSecretStoreTests: XCTestCase {
    func testInMemorySecretStoreCRUDAndAuthTokenBundleRoundTrip() async throws {
        let store = InMemorySecretStore()
        let key = "budgely.auth.tokens"

        let initial = try await store.read(forKey: key)
        XCTAssertNil(initial)

        let bundle = AuthTokenBundle(
            accessToken: "access-abc",
            refreshToken: "refresh-xyz",
            expiresAt: Date(timeIntervalSince1970: 1_750_000_000),
            userID: UUID(uuidString: "11111111-1111-7111-8111-111111111111")!
        )
        try await store.saveCodable(bundle, forKey: key)

        let loaded = try await store.readCodable(AuthTokenBundle.self, forKey: key)
        XCTAssertEqual(loaded, bundle)

        try await store.delete(forKey: key)
        let afterDelete = try await store.readCodable(AuthTokenBundle.self, forKey: key)
        XCTAssertNil(afterDelete)

        try await store.save(Data("one".utf8), forKey: "k1")
        try await store.save(Data("two".utf8), forKey: "k2")
        try await store.clearAll()
        let afterClear1 = try await store.read(forKey: "k1")
        let afterClear2 = try await store.read(forKey: "k2")
        XCTAssertNil(afterClear1)
        XCTAssertNil(afterClear2)
    }

    func testBiometricLockGracePeriodsAndPrivacyShield() async {
        let provider = MockBiometricAuthProvider(nextResult: .authenticated)
        let manager = BiometricLockManager(authProvider: provider, gracePeriod: .immediate, startLocked: true)

        var locked = await manager.isLocked
        var shield = await manager.isPrivacyShieldVisible
        XCTAssertTrue(locked)
        XCTAssertTrue(shield)

        // Unlock succeeds
        let unlockResult = await manager.unlock()
        XCTAssertEqual(unlockResult, .authenticated)
        locked = await manager.isLocked
        shield = await manager.isPrivacyShieldVisible
        XCTAssertFalse(locked)
        XCTAssertFalse(shield)

        // Inactive immediately raises privacy shield without locking
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        await manager.handleScenePhaseChange(.inactive, at: t0)
        shield = await manager.isPrivacyShieldVisible
        locked = await manager.isLocked
        XCTAssertTrue(shield)
        XCTAssertFalse(locked)

        // Returning from inactive directly to active clears shield
        await manager.handleScenePhaseChange(.active, at: t0.addingTimeInterval(1))
        shield = await manager.isPrivacyShieldVisible
        XCTAssertFalse(shield)

        // Immediate grace period locks after background -> active
        await manager.handleScenePhaseChange(.background, at: t0)
        await manager.handleScenePhaseChange(.active, at: t0)
        locked = await manager.isLocked
        shield = await manager.isPrivacyShieldVisible
        XCTAssertTrue(locked)
        XCTAssertTrue(shield)

        // One-minute grace period
        _ = await manager.unlock()
        await manager.setGracePeriod(.oneMinute)
        await manager.handleScenePhaseChange(.background, at: t0)
        await manager.handleScenePhaseChange(.active, at: t0.addingTimeInterval(59))
        locked = await manager.isLocked
        XCTAssertFalse(locked)

        await manager.handleScenePhaseChange(.background, at: t0)
        await manager.handleScenePhaseChange(.active, at: t0.addingTimeInterval(60))
        locked = await manager.isLocked
        XCTAssertTrue(locked)

        // Five-minute grace period
        _ = await manager.unlock()
        await manager.setGracePeriod(.fiveMinutes)
        await manager.handleScenePhaseChange(.background, at: t0)
        await manager.handleScenePhaseChange(.active, at: t0.addingTimeInterval(299))
        locked = await manager.isLocked
        XCTAssertFalse(locked)

        await manager.handleScenePhaseChange(.background, at: t0)
        await manager.handleScenePhaseChange(.active, at: t0.addingTimeInterval(300))
        locked = await manager.isLocked
        XCTAssertTrue(locked)
        // Backward clock skew must fail closed and lock immediately
        _ = await manager.unlock()
        await manager.setGracePeriod(.fiveMinutes)
        await manager.handleScenePhaseChange(.background, at: t0)
        await manager.handleScenePhaseChange(.active, at: t0.addingTimeInterval(-10))
        locked = await manager.isLocked
        shield = await manager.isPrivacyShieldVisible
        XCTAssertTrue(locked)
        XCTAssertTrue(shield)
    }

    func testBiometricCancelFailUnavailableKeepAppLocked() async {
        let provider = MockBiometricAuthProvider(nextResult: .cancelled)
        let manager = BiometricLockManager(authProvider: provider, startLocked: true)

        var res = await manager.unlock()
        XCTAssertEqual(res, .cancelled)
        var locked = await manager.isLocked
        var shield = await manager.isPrivacyShieldVisible
        XCTAssertTrue(locked)
        XCTAssertTrue(shield)

        await provider.setResult(.failed("No match"))
        res = await manager.unlock()
        XCTAssertEqual(res, .failed("No match"))
        locked = await manager.isLocked
        shield = await manager.isPrivacyShieldVisible
        XCTAssertTrue(locked)
        XCTAssertTrue(shield)

        await provider.setResult(.unavailable("Not enrolled"))
        res = await manager.unlock()
        XCTAssertEqual(res, .unavailable("Not enrolled"))
        locked = await manager.isLocked
        shield = await manager.isPrivacyShieldVisible
        XCTAssertTrue(locked)
        XCTAssertTrue(shield)
    }

    func testPrivacyRedactorMasksSensitiveValues() {
        let rawJWT = ["eyJhbGciOiJIUzI1NiJ9", "eyJzdWIiOiIxMjMifQ", "signature123"].joined(separator: ".")
        let sample = "Auth: Bearer secretToken123 apikey=abc123 refresh_token=ref999 access_token:acc888 jwt=\(rawJWT) card=1234567890123456 spent=Rp 35.000, $12.50, GBP 40.00, £19.99"
        let redacted = PrivacyRedactor.redact(sample)

        XCTAssertFalse(redacted.contains("secretToken123"))
        XCTAssertFalse(redacted.contains("abc123"))
        XCTAssertFalse(redacted.contains("ref999"))
        XCTAssertFalse(redacted.contains("acc888"))
        XCTAssertFalse(redacted.contains("eyJhbGciOiJIUzI1NiJ9"))
        XCTAssertFalse(redacted.contains("1234567890123456"))
        XCTAssertTrue(redacted.contains("****3456"))
        XCTAssertFalse(redacted.contains("Rp 35.000"))
        XCTAssertFalse(redacted.contains("$12.50"))
        XCTAssertFalse(redacted.contains("GBP 40.00"))
        XCTAssertFalse(redacted.contains("£19.99"))
        XCTAssertTrue(redacted.contains("Bearer [REDACTED]"))
        XCTAssertTrue(redacted.contains("apikey=[REDACTED]"))
        XCTAssertTrue(redacted.contains("refresh_token=[REDACTED]"))
        XCTAssertTrue(redacted.contains("access_token:[REDACTED]"))
        XCTAssertTrue(redacted.contains("[REDACTED_AMOUNT]"))
    }
}
