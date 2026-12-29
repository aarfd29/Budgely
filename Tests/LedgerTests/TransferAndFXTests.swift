import XCTest
import Foundation
import CoreContracts
import BudgelyLedger

final class TransferAndFXTests: XCTestCase {
    private let userID = UUIDv7.generate()
    private let t0 = Date(timeIntervalSince1970: 1_735_100_000)

    private func makeAccount(
        name: String,
        type: AccountType,
        subtype: AccountSubtype,
        currency: Currency = .idr
    ) -> AccountDTO {
        AccountDTO(
            id: UUIDv7.generate(),
            userID: userID,
            name: name,
            type: type,
            subtype: subtype,
            currency: currency,
            createdAt: t0,
            updatedAt: t0
        )
    }

    func testTransferBCAToGoPayWithAdminFeeOnlyHitsFeeExpenseAndNetWorth() async throws {
        let engine = LedgerEngine()
        let bca = makeAccount(name: "BCA", type: .asset, subtype: .bank)
        let gopay = makeAccount(name: "GoPay", type: .asset, subtype: .ewallet)
        let salary = makeAccount(name: "Salary", type: .income, subtype: .salary)
        let transferFee = makeAccount(name: "Transfer Fee", type: .expense, subtype: .transferFee)

        let accounts = [bca, gopay, salary, transferFee]
        for account in accounts {
            try await engine.registerAccount(account)
        }

        // Opening salary deposit of Rp 1.000.000 into BCA
        let opening = try JournalBuilders.income(
            userID: userID,
            occurredAt: t0,
            memo: "Opening balance",
            incomeAccountID: salary.id,
            destinationAccountID: bca.id,
            amount: Money(amountMinor: 1_000_000, currency: .idr)
        )
        _ = try await engine.post(opening)

        // Transfer Rp 500.000 BCA -> GoPay with Rp 1.000 admin fee
        let transferDraft = try JournalBuilders.transfer(
            userID: userID,
            occurredAt: t0.addingTimeInterval(60),
            memo: "Top-up GoPay",
            fromAccountID: bca.id,
            toAccountID: gopay.id,
            amount: Money(amountMinor: 500_000, currency: .idr),
            adminFee: Money(amountMinor: 1_000, currency: .idr),
            feeExpenseAccountID: transferFee.id
        )
        _ = try await engine.post(transferDraft)

        let entries = await engine.allEntries()
        try AccountBalanceCalculator.verifyZeroSumTrialBalance(entries: entries)

        XCTAssertEqual(try AccountBalanceCalculator.balance(for: bca, entries: entries).amountMinor, 499_000)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: gopay, entries: entries).amountMinor, 500_000)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: transferFee, entries: entries).amountMinor, 1_000)

        let nw = try AccountBalanceCalculator.netWorth(accounts: accounts, entries: entries, baseCurrency: .idr)
        XCTAssertEqual(nw.amountMinor, 999_000)

        let summary = try AccountBalanceCalculator.cashflowSummary(
            accounts: accounts,
            entries: entries,
            from: t0,
            to: t0.addingTimeInterval(3_600),
            baseCurrency: .idr
        )
        XCTAssertEqual(summary.totalIncomeMinor, 1_000_000)
        XCTAssertEqual(summary.totalExpenseMinor, 1_000)
        XCTAssertEqual(try summary.checkedNetCashflowMinor(), 999_000)
    }

    func testSameAccountTransferRejected() {
        let bcaID = UUIDv7.generate()
        XCTAssertThrowsError(
            try JournalBuilders.transfer(
                userID: userID,
                fromAccountID: bcaID,
                toAccountID: bcaID,
                amount: Money(amountMinor: 100_000, currency: .idr)
            )
        ) { error in
            XCTAssertEqual(error as? LedgerError, .sameAccountTransfer(bcaID))
        }
    }

    func testTransferWithPositiveFeeRequiresFeeExpenseAccount() {
        let bcaID = UUIDv7.generate()
        let gopayID = UUIDv7.generate()
        XCTAssertThrowsError(
            try JournalBuilders.transfer(
                userID: userID,
                fromAccountID: bcaID,
                toAccountID: gopayID,
                amount: Money(amountMinor: 100_000, currency: .idr),
                adminFee: Money(amountMinor: 1_000, currency: .idr),
                feeExpenseAccountID: nil
            )
        ) { error in
            guard case LedgerError.invalidSplitSpecification = error else {
                return XCTFail("Expected invalidSplitSpecification, got \(error)")
            }
        }
    }

    func testMultiCurrencyExpensePreservesImmutableFXSnapshot() async throws {
        let engine = LedgerEngine()
        let visaUSD = makeAccount(name: "Visa USD", type: .liability, subtype: .creditCard, currency: .usd)
        let foodUSD = makeAccount(name: "Food USD", type: .expense, subtype: .food, currency: .usd)

        try await engine.registerAccount(visaUSD)
        try await engine.registerAccount(foodUSD)

        // $10.00 USD coffee at 16,000 IDR/USD -> 160,000 IDR immutable snapshot
        let coffeeDraft = try JournalBuilders.multiCurrencyExpense(
            userID: userID,
            occurredAt: t0,
            memo: "Seattle Coffee",
            expenseAccountID: foodUSD.id,
            paymentAccountID: visaUSD.id,
            amount: Money(amountMinor: 1_000, currency: .usd),
            baseCurrency: .idr,
            fxRate: Decimal(16_000)
        )
        let posted = try await engine.post(coffeeDraft)
        let entries = await engine.allEntries()

        try AccountBalanceCalculator.verifyZeroSumTrialBalance(entries: entries)
        XCTAssertEqual(posted.lines.count, 2)
        XCTAssertEqual(posted.lines[0].fxSnapshot.baseCurrency, .idr)
        XCTAssertEqual(posted.lines[0].fxSnapshot.baseAmountMinor, 160_000)
        XCTAssertEqual(posted.lines[0].fxSnapshot.fxRate, Decimal(16_000))

        // Account balances stay in USD cents
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: visaUSD, entries: entries).amountMinor, 1_000)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: foodUSD, entries: entries).amountMinor, 1_000)

        // Net worth & cashflow in base currency (IDR) reflect the immutable 160,000 IDR snapshot
        let nw = try AccountBalanceCalculator.netWorth(
            accounts: [visaUSD, foodUSD],
            entries: entries,
            baseCurrency: .idr
        )
        XCTAssertEqual(nw.amountMinor, -160_000)

        let cashflow = try AccountBalanceCalculator.cashflowSummary(
            accounts: [visaUSD, foodUSD],
            entries: entries,
            from: t0,
            to: t0.addingTimeInterval(60),
            baseCurrency: .idr
        )
        XCTAssertEqual(cashflow.totalIncomeMinor, 0)
        XCTAssertEqual(cashflow.totalExpenseMinor, 160_000)
    }

    func testFXIdentityMismatchAndBaseCurrencyImbalanceRejected() async throws {
        let engine = LedgerEngine()
        let visaUSD = makeAccount(name: "Visa USD", type: .liability, subtype: .creditCard, currency: .usd)
        let foodUSD = makeAccount(name: "Food USD", type: .expense, subtype: .food, currency: .usd)
        try await engine.registerAccount(visaUSD)
        try await engine.registerAccount(foodUSD)

        // Same currency (USD == USD) but fxRate != 1
        let badRate = FXSnapshot(baseCurrency: .usd, baseAmountMinor: 1_000, fxRate: Decimal(2))
        let badRateDraft = JournalDraft(
            userID: userID,
            lines: [
                JournalLineDraft(accountID: foodUSD.id, side: .debit, amount: Money(amountMinor: 1_000, currency: .usd), fxSnapshot: badRate),
                JournalLineDraft(accountID: visaUSD.id, side: .credit, amount: Money(amountMinor: 1_000, currency: .usd), fxSnapshot: badRate),
            ]
        )
        do {
            _ = try await engine.post(badRateDraft)
            XCTFail("Expected invalidFXSnapshot for non-identity rate on matching baseCurrency")
        } catch let error as LedgerError {
            XCTAssertEqual(error, .invalidFXSnapshot)
        }

        // Same currency (USD == USD) but baseAmountMinor != amountMinor
        let badBaseMinor = FXSnapshot(baseCurrency: .usd, baseAmountMinor: 999, fxRate: Decimal(1))
        let badBaseMinorDraft = JournalDraft(
            userID: userID,
            lines: [
                JournalLineDraft(accountID: foodUSD.id, side: .debit, amount: Money(amountMinor: 1_000, currency: .usd), fxSnapshot: badBaseMinor),
                JournalLineDraft(accountID: visaUSD.id, side: .credit, amount: Money(amountMinor: 1_000, currency: .usd), fxSnapshot: badBaseMinor),
            ]
        )
        do {
            _ = try await engine.post(badBaseMinorDraft)
            XCTFail("Expected invalidFXSnapshot for mismatched baseAmountMinor on matching baseCurrency")
        } catch let error as LedgerError {
            XCTAssertEqual(error, .invalidFXSnapshot)
        }

        // Foreign currency legs match in USD, but disagree in IDR baseAmountMinor
        let snapA = FXSnapshot(baseCurrency: .idr, baseAmountMinor: 160_000, fxRate: Decimal(16_000))
        let snapB = FXSnapshot(baseCurrency: .idr, baseAmountMinor: 159_500, fxRate: Decimal(15_950))
        let unbalancedBase = JournalDraft(
            userID: userID,
            lines: [
                JournalLineDraft(accountID: foodUSD.id, side: .debit, amount: Money(amountMinor: 1_000, currency: .usd), fxSnapshot: snapA),
                JournalLineDraft(accountID: visaUSD.id, side: .credit, amount: Money(amountMinor: 1_000, currency: .usd), fxSnapshot: snapB),
            ]
        )
        do {
            _ = try await engine.post(unbalancedBase)
            XCTFail("Expected unbalancedEntry in baseCurrency IDR")
        } catch let error as LedgerError {
            XCTAssertEqual(error, .unbalancedEntry(currencyCode: "IDR", debitMinor: 160_000, creditMinor: 159_500))
        }

        // Also confirm AccountBalanceCalculator.verifyZeroSumTrialBalance catches corrupted base totals
        let entryID = UUIDv7.generate()
        let corruptedEntry = PostedJournalEntry(
            id: entryID,
            userID: userID,
            idempotencyKey: UUIDv7.generate(),
            occurredAt: t0,
            postedAt: t0,
            memo: "Corrupted FX",
            source: .manual,
            status: .posted,
            lines: [
                PostedJournalLine(id: UUIDv7.generate(), entryID: entryID, accountID: foodUSD.id, side: .debit, amount: Money(amountMinor: 1_000, currency: .usd), fxSnapshot: snapA),
                PostedJournalLine(id: UUIDv7.generate(), entryID: entryID, accountID: visaUSD.id, side: .credit, amount: Money(amountMinor: 1_000, currency: .usd), fxSnapshot: snapB),
            ]
        )
        XCTAssertThrowsError(try AccountBalanceCalculator.verifyZeroSumTrialBalance(entries: [corruptedEntry])) { error in
            XCTAssertEqual(error as? LedgerError, .unbalancedEntry(currencyCode: "IDR", debitMinor: 160_000, creditMinor: 159_500))
        }
    }

    func testValidatedTransferAccountDTOOverloadAndCalculatorStrictChecks() async throws {
        let engine = LedgerEngine()
        let bca = makeAccount(name: "BCA", type: .asset, subtype: .bank)
        let gopay = makeAccount(name: "GoPay", type: .asset, subtype: .ewallet)
        let food = makeAccount(name: "Food", type: .expense, subtype: .food)
        let fee = makeAccount(name: "Transfer Fee", type: .expense, subtype: .transferFee)

        // Misusing expense account as transfer destination fails
        XCTAssertThrowsError(
            try JournalBuilders.transfer(
                userID: userID,
                fromAccount: bca,
                toAccount: food,
                amount: Money(amountMinor: 50_000, currency: .idr)
            )
        ) { error in
            XCTAssertEqual(error as? LedgerError, .invalidAccountType(expected: .asset, actual: .expense))
        }

        // Valid DTO transfer succeeds
        try await engine.registerAccount(bca)
        try await engine.registerAccount(gopay)
        try await engine.registerAccount(fee)
        _ = try await engine.post(JournalBuilders.transfer(
            userID: userID,
            occurredAt: t0,
            fromAccount: bca,
            toAccount: gopay,
            amount: Money(amountMinor: 200_000, currency: .idr),
            adminFee: Money(amountMinor: 1_000, currency: .idr),
            feeExpenseAccount: fee
        ))
        let entries = await engine.allEntries()

        // Inverted date range throws invalidDateRange
        XCTAssertThrowsError(
            try AccountBalanceCalculator.cashflowSummary(
                accounts: [bca, gopay, fee],
                entries: entries,
                from: t0.addingTimeInterval(100),
                to: t0,
                baseCurrency: .idr
            )
        ) { error in
            XCTAssertEqual(error as? LedgerError, .invalidDateRange(from: t0.addingTimeInterval(100), to: t0))
        }

        // requireAllAccounts: true catches missing account in slice
        XCTAssertThrowsError(
            try AccountBalanceCalculator.cashflowSummary(
                accounts: [bca, gopay],
                entries: entries,
                from: t0,
                to: t0.addingTimeInterval(100),
                baseCurrency: .idr,
                requireAllAccounts: true
            )
        ) { error in
            XCTAssertEqual(error as? LedgerError, .unknownAccount(fee.id))
        }

        XCTAssertThrowsError(
            try AccountBalanceCalculator.netWorth(
                accounts: [bca, gopay],
                entries: entries,
                baseCurrency: .idr,
                requireAllAccounts: true
            )
        ) { error in
            XCTAssertEqual(error as? LedgerError, .unknownAccount(fee.id))
        }
    }
}
