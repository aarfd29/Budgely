import XCTest
import Foundation
@testable import CoreContracts
@testable import BudgelyLedger
@testable import BudgelyPersistence
@testable import BudgelySecurity

#if canImport(SwiftData)
import SwiftData
#endif

private actor InMemoryLedgerPersistenceBackend: LedgerPersistenceBackend {
    var accountsByID: [UUID: AccountDTO] = [:]
    var entriesByID: [UUID: PostedJournalEntry] = [:]
    var outboxByID: [UUID: SyncOutboxItemDTO] = [:]
    var storedCursor: SyncCursor?

    func loadSnapshot() async throws -> PersistedLedgerSnapshot {
        PersistedLedgerSnapshot(
            accounts: Array(accountsByID.values),
            entries: Array(entriesByID.values),
            outboxItems: Array(outboxByID.values),
            cursor: storedCursor
        )
    }

    func persistAccountAndOutbox(_ account: AccountDTO, outboxItem: SyncOutboxItemDTO) async throws {
        accountsByID[account.id] = account
        outboxByID[outboxItem.id] = outboxItem
    }

    func persistEntryAndOutbox(
        _ entry: PostedJournalEntry,
        reversedOriginalID: UUID?,
        outboxItem: SyncOutboxItemDTO
    ) async throws {
        entriesByID[entry.id] = entry
        if let originalID = reversedOriginalID, let original = entriesByID[originalID] {
            entriesByID[originalID] = PostedJournalEntry(
                id: original.id,
                userID: original.userID,
                idempotencyKey: original.idempotencyKey,
                occurredAt: original.occurredAt,
                postedAt: original.postedAt,
                memo: original.memo,
                source: original.source,
                status: .reversed,
                reversalOfID: original.reversalOfID,
                externalFingerprint: original.externalFingerprint,
                lines: original.lines
            )
        }
        outboxByID[outboxItem.id] = outboxItem
    }

    func persistOutboxUpdate(_ item: SyncOutboxItemDTO) async throws {
        outboxByID[item.id] = item
    }

    func persistSyncCursor(_ cursor: SyncCursor) async throws {
        storedCursor = cursor
    }

    func persistRemoteDelta(
        accounts: [AccountDTO],
        entries: [PostedJournalEntry],
        reversedOriginalIDs: [UUID]
    ) async throws {
        for account in accounts {
            accountsByID[account.id] = account
        }
        for entry in entries {
            entriesByID[entry.id] = entry
        }
        for originalID in reversedOriginalIDs {
            if let original = entriesByID[originalID] {
                entriesByID[originalID] = PostedJournalEntry(
                    id: original.id,
                    userID: original.userID,
                    idempotencyKey: original.idempotencyKey,
                    occurredAt: original.occurredAt,
                    postedAt: original.postedAt,
                    memo: original.memo,
                    source: original.source,
                    status: .reversed,
                    reversalOfID: original.reversalOfID,
                    externalFingerprint: original.externalFingerprint,
                    lines: original.lines
                )
            }
        }
    }
}

private actor InMemoryVirtualCardPersistenceBackend: VirtualCardPersistenceBackend {
    var cardsByID: [UUID: VirtualCardMetadataDTO] = [:]

    func loadAllCards() async throws -> [VirtualCardMetadataDTO] {
        Array(cardsByID.values)
    }

    func upsertCard(_ card: VirtualCardMetadataDTO) async throws {
        cardsByID[card.id] = card
    }

    func deleteCard(id: UUID) async throws {
        cardsByID.removeValue(forKey: id)
    }
}

private actor StubAuthProvider: BiometricAuthProvider {
    let result: BiometricAuthResult
    init(result: BiometricAuthResult = .authenticated) {
        self.result = result
    }
    func canEvaluateBiometrics() async -> Bool { true }
    func authenticate(reason: String, allowPasscodeFallback: Bool) async -> BiometricAuthResult {
        result
    }
}

final class PersistenceHydrationTests: XCTestCase {
    private func runRoundTrip(
        ledgerBackend: any LedgerPersistenceBackend,
        cardBackend: any VirtualCardPersistenceBackend
    ) async throws {
        let userID = UUIDv7.generate()
        let baseDate = Date(timeIntervalSince1970: 1_767_000_000)

        let store1 = LocalFirstLedgerStore(persistenceBackend: ledgerBackend)
        let secretStore = InMemorySecretStore()
        let auth = StubAuthProvider()
        let vault1 = VirtualCardVaultManager(
            secretStore: secretStore,
            authProvider: auth,
            persistenceBackend: cardBackend
        )

        let bca = AccountDTO(
            id: UUIDv7.generate(at: baseDate),
            userID: userID,
            name: "BCA Utama",
            type: .asset,
            subtype: .bank,
            institutionCode: "bca",
            currency: .idr,
            createdAt: baseDate,
            updatedAt: baseDate
        )
        let gopay = AccountDTO(
            id: UUIDv7.generate(at: baseDate.addingTimeInterval(1)),
            userID: userID,
            name: "GoPay",
            type: .asset,
            subtype: .ewallet,
            institutionCode: "gopay",
            currency: .idr,
            createdAt: baseDate.addingTimeInterval(1),
            updatedAt: baseDate.addingTimeInterval(1)
        )
        let food = AccountDTO(
            id: UUIDv7.generate(at: baseDate.addingTimeInterval(2)),
            userID: userID,
            name: "Makanan",
            type: .expense,
            subtype: .food,
            currency: .idr,
            createdAt: baseDate.addingTimeInterval(2),
            updatedAt: baseDate.addingTimeInterval(2)
        )
        let fee = AccountDTO(
            id: UUIDv7.generate(at: baseDate.addingTimeInterval(3)),
            userID: userID,
            name: "Biaya Admin",
            type: .expense,
            subtype: .transferFee,
            currency: .idr,
            createdAt: baseDate.addingTimeInterval(3),
            updatedAt: baseDate.addingTimeInterval(3)
        )
        let equity = AccountDTO(
            id: UUIDv7.generate(at: baseDate.addingTimeInterval(4)),
            userID: userID,
            name: "Saldo Awal",
            type: .equity,
            subtype: .openingBalance,
            currency: .idr,
            createdAt: baseDate.addingTimeInterval(4),
            updatedAt: baseDate.addingTimeInterval(4)
        )

        for acct in [bca, gopay, food, fee, equity] {
            try await store1.registerAccount(acct)
        }

        // Opening balance: 1_000_000 IDR into BCA
        let openingDraft = JournalDraft(
            userID: userID,
            occurredAt: baseDate.addingTimeInterval(10),
            memo: "Saldo awal",
            lines: [
                JournalLineDraft(accountID: bca.id, side: .debit, amount: Money(amountMinor: 1_000_000, currency: .idr)),
                JournalLineDraft(accountID: equity.id, side: .credit, amount: Money(amountMinor: 1_000_000, currency: .idr)),
            ]
        )
        _ = try await store1.post(openingDraft)

        // Expense 50_000 IDR
        let expenseDraft = try JournalBuilders.expense(
            userID: userID,
            occurredAt: baseDate.addingTimeInterval(20),
            memo: "Kopi",
            expenseAccountID: food.id,
            paymentAccountID: bca.id,
            amount: Money(amountMinor: 50_000, currency: .idr)
        )
        let expenseEntry = try await store1.post(expenseDraft)

        // Asset-to-asset transfer 200_000 + admin fee 2_500
        let transferDraft = try JournalBuilders.transfer(
            userID: userID,
            occurredAt: baseDate.addingTimeInterval(30),
            memo: "Top Up GoPay",
            fromAccountID: bca.id,
            toAccountID: gopay.id,
            amount: Money(amountMinor: 200_000, currency: .idr),
            adminFee: Money(amountMinor: 2_500, currency: .idr),
            feeExpenseAccountID: fee.id
        )
        _ = try await store1.post(transferDraft)

        // Immutable reversal of Kopi expense
        _ = try await store1.reverse(
            entryID: expenseEntry.id,
            reason: "Salah input",
            at: baseDate.addingTimeInterval(40)
        )

        // Simulate one in-flight outbox item before cold restart
        let initialOutbox = await store1.allOutboxItems()
        let firstOutboxID = try XCTUnwrap(initialOutbox.first?.id)
        try await store1.markOutboxInFlight(id: firstOutboxID, at: baseDate.addingTimeInterval(50))

        // Persist full SyncCursor
        let expectedCursor = SyncCursor(
            lastSyncedAt: baseDate.addingTimeInterval(60),
            lastEntryID: expenseEntry.id,
            accountsLastSyncedAt: baseDate.addingTimeInterval(55),
            entriesLastSyncedAt: baseDate.addingTimeInterval(60),
            accountsCursorRaw: "acct_tok_1",
            entriesCursorRaw: "ent_tok_2"
        )
        await store1.updateSyncCursor(expectedCursor)

        // Save virtual card metadata (masked only) + Keychain secret
        let cardID = UUIDv7.generate(at: baseDate.addingTimeInterval(70))
        let cardMeta = VirtualCardMetadataDTO(
            id: cardID,
            userID: userID,
            linkedAccountID: bca.id,
            displayName: "Blu Virtual Card",
            issuerName: "Blu by BCA",
            cardholderName: "Budi Santoso",
            cardKind: .credit,
            network: .mastercard,
            last4: "4821",
            expiryMonth: 8,
            expiryYear: 2029,
            themeStyle: .midnightIndigo,
            creditLimitMinor: 10_000_000,
            isFrozen: false,
            sortOrder: 0,
            createdAt: baseDate.addingTimeInterval(70),
            updatedAt: baseDate.addingTimeInterval(70)
        )
        try await vault1.saveCardMetadata(cardMeta)
        _ = try await vault1.setFrozen(cardID: cardID, userID: userID, isFrozen: true, at: baseDate.addingTimeInterval(80))
        try await vault1.saveSensitivePayload(
            VirtualCardSensitivePayload(fullNumberDigits: "5212345678904821"),
            forCardID: cardID,
            userID: userID
        )

        // Cold restart: fresh store + fresh vault hydrated strictly from persistence backend
        let store2 = LocalFirstLedgerStore(persistenceBackend: ledgerBackend)
        try await store2.loadFromPersistence()

        let hydratedAccounts = await store2.allAccounts()
        let hydratedEntries = await store2.allEntries()
        let hydratedOutbox = await store2.allOutboxItems()
        let hydratedCursor = await store2.syncCursor()

        XCTAssertEqual(hydratedAccounts.count, 5)
        XCTAssertEqual(hydratedEntries.count, 4) // opening + expense + transfer + reversal
        XCTAssertEqual(hydratedOutbox.count, initialOutbox.count) // hydration must NOT duplicate outbox
        XCTAssertEqual(hydratedOutbox.first(where: { $0.id == firstOutboxID })?.status, .pending) // stale inFlight reset
        XCTAssertEqual(hydratedCursor, expectedCursor)

        let bcaBalance = try AccountBalanceCalculator.balance(for: bca, entries: hydratedEntries)
        let gopayBalance = try AccountBalanceCalculator.balance(for: gopay, entries: hydratedEntries)
        let foodBalance = try AccountBalanceCalculator.balance(for: food, entries: hydratedEntries)
        let feeBalance = try AccountBalanceCalculator.balance(for: fee, entries: hydratedEntries)
        let originalAfterHydrate = try XCTUnwrap(hydratedEntries.first(where: { $0.id == expenseEntry.id }))

        XCTAssertEqual(bcaBalance.amountMinor, 797_500) // 1_000_000 - 200_000 - 2_500 (50_000 reversed!)
        XCTAssertEqual(gopayBalance.amountMinor, 200_000)
        XCTAssertEqual(foodBalance.amountMinor, 0)
        XCTAssertEqual(feeBalance.amountMinor, 2_500)
        XCTAssertEqual(originalAfterHydrate.status, .reversed)

        // Cold restart vault: metadata persisted, zero PAN/CVV in persistence backend
        let vault2 = VirtualCardVaultManager(
            secretStore: secretStore,
            authProvider: auth,
            persistenceBackend: cardBackend
        )
        try await vault2.loadFromPersistence()
        let hydratedCards = await vault2.allCards(for: userID)
        XCTAssertEqual(hydratedCards.count, 1)
        XCTAssertEqual(hydratedCards.first?.last4, "4821")
        XCTAssertEqual(hydratedCards.first?.isFrozen, true)

        let encodedMeta = try JSONEncoder().encode(hydratedCards)
        let encodedMetaString = String(decoding: encodedMeta, as: UTF8.self)
        XCTAssertFalse(encodedMetaString.contains("5212345678904821"))

        // Keychain secret still reveals properly after biometric auth
        let session = try await vault2.revealSensitivePayload(
            forCardID: cardID,
            userID: userID,
            reason: "Verify persistence",
            at: baseDate.addingTimeInterval(90)
        )
        XCTAssertEqual(session.payload.fullNumberDigits, "5212345678904821")

        // Delete persists across cold restart
        try await vault2.deleteCard(id: cardID, userID: userID)
        let persistedAfterDelete = try await cardBackend.loadAllCards()
        XCTAssertTrue(persistedAfterDelete.isEmpty)
    }

    func testInMemoryBackendColdRestartRoundTrip() async throws {
        let ledgerBackend = InMemoryLedgerPersistenceBackend()
        let cardBackend = InMemoryVirtualCardPersistenceBackend()
        try await runRoundTrip(ledgerBackend: ledgerBackend, cardBackend: cardBackend)
    }

    #if canImport(SwiftData)
    func testSwiftDataBudgelyStoreColdRestartRoundTrip() async throws {
        let container = try BudgelyModelContainerFactory.makeContainer(inMemoryOnly: true)
        let swiftDataStore = SwiftDataBudgelyStore(modelContainer: container)
        try await runRoundTrip(ledgerBackend: swiftDataStore, cardBackend: swiftDataStore)
    }
    #endif
}
