import XCTest
import Foundation
import CoreContracts
import BudgelyLedger

final class DoubleEntryInvariantTests: XCTestCase {
    private let userID = UUIDv7.generate()
    private let t0 = Date(timeIntervalSince1970: 1_735_000_000)

    private func makeAccount(
        name: String,
        type: AccountType,
        subtype: AccountSubtype,
        currency: Currency = .idr,
        isArchived: Bool = false
    ) -> AccountDTO {
        AccountDTO(
            id: UUIDv7.generate(),
            userID: userID,
            name: name,
            type: type,
            subtype: subtype,
            currency: currency,
            isArchived: isArchived,
            createdAt: t0,
            updatedAt: t0
        )
    }

    private func assertThrowsLedgerError(
        _ expected: LedgerError,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ operation: () async throws -> Void
    ) async {
        do {
            try await operation()
            XCTFail("Expected LedgerError.\(expected) to be thrown", file: file, line: line)
        } catch let error as LedgerError {
            XCTAssertEqual(error, expected, file: file, line: line)
        } catch {
            XCTFail("Expected LedgerError.\(expected), got \(error)", file: file, line: line)
        }
    }

    func testBalancedExpenseAndIncomeUpdateDerivedBalancesAndTrialBalance() async throws {
        let engine = LedgerEngine()
        let bca = makeAccount(name: "BCA", type: .asset, subtype: .bank)
        let salary = makeAccount(name: "Gaji", type: .income, subtype: .salary)
        let food = makeAccount(name: "Makanan", type: .expense, subtype: .food)

        try await engine.registerAccount(bca)
        try await engine.registerAccount(salary)
        try await engine.registerAccount(food)

        let incomeDraft = try JournalBuilders.income(
            userID: userID,
            occurredAt: t0,
            memo: "Gaji Januari",
            incomeAccountID: salary.id,
            destinationAccountID: bca.id,
            amount: Money(amountMinor: 10_000_000, currency: .idr)
        )
        let expenseDraft = try JournalBuilders.expense(
            userID: userID,
            occurredAt: t0.addingTimeInterval(60),
            memo: "Kopi",
            expenseAccountID: food.id,
            paymentAccountID: bca.id,
            amount: Money(amountMinor: 35_000, currency: .idr)
        )

        _ = try await engine.post(incomeDraft)
        _ = try await engine.post(expenseDraft)

        let entries = await engine.allEntries()
        XCTAssertEqual(entries.count, 2)
        try AccountBalanceCalculator.verifyZeroSumTrialBalance(entries: entries)

        let bcaBal = try AccountBalanceCalculator.balance(for: bca, entries: entries)
        let salaryBal = try AccountBalanceCalculator.balance(for: salary, entries: entries)
        let foodBal = try AccountBalanceCalculator.balance(for: food, entries: entries)

        XCTAssertEqual(bcaBal.amountMinor, 9_965_000)
        XCTAssertEqual(salaryBal.amountMinor, 10_000_000)
        XCTAssertEqual(foodBal.amountMinor, 35_000)

        let nw = try AccountBalanceCalculator.netWorth(accounts: [bca, salary, food], entries: entries, baseCurrency: .idr)
        XCTAssertEqual(nw.amountMinor, 9_965_000)
    }

    func testRejectsInsufficientLinesNonPositiveAmountAndInvalidFX() async throws {
        let engine = LedgerEngine()
        let cash = makeAccount(name: "Cash", type: .asset, subtype: .cash)
        let food = makeAccount(name: "Food", type: .expense, subtype: .food)
        try await engine.registerAccount(cash)
        try await engine.registerAccount(food)

        let oneLine = JournalDraft(
            userID: userID,
            lines: [
                JournalLineDraft(accountID: food.id, side: .debit, amount: Money(amountMinor: 1_000, currency: .idr)),
            ]
        )
        await assertThrowsLedgerError(.insufficientLines) {
            _ = try await engine.post(oneLine)
        }

        let zeroAmount = JournalDraft(
            userID: userID,
            lines: [
                JournalLineDraft(accountID: food.id, side: .debit, amount: Money(amountMinor: 0, currency: .idr)),
                JournalLineDraft(accountID: cash.id, side: .credit, amount: Money(amountMinor: 0, currency: .idr)),
            ]
        )
        await assertThrowsLedgerError(.nonPositiveAmount) {
            _ = try await engine.post(zeroAmount)
        }

        let badFX = FXSnapshot(baseCurrency: .idr, baseAmountMinor: 1_000, fxRate: 0)
        let invalidFXDraft = JournalDraft(
            userID: userID,
            lines: [
                JournalLineDraft(accountID: food.id, side: .debit, amount: Money(amountMinor: 1_000, currency: .idr), fxSnapshot: badFX),
                JournalLineDraft(accountID: cash.id, side: .credit, amount: Money(amountMinor: 1_000, currency: .idr), fxSnapshot: badFX),
            ]
        )
        await assertThrowsLedgerError(.invalidFXSnapshot) {
            _ = try await engine.post(invalidFXDraft)
        }
    }

    func testRejectsUnbalancedUnknownArchivedAndCurrencyMismatch() async throws {
        let engine = LedgerEngine()
        let cash = makeAccount(name: "Cash", type: .asset, subtype: .cash, currency: .idr)
        let usdCash = makeAccount(name: "USD Wallet", type: .asset, subtype: .cash, currency: .usd)
        let archived = makeAccount(name: "Old Bank", type: .asset, subtype: .bank, isArchived: true)
        let food = makeAccount(name: "Food", type: .expense, subtype: .food, currency: .idr)
        try await engine.registerAccount(cash)
        try await engine.registerAccount(usdCash)
        try await engine.registerAccount(archived)
        try await engine.registerAccount(food)

        let unbalanced = JournalDraft(
            userID: userID,
            lines: [
                JournalLineDraft(accountID: food.id, side: .debit, amount: Money(amountMinor: 50_000, currency: .idr)),
                JournalLineDraft(accountID: cash.id, side: .credit, amount: Money(amountMinor: 49_999, currency: .idr)),
            ]
        )
        await assertThrowsLedgerError(.unbalancedEntry(currencyCode: "IDR", debitMinor: 50_000, creditMinor: 49_999)) {
            _ = try await engine.post(unbalanced)
        }

        let unknownID = UUIDv7.generate()
        let unknownDraft = JournalDraft(
            userID: userID,
            lines: [
                JournalLineDraft(accountID: unknownID, side: .debit, amount: Money(amountMinor: 10_000, currency: .idr)),
                JournalLineDraft(accountID: cash.id, side: .credit, amount: Money(amountMinor: 10_000, currency: .idr)),
            ]
        )
        await assertThrowsLedgerError(.unknownAccount(unknownID)) {
            _ = try await engine.post(unknownDraft)
        }

        let archivedDraft = JournalDraft(
            userID: userID,
            lines: [
                JournalLineDraft(accountID: food.id, side: .debit, amount: Money(amountMinor: 10_000, currency: .idr)),
                JournalLineDraft(accountID: archived.id, side: .credit, amount: Money(amountMinor: 10_000, currency: .idr)),
            ]
        )
        await assertThrowsLedgerError(.archivedAccount(archived.id)) {
            _ = try await engine.post(archivedDraft)
        }

        let mismatchDraft = JournalDraft(
            userID: userID,
            lines: [
                JournalLineDraft(accountID: food.id, side: .debit, amount: Money(amountMinor: 10_000, currency: .idr)),
                JournalLineDraft(accountID: usdCash.id, side: .credit, amount: Money(amountMinor: 10_000, currency: .idr)),
            ]
        )
        await assertThrowsLedgerError(.currencyMismatch(expected: "USD", actual: "IDR")) {
            _ = try await engine.post(mismatchDraft)
        }
    }

    func testIdempotencyReplayReturnsExistingEntryWithoutDuplication() async throws {
        let engine = LedgerEngine()
        let gopay = makeAccount(name: "GoPay", type: .asset, subtype: .ewallet)
        let food = makeAccount(name: "Food", type: .expense, subtype: .food)
        try await engine.registerAccount(gopay)
        try await engine.registerAccount(food)

        let idemKey = UUIDv7.generate()
        let draft1 = try JournalBuilders.expense(
            userID: userID,
            idempotencyKey: idemKey,
            occurredAt: t0,
            memo: "Kopi Susu",
            expenseAccountID: food.id,
            paymentAccountID: gopay.id,
            amount: Money(amountMinor: 28_000, currency: .idr)
        )
        let draft2 = try JournalBuilders.expense(
            userID: userID,
            idempotencyKey: idemKey,
            occurredAt: t0.addingTimeInterval(5),
            memo: "Kopi Susu Retry",
            expenseAccountID: food.id,
            paymentAccountID: gopay.id,
            amount: Money(amountMinor: 28_000, currency: .idr)
        )

        let first = try await engine.post(draft1)
        let replay = try await engine.post(draft2)

        XCTAssertEqual(first.id, replay.id)
        let all = await engine.allEntries()
        XCTAssertEqual(all.count, 1)
    }

    func testImmutableReversalCancelsBalanceAndRejectsDoubleReversal() async throws {
        let engine = LedgerEngine()
        let bca = makeAccount(name: "BCA", type: .asset, subtype: .bank)
        let food = makeAccount(name: "Food", type: .expense, subtype: .food)
        try await engine.registerAccount(bca)
        try await engine.registerAccount(food)

        let draft = try JournalBuilders.expense(
            userID: userID,
            occurredAt: t0,
            memo: "Salah input",
            expenseAccountID: food.id,
            paymentAccountID: bca.id,
            amount: Money(amountMinor: 75_000, currency: .idr)
        )
        let original = try await engine.post(draft)

        let reversalKey = UUIDv7.generate()
        let t1 = t0.addingTimeInterval(120)
        let reversal = try await engine.reverse(
            entryID: original.id,
            idempotencyKey: reversalKey,
            occurredAt: t1,
            memo: "Batalkan transaksi"
        )

        XCTAssertEqual(reversal.source, .reversal)
        XCTAssertEqual(reversal.reversalOfID, original.id)
        XCTAssertEqual(reversal.status, .posted)

        // Idempotent replay of the exact reversal key returns existing reversal
        let reversalReplay = try await engine.reverse(
            entryID: original.id,
            idempotencyKey: reversalKey,
            occurredAt: t1.addingTimeInterval(5),
            memo: "Retry reversal"
        )
        XCTAssertEqual(reversalReplay.id, reversal.id)

        // Second distinct reversal of an already-reversed entry is rejected
        await assertThrowsLedgerError(.alreadyReversed(original.id)) {
            _ = try await engine.reverse(
                entryID: original.id,
                idempotencyKey: UUIDv7.generate(),
                occurredAt: t1.addingTimeInterval(10),
                memo: "Double reversal"
            )
        }

        // Original lines remain intact and immutable
        let storedOriginal = await engine.entry(id: original.id)
        XCTAssertEqual(storedOriginal?.status, .reversed)
        XCTAssertEqual(storedOriginal?.lines, original.lines)

        let allEntries = await engine.allEntries()
        XCTAssertEqual(allEntries.count, 2)
        try AccountBalanceCalculator.verifyZeroSumTrialBalance(entries: allEntries)

        // Historical balance before reversal still reflects the expense
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: food, entries: allEntries, asOf: t0).amountMinor, 75_000)
        // Balance after reversal cancels to 0
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: food, entries: allEntries, asOf: t1).amountMinor, 0)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: bca, entries: allEntries, asOf: t1).amountMinor, 0)
    }

    func testCannotMutateTypeOrCurrencyOnceReferenced() async throws {
        let engine = LedgerEngine()
        let cash = makeAccount(name: "Cash", type: .asset, subtype: .cash, currency: .idr)
        let food = makeAccount(name: "Food", type: .expense, subtype: .food, currency: .idr)
        try await engine.registerAccount(cash)
        try await engine.registerAccount(food)

        let draft = try JournalBuilders.expense(
            userID: userID,
            expenseAccountID: food.id,
            paymentAccountID: cash.id,
            amount: Money(amountMinor: 10_000, currency: .idr)
        )
        _ = try await engine.post(draft)

        let changedCurrency = AccountDTO(
            id: cash.id,
            userID: userID,
            name: "Cash",
            type: .asset,
            subtype: .cash,
            currency: .usd
        )
        await assertThrowsLedgerError(.currencyMismatch(expected: "IDR", actual: "USD")) {
            try await engine.registerAccount(changedCurrency)
        }

        let changedType = AccountDTO(
            id: cash.id,
            userID: userID,
            name: "Cash",
            type: .liability,
            subtype: .payable,
            currency: .idr
        )
        await assertThrowsLedgerError(.invalidAccountType(expected: .asset, actual: .liability)) {
            try await engine.registerAccount(changedType)
        }
    }

    func testDuplicateDraftIDRejectedWithoutDuplicatingEntries() async throws {
        let engine = LedgerEngine()
        let cash = makeAccount(name: "Cash", type: .asset, subtype: .cash)
        let food = makeAccount(name: "Food", type: .expense, subtype: .food)
        try await engine.registerAccount(cash)
        try await engine.registerAccount(food)

        let fixedEntryID = UUIDv7.generate()
        let draft1 = try JournalBuilders.expense(
            id: fixedEntryID,
            userID: userID,
            idempotencyKey: UUIDv7.generate(),
            occurredAt: t0,
            expenseAccountID: food.id,
            paymentAccountID: cash.id,
            amount: Money(amountMinor: 25_000, currency: .idr)
        )
        let draft2 = try JournalBuilders.expense(
            id: fixedEntryID,
            userID: userID,
            idempotencyKey: UUIDv7.generate(),
            occurredAt: t0.addingTimeInterval(10),
            expenseAccountID: food.id,
            paymentAccountID: cash.id,
            amount: Money(amountMinor: 30_000, currency: .idr)
        )

        _ = try await engine.post(draft1)
        await assertThrowsLedgerError(.duplicateEntryID(fixedEntryID)) {
            _ = try await engine.post(draft2)
        }

        let all = await engine.allEntries()
        XCTAssertEqual(all.count, 1)
    }

    func testCrossUserOwnershipAndIdempotencyConflictsRejected() async throws {
        let engine = LedgerEngine()
        let otherUserID = UUIDv7.generate()

        let cash = makeAccount(name: "Cash", type: .asset, subtype: .cash)
        let food = makeAccount(name: "Food", type: .expense, subtype: .food)
        let otherCash = AccountDTO(
            id: UUIDv7.generate(),
            userID: otherUserID,
            name: "Other Cash",
            type: .asset,
            subtype: .cash,
            currency: .idr
        )
        let otherFood = AccountDTO(
            id: UUIDv7.generate(),
            userID: otherUserID,
            name: "Other Food",
            type: .expense,
            subtype: .food,
            currency: .idr
        )
        try await engine.registerAccount(cash)
        try await engine.registerAccount(food)
        try await engine.registerAccount(otherCash)
        try await engine.registerAccount(otherFood)

        // Hijacking an existing account ID under a different userID
        let hijackAccount = AccountDTO(
            id: cash.id,
            userID: otherUserID,
            name: "Hijack",
            type: .asset,
            subtype: .cash,
            currency: .idr
        )
        await assertThrowsLedgerError(.ownershipMismatch(expectedUserID: userID, actualUserID: otherUserID)) {
            try await engine.registerAccount(hijackAccount)
        }

        // Posting under userID referencing otherUserID's account
        let crossUserDraft = try JournalBuilders.expense(
            userID: userID,
            expenseAccountID: otherFood.id,
            paymentAccountID: cash.id,
            amount: Money(amountMinor: 10_000, currency: .idr)
        )
        await assertThrowsLedgerError(.ownershipMismatch(expectedUserID: userID, actualUserID: otherUserID)) {
            _ = try await engine.post(crossUserDraft)
        }

        // Posting with another user's idempotencyKey
        let sharedKey = UUIDv7.generate()
        let entryA = try await engine.post(JournalBuilders.expense(
            userID: userID,
            idempotencyKey: sharedKey,
            expenseAccountID: food.id,
            paymentAccountID: cash.id,
            amount: Money(amountMinor: 15_000, currency: .idr)
        ))
        let conflictingPost = try JournalBuilders.expense(
            userID: otherUserID,
            idempotencyKey: sharedKey,
            expenseAccountID: otherFood.id,
            paymentAccountID: otherCash.id,
            amount: Money(amountMinor: 15_000, currency: .idr)
        )
        await assertThrowsLedgerError(.idempotencyConflict(sharedKey)) {
            _ = try await engine.post(conflictingPost)
        }

        // Reusing a normal entry's idempotencyKey for a reversal
        await assertThrowsLedgerError(.idempotencyConflict(sharedKey)) {
            _ = try await engine.reverse(
                entryID: entryA.id,
                idempotencyKey: sharedKey,
                occurredAt: t0.addingTimeInterval(30),
                memo: "Wrong key"
            )
        }

        // Reusing a reversal's idempotencyKey for a different target entry
        let entryB = try await engine.post(JournalBuilders.expense(
            userID: userID,
            expenseAccountID: food.id,
            paymentAccountID: cash.id,
            amount: Money(amountMinor: 20_000, currency: .idr)
        ))
        let reversalKeyA = UUIDv7.generate()
        _ = try await engine.reverse(
            entryID: entryA.id,
            idempotencyKey: reversalKeyA,
            occurredAt: t0.addingTimeInterval(60),
            memo: "Reverse A"
        )
        await assertThrowsLedgerError(.idempotencyConflict(reversalKeyA)) {
            _ = try await engine.reverse(
                entryID: entryB.id,
                idempotencyKey: reversalKeyA,
                occurredAt: t0.addingTimeInterval(90),
                memo: "Reverse B with A's key"
            )
        }
    }

    func testForgedReversalAndReverseOfReversalRejected() async throws {
        let engine = LedgerEngine()
        let cash = makeAccount(name: "Cash", type: .asset, subtype: .cash)
        let food = makeAccount(name: "Food", type: .expense, subtype: .food)
        try await engine.registerAccount(cash)
        try await engine.registerAccount(food)

        let forgedSource = JournalDraft(
            userID: userID,
            source: .reversal,
            lines: [
                JournalLineDraft(accountID: food.id, side: .debit, amount: Money(amountMinor: 5_000, currency: .idr)),
                JournalLineDraft(accountID: cash.id, side: .credit, amount: Money(amountMinor: 5_000, currency: .idr)),
            ]
        )
        do {
            _ = try await engine.post(forgedSource)
            XCTFail("Expected invalidReversal for forged source: .reversal")
        } catch let error as LedgerError {
            guard case .invalidReversal = error else {
                return XCTFail("Expected invalidReversal, got \(error)")
            }
        }

        let forgedLink = JournalDraft(
            userID: userID,
            source: .manual,
            reversalOfID: UUIDv7.generate(),
            lines: [
                JournalLineDraft(accountID: food.id, side: .debit, amount: Money(amountMinor: 5_000, currency: .idr)),
                JournalLineDraft(accountID: cash.id, side: .credit, amount: Money(amountMinor: 5_000, currency: .idr)),
            ]
        )
        do {
            _ = try await engine.post(forgedLink)
            XCTFail("Expected invalidReversal for non-nil reversalOfID")
        } catch let error as LedgerError {
            guard case .invalidReversal = error else {
                return XCTFail("Expected invalidReversal, got \(error)")
            }
        }

        let original = try await engine.post(JournalBuilders.expense(
            userID: userID,
            expenseAccountID: food.id,
            paymentAccountID: cash.id,
            amount: Money(amountMinor: 12_000, currency: .idr)
        ))
        let reversal = try await engine.reverse(
            entryID: original.id,
            idempotencyKey: UUIDv7.generate(),
            occurredAt: t0.addingTimeInterval(30),
            memo: "Undo"
        )

        do {
            _ = try await engine.reverse(
                entryID: reversal.id,
                idempotencyKey: UUIDv7.generate(),
                occurredAt: t0.addingTimeInterval(60),
                memo: "Reverse of reversal"
            )
            XCTFail("Expected invalidReversal when reversing a reversal entry")
        } catch let error as LedgerError {
            guard case .invalidReversal = error else {
                return XCTFail("Expected invalidReversal, got \(error)")
            }
        }
    }

    func testExplicitReversalEntryIDPreservationAndValidation() async throws {
        let engine = LedgerEngine()
        let cash = makeAccount(name: "Cash", type: .asset, subtype: .cash)
        let food = makeAccount(name: "Food", type: .expense, subtype: .food)
        try await engine.registerAccount(cash)
        try await engine.registerAccount(food)

        let existing = try await engine.post(JournalBuilders.expense(
            userID: userID,
            occurredAt: t0,
            expenseAccountID: food.id,
            paymentAccountID: cash.id,
            amount: Money(amountMinor: 10_000, currency: .idr)
        ))
        let target = try await engine.post(JournalBuilders.expense(
            userID: userID,
            occurredAt: t0.addingTimeInterval(10),
            expenseAccountID: food.id,
            paymentAccountID: cash.id,
            amount: Money(amountMinor: 25_000, currency: .idr)
        ))

        // Self-ID rejected
        await assertThrowsLedgerError(.invalidReversal("Reversal entry ID must differ from target entry ID")) {
            _ = try await engine.reverse(
                entryID: target.id,
                reversalEntryID: target.id,
                idempotencyKey: UUIDv7.generate(),
                occurredAt: t0.addingTimeInterval(20),
                memo: "Self reversal ID"
            )
        }

        // Duplicate ID of another existing entry rejected
        await assertThrowsLedgerError(.duplicateEntryID(existing.id)) {
            _ = try await engine.reverse(
                entryID: target.id,
                reversalEntryID: existing.id,
                idempotencyKey: UUIDv7.generate(),
                occurredAt: t0.addingTimeInterval(20),
                memo: "Colliding reversal ID"
            )
        }

        // Explicit server reversal ID preserved on posting
        let serverReversalID = UUIDv7.generate()
        let reversalKey = UUIDv7.generate()
        let reversal = try await engine.reverse(
            entryID: target.id,
            reversalEntryID: serverReversalID,
            idempotencyKey: reversalKey,
            occurredAt: t0.addingTimeInterval(30),
            memo: "Remote reversal"
        )
        XCTAssertEqual(reversal.id, serverReversalID)
        XCTAssertEqual(reversal.reversalOfID, target.id)
        let fetched = await engine.entry(id: serverReversalID)
        XCTAssertEqual(fetched?.id, serverReversalID)

        // Idempotent replay with matching reversalEntryID returns existing reversal
        let replay = try await engine.reverse(
            entryID: target.id,
            reversalEntryID: serverReversalID,
            idempotencyKey: reversalKey,
            occurredAt: t0.addingTimeInterval(35),
            memo: "Replay"
        )
        XCTAssertEqual(replay.id, serverReversalID)

        // Idempotent replay with conflicting reversalEntryID throws idempotencyConflict
        await assertThrowsLedgerError(.idempotencyConflict(reversalKey)) {
            _ = try await engine.reverse(
                entryID: target.id,
                reversalEntryID: UUIDv7.generate(),
                idempotencyKey: reversalKey,
                occurredAt: t0.addingTimeInterval(40),
                memo: "Conflicting replay ID"
            )
        }
    }
}
