import XCTest
import Foundation
import CoreContracts
import BudgelyLedger
import BudgelyPersistence

final class LocalFirstOutboxTests: XCTestCase {
    private let userID = UUID(uuidString: "11111111-1111-7111-8111-111111111111")!
    private let otherUserID = UUID(uuidString: "22222222-2222-7222-8222-222222222222")!
    private let foodID = UUID(uuidString: "a0000000-0000-7000-8000-000000000001")!
    private let gopayID = UUID(uuidString: "a0000000-0000-7000-8000-000000000002")!

    private func makeAccount(
        id: UUID,
        userID: UUID? = nil,
        name: String,
        type: AccountType,
        subtype: AccountSubtype,
        currency: Currency = .idr,
        updatedAt: Date = Date(timeIntervalSince1970: 1_700_000_000)
    ) -> AccountDTO {
        AccountDTO(
            id: id,
            userID: userID ?? self.userID,
            name: name,
            type: type,
            subtype: subtype,
            currency: currency,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            updatedAt: updatedAt
        )
    }

    func testAtomicAccountAndPostEnqueuesOutboxAndSkipsIdempotentReplay() async throws {
        let store = LocalFirstLedgerStore()
        let food = makeAccount(id: foodID, name: "Food", type: .expense, subtype: .food)
        let gopay = makeAccount(id: gopayID, name: "GoPay", type: .asset, subtype: .ewallet)

        try await store.registerAccount(food)
        try await store.registerAccount(food)
        try await store.registerAccount(gopay)

        var outbox = await store.allOutboxItems()
        XCTAssertEqual(outbox.count, 2)
        XCTAssertTrue(outbox.allSatisfy { $0.operation == .upsertAccount && $0.status == .pending })

        let idempotencyKey = UUIDv7.generate(at: Date(timeIntervalSince1970: 1_700_000_100))
        let draft = JournalDraft(
            id: UUIDv7.generate(at: Date(timeIntervalSince1970: 1_700_000_100)),
            userID: userID,
            idempotencyKey: idempotencyKey,
            occurredAt: Date(timeIntervalSince1970: 1_700_000_100),
            memo: "Kopi",
            source: .manual,
            lines: [
                JournalLineDraft(accountID: foodID, side: .debit, amount: Money(amountMinor: 35_000, currency: .idr)),
                JournalLineDraft(accountID: gopayID, side: .credit, amount: Money(amountMinor: 35_000, currency: .idr)),
            ]
        )

        let posted1 = try await store.post(draft)
        let posted2 = try await store.post(draft)
        XCTAssertEqual(posted1.id, posted2.id)

        outbox = await store.allOutboxItems()
        let postItems = outbox.filter { $0.operation == .postJournalEntry }
        XCTAssertEqual(postItems.count, 1)
        XCTAssertEqual(postItems.first?.idempotencyKey, idempotencyKey)
        XCTAssertEqual(postItems.first?.entityID, posted1.id)
    }

    func testConcurrentReentrancyProducesSingleOutboxItem() async throws {
        let store = LocalFirstLedgerStore()
        let food = makeAccount(id: foodID, name: "Food", type: .expense, subtype: .food)
        let gopay = makeAccount(id: gopayID, name: "GoPay", type: .asset, subtype: .ewallet)

        // Concurrent registerAccount with identical AccountDTO
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<8 {
                group.addTask { try await store.registerAccount(food) }
                group.addTask { try await store.registerAccount(gopay) }
            }
            try await group.waitForAll()
        }
        let accountOutbox = await store.allOutboxItems().filter { $0.operation == .upsertAccount }
        XCTAssertEqual(accountOutbox.count, 2)

        // Concurrent post with identical idempotencyKey
        let postKey = UUIDv7.generate(at: Date(timeIntervalSince1970: 1_700_000_100))
        let postID = UUIDv7.generate(at: Date(timeIntervalSince1970: 1_700_000_100))
        let draft = JournalDraft(
            id: postID,
            userID: userID,
            idempotencyKey: postKey,
            occurredAt: Date(timeIntervalSince1970: 1_700_000_100),
            memo: "Concurrent kopi",
            lines: [
                JournalLineDraft(accountID: foodID, side: .debit, amount: Money(amountMinor: 35_000, currency: .idr)),
                JournalLineDraft(accountID: gopayID, side: .credit, amount: Money(amountMinor: 35_000, currency: .idr)),
            ]
        )

        let postedResults = try await withThrowingTaskGroup(of: PostedJournalEntry.self) { group in
            for _ in 0..<8 {
                group.addTask { try await store.post(draft) }
            }
            var entries: [PostedJournalEntry] = []
            for try await entry in group {
                entries.append(entry)
            }
            return entries
        }
        XCTAssertEqual(Set(postedResults.map(\.id)), [postID])
        let postOutbox = await store.allOutboxItems().filter { $0.operation == .postJournalEntry }
        XCTAssertEqual(postOutbox.count, 1)

        // Concurrent reverse with identical idempotencyKey
        let revKey = UUIDv7.generate(at: Date(timeIntervalSince1970: 1_700_000_200))
        let revID = UUIDv7.generate(at: Date(timeIntervalSince1970: 1_700_000_200))
        let revResults = try await withThrowingTaskGroup(of: PostedJournalEntry.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    try await store.reverse(
                        entryID: postID,
                        reversalEntryID: revID,
                        idempotencyKey: revKey,
                        occurredAt: Date(timeIntervalSince1970: 1_700_000_200),
                        memo: "Concurrent reversal"
                    )
                }
            }
            var entries: [PostedJournalEntry] = []
            for try await entry in group {
                entries.append(entry)
            }
            return entries
        }
        XCTAssertEqual(Set(revResults.map(\.id)), [revID])
        let revOutbox = await store.allOutboxItems().filter { $0.operation == .reverseJournalEntry }
        XCTAssertEqual(revOutbox.count, 1)
    }

    func testUnbalancedPostLeavesZeroOutboxMutation() async throws {
        let store = LocalFirstLedgerStore()
        try await store.registerAccount(makeAccount(id: foodID, name: "Food", type: .expense, subtype: .food))
        try await store.registerAccount(makeAccount(id: gopayID, name: "GoPay", type: .asset, subtype: .ewallet))

        let badDraft = JournalDraft(
            userID: userID,
            memo: "Unbalanced",
            lines: [
                JournalLineDraft(accountID: foodID, side: .debit, amount: Money(amountMinor: 35_000, currency: .idr)),
                JournalLineDraft(accountID: gopayID, side: .credit, amount: Money(amountMinor: 34_000, currency: .idr)),
            ]
        )

        do {
            _ = try await store.post(badDraft)
            XCTFail("Expected unbalancedEntry error")
        } catch LedgerError.unbalancedEntry {
            // Expected
        }

        let outbox = await store.allOutboxItems()
        XCTAssertEqual(outbox.filter { $0.operation == .postJournalEntry }.count, 0)
    }

    func testReversalEnqueuesSingleOutboxItemOnReplay() async throws {
        let store = LocalFirstLedgerStore()
        try await store.registerAccount(makeAccount(id: foodID, name: "Food", type: .expense, subtype: .food))
        try await store.registerAccount(makeAccount(id: gopayID, name: "GoPay", type: .asset, subtype: .ewallet))

        let draft = JournalDraft(
            userID: userID,
            memo: "Lunch",
            lines: [
                JournalLineDraft(accountID: foodID, side: .debit, amount: Money(amountMinor: 50_000, currency: .idr)),
                JournalLineDraft(accountID: gopayID, side: .credit, amount: Money(amountMinor: 50_000, currency: .idr)),
            ]
        )
        let original = try await store.post(draft)

        let revKey = UUIDv7.generate(at: Date(timeIntervalSince1970: 1_700_000_200))
        let rev1 = try await store.reverse(
            entryID: original.id,
            idempotencyKey: revKey,
            occurredAt: Date(timeIntervalSince1970: 1_700_000_200),
            memo: "Refund"
        )
        let rev2 = try await store.reverse(
            entryID: original.id,
            idempotencyKey: revKey,
            occurredAt: Date(timeIntervalSince1970: 1_700_000_200),
            memo: "Refund replay"
        )
        XCTAssertEqual(rev1.id, rev2.id)

        let outbox = await store.allOutboxItems()
        let revItems = outbox.filter { $0.operation == .reverseJournalEntry }
        XCTAssertEqual(revItems.count, 1)
        XCTAssertEqual(revItems.first?.idempotencyKey, revKey)

        let updatedOriginal = await store.entry(id: original.id)
        XCTAssertEqual(updatedOriginal?.status, .reversed)
    }

    func testRemoteDeltaMergeAppliesLWWAndPreservesExactRemoteReversalID() async throws {
        let store = LocalFirstLedgerStore()
        let t1 = Date(timeIntervalSince1970: 1_700_000_000)
        let t2 = Date(timeIntervalSince1970: 1_700_000_100)
        let t3 = Date(timeIntervalSince1970: 1_700_000_200)

        let food = makeAccount(id: foodID, name: "Food", type: .expense, subtype: .food, updatedAt: t2)
        let gopay = makeAccount(id: gopayID, name: "GoPay", type: .asset, subtype: .ewallet, updatedAt: t2)
        try await store.registerAccount(food)
        try await store.registerAccount(gopay)

        let staleFood = makeAccount(id: foodID, name: "Old Food", type: .expense, subtype: .food, updatedAt: t1)
        let newerGoPay = makeAccount(id: gopayID, name: "GoPay Plus", type: .asset, subtype: .ewallet, updatedAt: t3)

        let remoteEntryID = UUIDv7.generate(at: t2)
        let remoteEntryKey = UUIDv7.generate(at: t2)
        let remoteRevID = UUIDv7.generate(at: t3)
        let remoteRevKey = UUIDv7.generate(at: t3)

        let remoteNormal = PostedJournalEntry(
            id: remoteEntryID,
            userID: userID,
            idempotencyKey: remoteEntryKey,
            occurredAt: t2,
            postedAt: t2,
            memo: "Remote dinner",
            source: .manual,
            status: .reversed,
            lines: [
                PostedJournalLine(
                    id: UUIDv7.generate(at: t2),
                    entryID: remoteEntryID,
                    accountID: foodID,
                    side: .debit,
                    amount: Money(amountMinor: 100_000, currency: .idr),
                    fxSnapshot: .identity(amount: Money(amountMinor: 100_000, currency: .idr))
                ),
                PostedJournalLine(
                    id: UUIDv7.generate(at: t2),
                    entryID: remoteEntryID,
                    accountID: gopayID,
                    side: .credit,
                    amount: Money(amountMinor: 100_000, currency: .idr),
                    fxSnapshot: .identity(amount: Money(amountMinor: 100_000, currency: .idr))
                ),
            ]
        )

        let remoteReversal = PostedJournalEntry(
            id: remoteRevID,
            userID: userID,
            idempotencyKey: remoteRevKey,
            occurredAt: t3,
            postedAt: t3,
            memo: "Cancel remote dinner",
            source: .reversal,
            status: .posted,
            reversalOfID: remoteEntryID,
            lines: [
                PostedJournalLine(
                    id: UUIDv7.generate(at: t3),
                    entryID: remoteRevID,
                    accountID: foodID,
                    side: .credit,
                    amount: Money(amountMinor: 100_000, currency: .idr),
                    fxSnapshot: .identity(amount: Money(amountMinor: 100_000, currency: .idr))
                ),
                PostedJournalLine(
                    id: UUIDv7.generate(at: t3),
                    entryID: remoteRevID,
                    accountID: gopayID,
                    side: .debit,
                    amount: Money(amountMinor: 100_000, currency: .idr),
                    fxSnapshot: .identity(amount: Money(amountMinor: 100_000, currency: .idr))
                ),
            ]
        )

        let batch = RemoteDeltaBatch(
            accounts: [staleFood, newerGoPay],
            entries: [remoteReversal, remoteNormal],
            serverTimestamp: t3
        )
        try await store.applyRemoteDelta(batch)
        try await store.applyRemoteDelta(batch)

        let fetchedFood = await store.account(id: foodID)
        let fetchedGoPay = await store.account(id: gopayID)
        XCTAssertEqual(fetchedFood?.name, "Food")
        XCTAssertEqual(fetchedGoPay?.name, "GoPay Plus")

        let entries = await store.allEntries()
        XCTAssertEqual(entries.count, 2)
        let mergedOriginal = await store.entry(id: remoteEntryID)
        XCTAssertEqual(mergedOriginal?.status, .reversed)

        // Exact remote reversal ID must be preserved locally
        let mergedReversal = await store.entry(id: remoteRevID)
        XCTAssertNotNil(mergedReversal)
        XCTAssertEqual(mergedReversal?.reversalOfID, remoteEntryID)

        let outbox = await store.allOutboxItems()
        XCTAssertEqual(outbox.count, 2)
    }

    func testRemoteDeltaRejectsCrossUserAccountOwnershipOverwrite() async throws {
        let store = LocalFirstLedgerStore()
        try await store.registerAccount(makeAccount(id: foodID, name: "Food", type: .expense, subtype: .food))

        let hijacked = makeAccount(
            id: foodID,
            userID: otherUserID,
            name: "Hijacked",
            type: .expense,
            subtype: .food,
            updatedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        let batch = RemoteDeltaBatch(accounts: [hijacked], entries: [], serverTimestamp: Date())

        do {
            try await store.applyRemoteDelta(batch)
            XCTFail("Expected ownershipMismatch")
        } catch LedgerError.ownershipMismatch {
            // Expected
        }
    }
}
