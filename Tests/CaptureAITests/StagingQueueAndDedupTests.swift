import XCTest
import Foundation
import CoreContracts
import BudgelyLedger
import BudgelyPersistence
import BudgelyCaptureAI
import BudgelyCaptureIntents

final class StagingQueueAndDedupTests: XCTestCase {
    private let userID = UUID(uuidString: "11111111-1111-7111-8111-111111111111")!
    private let bcaID = UUID(uuidString: "a0000000-0000-7000-8000-000000000001")!
    private let gopayID = UUID(uuidString: "a0000000-0000-7000-8000-000000000002")!
    private let foodID = UUID(uuidString: "a0000000-0000-7000-8000-000000000003")!
    private let salaryID = UUID(uuidString: "a0000000-0000-7000-8000-000000000004")!
    private let feeID = UUID(uuidString: "a0000000-0000-7000-8000-000000000005")!

    private func makeAccount(
        id: UUID,
        name: String,
        type: AccountType,
        subtype: AccountSubtype,
        currency: Currency = .idr
    ) -> AccountDTO {
        AccountDTO(
            id: id,
            userID: userID,
            name: name,
            type: type,
            subtype: subtype,
            currency: currency,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
    }

    func testCrossBoundaryFiveMinuteDuplicateDetection() async throws {
        // 10:04:50 UTC vs 10:05:10 UTC (different 5-minute buckets, but only 20 seconds apart!)
        let baseDate = Date(timeIntervalSince1970: 1_700_042_690) // ... 10:04:50
        let crossBoundaryDate = baseDate.addingTimeInterval(20) // ... 10:05:10
        let outsideWindowDate = baseDate.addingTimeInterval(360) // 6 min later

        XCTAssertNotEqual(
            CaptureFingerprintGenerator.floorTo5Minutes(baseDate),
            CaptureFingerprintGenerator.floorTo5Minutes(crossBoundaryDate)
        )

        let queue = StagingQueueManager()

        let ocrDraft = CapturedTransactionDraft(
            userID: userID,
            amountMinor: 35_000,
            currency: .idr,
            intentKind: .expense,
            sourceAccountHint: "gopay",
            merchant: "Kopi Kenangan Senopati",
            occurredAt: baseDate,
            channel: .ocrReceipt,
            redactedSnippet: "OCR receipt",
            externalFingerprint: CaptureFingerprintGenerator.generate(
                accountID: "gopay",
                amountMinor: 35_000,
                currencyCode: "IDR",
                occurredAt: baseDate,
                merchant: "Kopi Kenangan Senopati"
            )
        )

        let shortcutDraft = CapturedTransactionDraft(
            userID: userID,
            amountMinor: 35_000,
            currency: .idr,
            intentKind: .expense,
            sourceAccountHint: "gopay",
            merchant: "KOPI KENANGAN",
            occurredAt: crossBoundaryDate,
            channel: .appleShortcut,
            redactedSnippet: "GoPay alert",
            externalFingerprint: CaptureFingerprintGenerator.generate(
                accountID: "gopay",
                amountMinor: 35_000,
                currencyCode: "IDR",
                occurredAt: crossBoundaryDate,
                merchant: "KOPI KENANGAN"
            )
        )

        let laterDraft = CapturedTransactionDraft(
            userID: userID,
            amountMinor: 35_000,
            currency: .idr,
            intentKind: .expense,
            sourceAccountHint: "gopay",
            merchant: "KOPI KENANGAN",
            occurredAt: outsideWindowDate,
            channel: .appleShortcut,
            redactedSnippet: "Second coffee later",
            externalFingerprint: CaptureFingerprintGenerator.generate(
                accountID: "gopay",
                amountMinor: 35_000,
                currencyCode: "IDR",
                occurredAt: outsideWindowDate,
                merchant: "KOPI KENANGAN"
            )
        )

        let staged1 = await queue.enqueue(ocrDraft)
        let staged2 = await queue.enqueue(shortcutDraft)
        let staged3 = await queue.enqueue(laterDraft)

        XCTAssertEqual(staged1.status, .pendingReview)
        XCTAssertEqual(staged2.status, .possibleDuplicate)
        XCTAssertEqual(staged2.duplicateOfDraftID, staged1.id)
        XCTAssertEqual(staged3.status, .pendingReview)

        // Ensure duplicate is flagged, never silently discarded.
        let all = await queue.allDrafts()
        XCTAssertEqual(all.count, 3)
    }

    func testConfirmDraftPostsZeroSumBalancedEntriesToLocalFirstLedgerStore() async throws {
        let store = LocalFirstLedgerStore()
        let bca = makeAccount(id: bcaID, name: "BCA", type: .asset, subtype: .bank)
        let gopay = makeAccount(id: gopayID, name: "GoPay", type: .asset, subtype: .ewallet)
        let food = makeAccount(id: foodID, name: "Food", type: .expense, subtype: .food)
        let salary = makeAccount(id: salaryID, name: "Salary", type: .income, subtype: .salary)
        let fee = makeAccount(id: feeID, name: "Admin Fee", type: .expense, subtype: .transferFee)

        try await store.registerAccount(bca)
        try await store.registerAccount(gopay)
        try await store.registerAccount(food)
        try await store.registerAccount(salary)
        try await store.registerAccount(fee)

        let queue = StagingQueueManager()
        let nlp = VoiceChatNLPParser()

        // 1. Expense
        let expDraft = try nlp.parse("kopi 35rb pakai gopay", userID: userID, channel: .ocrReceipt)
        let stagedExp = await queue.enqueue(expDraft)
        let postedExp = try await queue.confirmDraft(
            id: stagedExp.id,
            sourceAccount: gopay,
            categoryAccount: food,
            into: store
        )
        XCTAssertEqual(postedExp.source, .ocr)
        XCTAssertEqual(postedExp.externalFingerprint, expDraft.externalFingerprint)
        assertZeroSum(postedExp)

        // 2. Income
        let incDraft = try nlp.parse("gaji 8jt masuk bca", userID: userID, channel: .appleShortcut)
        let stagedInc = await queue.enqueue(incDraft)
        let postedInc = try await queue.confirmDraft(
            id: stagedInc.id,
            destinationAccount: bca,
            categoryAccount: salary,
            into: store
        )
        XCTAssertEqual(postedInc.source, .shortcut)
        XCTAssertEqual(postedInc.externalFingerprint, incDraft.externalFingerprint)
        assertZeroSum(postedInc)

        // 3. Transfer with admin fee (asset-to-asset principal, fee to expense)
        let tfDraft = try nlp.parse("tf 500k bca ke gopay", userID: userID, channel: .chatNLP)
        let stagedTF = await queue.enqueue(tfDraft)
        let postedTF = try await queue.confirmDraft(
            id: stagedTF.id,
            sourceAccount: bca,
            destinationAccount: gopay,
            feeExpenseAccount: fee,
            adminFeeMinor: 2_500,
            into: store
        )
        XCTAssertEqual(postedTF.source, .chat)
        XCTAssertEqual(postedTF.externalFingerprint, tfDraft.externalFingerprint)
        XCTAssertEqual(postedTF.lines.count, 3)
        assertZeroSum(postedTF)

        // 4. Duplicate check against committed ledger entry
        let dupAgainstLedger = await queue.enqueue(expDraft, existingEntries: await store.allEntries())
        XCTAssertEqual(dupAgainstLedger.status, .possibleDuplicate)
        XCTAssertEqual(dupAgainstLedger.duplicateOfEntryID, postedExp.id)
    }

    func testConfirmBatchSkipsLowConfidenceAndReportsFailures() async throws {
        let store = LocalFirstLedgerStore()
        let gopay = makeAccount(id: gopayID, name: "GoPay", type: .asset, subtype: .ewallet)
        let food = makeAccount(id: foodID, name: "Food", type: .expense, subtype: .food)
        try await store.registerAccount(gopay)
        try await store.registerAccount(food)

        let queue = StagingQueueManager()
        let highConf = CapturedTransactionDraft(
            userID: userID,
            amountMinor: 25_000,
            currency: .idr,
            intentKind: .expense,
            merchant: "Tuku",
            confidenceBps: 9_200,
            channel: .chatNLP,
            externalFingerprint: "fp-high"
        )
        let lowConf = CapturedTransactionDraft(
            userID: userID,
            amountMinor: 15_000,
            currency: .idr,
            intentKind: .expense,
            merchant: "Unknown",
            confidenceBps: 6_000,
            channel: .ocrReceipt,
            externalFingerprint: "fp-low"
        )
        let missingAcct = CapturedTransactionDraft(
            userID: userID,
            amountMinor: 40_000,
            currency: .idr,
            intentKind: .expense,
            merchant: "Mystery Shop",
            confidenceBps: 8_500,
            channel: .chatNLP,
            externalFingerprint: "fp-missing"
        )

        _ = await queue.enqueue(highConf)
        _ = await queue.enqueue(lowConf)
        _ = await queue.enqueue(missingAcct)

        let result = await queue.confirmBatch(
            draftIDs: [highConf.id, lowConf.id, missingAcct.id],
            skipLowConfidence: true,
            resolveAccounts: { draft in
                if draft.id == missingAcct.id {
                    return StagingAccountResolution()
                }
                return StagingAccountResolution(sourceAccount: gopay, categoryAccount: food)
            },
            into: store
        )

        XCTAssertEqual(result.confirmed.count, 1)
        XCTAssertEqual(result.skippedLowConfidenceIDs, [lowConf.id])
        XCTAssertEqual(result.failures.count, 1)
        XCTAssertEqual(result.failures.first?.error, .missingAccount("source"))
    }

    func testConcurrentConfirmDraftPostsExactlyOnce() async throws {
        let store = LocalFirstLedgerStore()
        let gopay = makeAccount(id: gopayID, name: "GoPay", type: .asset, subtype: .ewallet)
        let food = makeAccount(id: foodID, name: "Food", type: .expense, subtype: .food)
        try await store.registerAccount(gopay)
        try await store.registerAccount(food)

        let queue = StagingQueueManager()
        let draft = CapturedTransactionDraft(
            userID: userID,
            amountMinor: 35_000,
            currency: .idr,
            intentKind: .expense,
            merchant: "Kopi Kenangan",
            confidenceBps: 9_500,
            channel: .ocrReceipt,
            externalFingerprint: "fp-concurrent-confirm"
        )
        _ = await queue.enqueue(draft)

        let targetDraftID = draft.id
        let outcomes: [Result<PostedJournalEntry, CaptureError>] = await withTaskGroup(
            of: Result<PostedJournalEntry, CaptureError>.self
        ) { group in
            for _ in 0..<2 {
                group.addTask {
                    do {
                        let entry = try await queue.confirmDraft(
                            id: targetDraftID,
                            sourceAccount: gopay,
                            categoryAccount: food,
                            into: store
                        )
                        return .success(entry)
                    } catch let error as CaptureError {
                        return .failure(error)
                    } catch {
                        return .failure(.unsupportedFormat(String(describing: error)))
                    }
                }
            }
            var collected: [Result<PostedJournalEntry, CaptureError>] = []
            for await result in group {
                collected.append(result)
            }
            return collected
        }

        let successes = outcomes.compactMap { result -> PostedJournalEntry? in
            if case .success(let entry) = result { return entry }
            return nil
        }
        let failures = outcomes.compactMap { result -> CaptureError? in
            if case .failure(let error) = result { return error }
            return nil
        }

        XCTAssertEqual(successes.count, 1)
        XCTAssertEqual(failures.count, 1)
        XCTAssertEqual(failures.first, .draftAlreadyProcessed(targetDraftID))
        XCTAssertEqual(successes.first?.idempotencyKey, targetDraftID)

        let entries = await store.allEntries()
        XCTAssertEqual(entries.count, 1)
        assertZeroSum(entries[0])
    }

    func testAppGroupShortcutsBridgeEndToEnd() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("budgely-appgroup-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let bridge = AppGroupShortcutsBridge(containerURL: tempDir)
        let alert = "BCA: Transaksi Debit Rp 125.000,00 di KOPI KENANGAN SENOPATI pada 29/12/2026 10:15."
        let t1 = Date(timeIntervalSince1970: 1_700_042_690.456) // 10:04:50.456
        let t2 = t1.addingTimeInterval(20) // 10:05:10.456 (cross-boundary ±5 min)

        // 1. Missing session must fail cleanly — never fall back to a placeholder UUID.
        do {
            _ = try await bridge.ingestAlertText(alert, occurredAt: t1)
            XCTFail("Expected missingAccount when App Group session is absent")
        } catch let error as CaptureError {
            XCTAssertEqual(error, .missingAccount("No authenticated App Group session"))
        }

        // 2. Write non-secret AppGroupSessionState using fractional-second ISO-8601 (matching AppGroupContainerStore).
        let session = AppGroupSessionState(
            activeUserID: userID,
            defaultCurrency: .idr,
            defaultPaymentAccountID: bcaID,
            defaultExpenseCategoryAccountID: foodID,
            updatedAt: t1
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, enc in
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            var container = enc.singleValueContainer()
            try container.encode(formatter.string(from: date))
        }
        let sessionURL = tempDir.appendingPathComponent(BudgelyAppGroupConfig.sessionStateFilename)
        try encoder.encode(session).write(to: sessionURL, options: [.atomic])

        let loadedSession = try await bridge.readSessionState()
        XCTAssertEqual(loadedSession?.activeUserID, userID)
        XCTAssertEqual(loadedSession?.updatedAt.timeIntervalSince1970 ?? 0, t1.timeIntervalSince1970, accuracy: 0.002)

        // 3. Ingest BCA alert and duplicate alert across separate invocations.
        let first = try await bridge.ingestAlertText(alert, occurredAt: t1)
        XCTAssertEqual(first.userID, userID)
        XCTAssertEqual(first.amountMinor, 125_000)
        XCTAssertEqual(first.sourceAccountHint, "bca")
        XCTAssertEqual(first.status, .pendingReview)

        let second = try await bridge.ingestAlertText(alert, occurredAt: t2)
        XCTAssertEqual(second.userID, userID)
        XCTAssertEqual(second.status, .possibleDuplicate)
        XCTAssertEqual(second.duplicateOfDraftID, first.id)

        // 4. Drain queued drafts into StagingQueueManager and verify fractional-second occurredAt round-trip + queue cleared.
        let stagingQueue = StagingQueueManager()
        let drained = try await bridge.drainQueuedDrafts(into: stagingQueue, existingEntries: [])
        XCTAssertEqual(drained.count, 2)
        XCTAssertEqual(drained[0].status, .pendingReview)
        XCTAssertEqual(drained[0].occurredAt.timeIntervalSince1970, t1.timeIntervalSince1970, accuracy: 0.002)
        XCTAssertEqual(drained[1].status, .possibleDuplicate)
        XCTAssertEqual(drained[1].occurredAt.timeIntervalSince1970, t2.timeIntervalSince1970, accuracy: 0.002)
        XCTAssertEqual(drained[1].duplicateOfDraftID, drained[0].id)

        let secondDrain = try await bridge.drainQueuedDrafts(into: stagingQueue, existingEntries: [])
        XCTAssertTrue(secondDrain.isEmpty)

        // 5. Confirm non-duplicate draft into LocalFirstLedgerStore and verify zero-sum balance.
        let store = LocalFirstLedgerStore()
        let bca = makeAccount(id: bcaID, name: "BCA", type: .asset, subtype: .bank)
        let food = makeAccount(id: foodID, name: "Food", type: .expense, subtype: .food)
        try await store.registerAccount(bca)
        try await store.registerAccount(food)

        let posted = try await stagingQueue.confirmDraft(
            id: drained[0].id,
            sourceAccount: bca,
            categoryAccount: food,
            into: store
        )
        XCTAssertEqual(posted.source, .shortcut)
        XCTAssertEqual(posted.externalFingerprint, drained[0].externalFingerprint)
        XCTAssertEqual(posted.idempotencyKey, drained[0].id)
        assertZeroSum(posted)
    }

    private func assertZeroSum(_ entry: PostedJournalEntry, file: StaticString = #filePath, line: UInt = #line) {
        var debits: Int64 = 0
        var credits: Int64 = 0
        for lineItem in entry.lines {
            if lineItem.side == .debit {
                debits += lineItem.amount.amountMinor
            } else {
                credits += lineItem.amount.amountMinor
            }
        }
        XCTAssertEqual(debits, credits, "Entry is not zero-sum!", file: file, line: line)
        XCTAssertGreaterThanOrEqual(entry.lines.count, 2, file: file, line: line)
    }
}
