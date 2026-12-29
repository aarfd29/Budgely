import XCTest
import Foundation
import CoreContracts
import BudgelySecurity

private actor VaultMockBiometricProvider: BiometricAuthProvider {
    private var nextResult: BiometricAuthResult
    private(set) var authCallCount: Int = 0

    init(nextResult: BiometricAuthResult = .authenticated) {
        self.nextResult = nextResult
    }

    func setResult(_ result: BiometricAuthResult) {
        nextResult = result
    }

    func canEvaluateBiometrics() async -> Bool {
        true
    }

    func authenticate(reason: String, allowPasscodeFallback: Bool) async -> BiometricAuthResult {
        authCallCount += 1
        return nextResult
    }
}

final class VirtualCardVaultTests: XCTestCase {
    private let userA = UUID(uuidString: "11111111-1111-7111-8111-111111111111")!
    private let userB = UUID(uuidString: "22222222-2222-7222-8222-222222222222")!
    private let accountA = UUID(uuidString: "a0000000-0000-7000-8000-000000000001")!
    private let card1ID = UUID(uuidString: "c0000000-0000-7000-8000-000000000001")!
    private let card2ID = UUID(uuidString: "c0000000-0000-7000-8000-000000000002")!

    private func makeCard(
        id: UUID? = nil,
        userID: UUID? = nil,
        linkedAccountID: UUID? = nil,
        displayName: String = "BCA Everyday",
        issuerName: String = "BCA",
        last4: String = "4242",
        expiryMonth: Int = 8,
        expiryYear: Int = 2029,
        creditLimitMinor: Int64? = nil,
        billingCycleDay: Int? = nil,
        sortOrder: Int = 0
    ) -> VirtualCardMetadataDTO {
        VirtualCardMetadataDTO(
            id: id ?? card1ID,
            userID: userID ?? userA,
            linkedAccountID: linkedAccountID ?? accountA,
            displayName: displayName,
            issuerName: issuerName,
            cardholderName: "Alice",
            cardKind: .credit,
            network: .visa,
            last4: last4,
            expiryMonth: expiryMonth,
            expiryYear: expiryYear,
            themeStyle: .obsidianGold,
            creditLimitMinor: creditLimitMinor,
            billingCycleDay: billingCycleDay,
            isFrozen: false,
            sortOrder: sortOrder,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
    }

    func testMetadataValidationAndOwnershipEnforcement() async throws {
        let secretStore = InMemorySecretStore()
        let bio = VaultMockBiometricProvider()
        let validAccount = accountA
        let validUser = userA
        let vault = VirtualCardVaultManager(
            secretStore: secretStore,
            authProvider: bio,
            accountValidator: { accID, uid in accID == validAccount && uid == validUser }
        )

        // Invalid displayName
        do {
            try await vault.saveCardMetadata(makeCard(displayName: "   "))
            XCTFail("Expected invalidDisplayName")
        } catch VirtualCardError.invalidDisplayName {}

        do {
            try await vault.saveCardMetadata(makeCard(displayName: String(repeating: "A", count: 81)))
            XCTFail("Expected invalidDisplayName")
        } catch VirtualCardError.invalidDisplayName {}

        // Invalid issuerName
        do {
            try await vault.saveCardMetadata(makeCard(issuerName: ""))
            XCTFail("Expected invalidIssuerName")
        } catch VirtualCardError.invalidIssuerName {}

        do {
            try await vault.saveCardMetadata(makeCard(issuerName: String(repeating: "B", count: 61)))
            XCTFail("Expected invalidIssuerName")
        } catch VirtualCardError.invalidIssuerName {}

        // Invalid last4
        do {
            try await vault.saveCardMetadata(makeCard(last4: "42A2"))
            XCTFail("Expected invalidLast4")
        } catch VirtualCardError.invalidLast4 {}

        // Invalid expiry
        do {
            try await vault.saveCardMetadata(makeCard(expiryMonth: 13, expiryYear: 2029))
            XCTFail("Expected invalidExpiry")
        } catch VirtualCardError.invalidExpiry(13, 2029) {}

        do {
            try await vault.saveCardMetadata(makeCard(expiryMonth: 8, expiryYear: 2019))
            XCTFail("Expected invalidExpiry")
        } catch VirtualCardError.invalidExpiry(8, 2019) {}

        // Invalid creditLimitMinor
        do {
            try await vault.saveCardMetadata(makeCard(creditLimitMinor: 0))
            XCTFail("Expected invalidCreditLimit")
        } catch VirtualCardError.invalidCreditLimit {}

        // Invalid billingCycleDay
        do {
            try await vault.saveCardMetadata(makeCard(billingCycleDay: 32))
            XCTFail("Expected invalidBillingDay")
        } catch VirtualCardError.invalidBillingDay(32) {}

        // accountValidator rejection
        let unknownAccount = UUID()
        do {
            try await vault.saveCardMetadata(makeCard(linkedAccountID: unknownAccount))
            XCTFail("Expected linkedAccountNotFound")
        } catch VirtualCardError.linkedAccountNotFound(let id) {
            XCTAssertEqual(id, unknownAccount)
        }

        // Valid save succeeds
        try await vault.saveCardMetadata(makeCard(creditLimitMinor: 10_000_000, billingCycleDay: 25))

        // Cross-user overwrite rejected
        do {
            try await vault.saveCardMetadata(makeCard(userID: userB))
            XCTFail("Expected ownershipMismatch")
        } catch VirtualCardError.ownershipMismatch(let expected, let actual) {
            XCTAssertEqual(expected, userA)
            XCTAssertEqual(actual, userB)
        }
    }

    func testSensitivePayloadKeychainOnlyValidationAndDeleteWipe() async throws {
        let secretStore = InMemorySecretStore()
        let bio = VaultMockBiometricProvider()
        let vault = VirtualCardVaultManager(secretStore: secretStore, authProvider: bio)

        try await vault.saveCardMetadata(makeCard(last4: "4242"))

        // Invalid full card number (non-digit / too short)
        do {
            try await vault.saveSensitivePayload(
                VirtualCardSensitivePayload(fullNumberDigits: "4242-4242"),
                forCardID: card1ID,
                userID: userA
            )
            XCTFail("Expected invalidCardNumber")
        } catch VirtualCardError.invalidCardNumber {}

        do {
            try await vault.saveSensitivePayload(
                VirtualCardSensitivePayload(fullNumberDigits: "1234567"),
                forCardID: card1ID,
                userID: userA
            )
            XCTFail("Expected invalidCardNumber")
        } catch VirtualCardError.invalidCardNumber {}

        // last4 mismatch
        do {
            try await vault.saveSensitivePayload(
                VirtualCardSensitivePayload(fullNumberDigits: "4111111111119999"),
                forCardID: card1ID,
                userID: userA
            )
            XCTFail("Expected last4Mismatch")
        } catch VirtualCardError.last4Mismatch {}

        // Valid payload saved strictly in SecretStore
        let payload = VirtualCardSensitivePayload(
            fullNumberDigits: "4111111111114242",
            virtualAccountNumber: "8801081234567890",
            privateNote: "Online shopping only"
        )
        try await vault.saveSensitivePayload(payload, forCardID: card1ID, userID: userA)

        let expectedKey = "budgely.card.sensitive.\(card1ID.uuidString.lowercased())"
        let rawStored = try await secretStore.readCodable(VirtualCardSensitivePayload.self, forKey: expectedKey)
        XCTAssertEqual(rawStored, payload)

        // Delete card wipes both metadata, active reveal session, AND Keychain payload
        _ = try await vault.revealSensitivePayload(forCardID: card1ID, userID: userA, at: Date(timeIntervalSince1970: 1_700_000_000))
        try await vault.deleteCard(id: card1ID, userID: userA)

        let deletedCard = await vault.card(id: card1ID)
        XCTAssertNil(deletedCard)
        let deletedSession = await vault.activeRevealSession(forCardID: card1ID, at: Date(timeIntervalSince1970: 1_700_000_005))
        XCTAssertNil(deletedSession)
        let deletedSecret = try await secretStore.read(forKey: expectedKey)
        XCTAssertNil(deletedSecret)
    }

    func testFreshBiometricRevealStrict30sTTLClockSkewAndHideAll() async throws {
        let secretStore = InMemorySecretStore()
        let bio = VaultMockBiometricProvider(nextResult: .authenticated)
        let vault = VirtualCardVaultManager(secretStore: secretStore, authProvider: bio, revealDurationSeconds: 30)

        try await vault.saveCardMetadata(makeCard(id: card1ID, last4: "4242", sortOrder: 1))
        try await vault.saveCardMetadata(makeCard(id: card2ID, last4: "8888", sortOrder: 0))
        try await vault.saveSensitivePayload(
            VirtualCardSensitivePayload(fullNumberDigits: "4111111111114242"),
            forCardID: card1ID,
            userID: userA
        )

        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let session = try await vault.revealSensitivePayload(forCardID: card1ID, userID: userA, at: t0)
        XCTAssertEqual(session.payload.fullNumberDigits, "4111111111114242")
        XCTAssertEqual(session.expiresAt, t0.addingTimeInterval(30))

        // Active at +29s
        let activeAt29 = await vault.activeRevealSession(forCardID: card1ID, at: t0.addingTimeInterval(29))
        XCTAssertNotNil(activeAt29)

        // Expired & pruned at +30s
        let expiredAt30 = await vault.activeRevealSession(forCardID: card1ID, at: t0.addingTimeInterval(30))
        XCTAssertNil(expiredAt30)
        let stillPruned = await vault.activeRevealSession(forCardID: card1ID, at: t0.addingTimeInterval(5))
        XCTAssertNil(stillPruned)

        // Backward clock skew (-1s) returns nil & prunes session
        _ = try await vault.revealSensitivePayload(forCardID: card1ID, userID: userA, at: t0)
        let skewSession = await vault.activeRevealSession(forCardID: card1ID, at: t0.addingTimeInterval(-1))
        XCTAssertNil(skewSession)
        let afterSkew = await vault.activeRevealSession(forCardID: card1ID, at: t0.addingTimeInterval(5))
        XCTAssertNil(afterSkew)

        // Cancel / fail / unavailable fail closed AND clear prior active session
        _ = try await vault.revealSensitivePayload(forCardID: card1ID, userID: userA, at: t0)
        for failure in [BiometricAuthResult.cancelled, .failed("Mismatch"), .unavailable("No FaceID")] {
            await bio.setResult(failure)
            do {
                _ = try await vault.revealSensitivePayload(forCardID: card1ID, userID: userA, at: t0)
                XCTFail("Expected authenticationRequired for \(failure)")
            } catch VirtualCardError.authenticationRequired {}
            let cleared = await vault.activeRevealSession(forCardID: card1ID, at: t0.addingTimeInterval(1))
            XCTAssertNil(cleared)
        }

        // hideAllRevealed clears multiple active sessions immediately
        await bio.setResult(.authenticated)
        _ = try await vault.revealSensitivePayload(forCardID: card1ID, userID: userA, at: t0)
        _ = try await vault.revealSensitivePayload(forCardID: card2ID, userID: userA, at: t0)
        await vault.hideAllRevealed()
        let s1 = await vault.activeRevealSession(forCardID: card1ID, at: t0.addingTimeInterval(1))
        let s2 = await vault.activeRevealSession(forCardID: card2ID, at: t0.addingTimeInterval(1))
        XCTAssertNil(s1)
        XCTAssertNil(s2)

        // Every reveal invoked fresh biometric auth
        let authCalls = await bio.authCallCount
        XCTAssertEqual(authCalls, 8)
    }

    func testSetFrozenTenantIsolationSortingAndCreditUtilization() async throws {
        let secretStore = InMemorySecretStore()
        let bio = VaultMockBiometricProvider()
        let vault = VirtualCardVaultManager(secretStore: secretStore, authProvider: bio)

        try await vault.saveCardMetadata(makeCard(id: card1ID, userID: userA, displayName: "Second", sortOrder: 2))
        try await vault.saveCardMetadata(makeCard(id: card2ID, userID: userA, displayName: "First", sortOrder: 1))
        let otherCard = makeCard(id: UUID(), userID: userB, displayName: "Bob Card", sortOrder: 0)
        try await vault.saveCardMetadata(otherCard)

        let aliceCards = await vault.allCards(for: userA)
        XCTAssertEqual(aliceCards.map(\.displayName), ["First", "Second"])

        let bobCards = await vault.allCards(for: userB)
        XCTAssertEqual(bobCards.map(\.displayName), ["Bob Card"])

        let frozen = try await vault.setFrozen(
            cardID: card1ID,
            userID: userA,
            isFrozen: true,
            at: Date(timeIntervalSince1970: 1_700_000_500)
        )
        XCTAssertTrue(frozen.isFrozen)

        // Exact Decimal credit utilization
        let ratio = try VirtualCardVaultManager.creditUtilizationRatio(usedMinor: 2_400_000, limitMinor: 10_000_000)
        XCTAssertEqual(ratio, Decimal(string: "0.24"))

        XCTAssertThrowsError(try VirtualCardVaultManager.creditUtilizationRatio(usedMinor: 100, limitMinor: 0))
        XCTAssertThrowsError(try VirtualCardVaultManager.creditUtilizationRatio(usedMinor: -1, limitMinor: 100))
    }
}
