import XCTest
import Foundation
import CoreContracts
import BudgelyLedger

final class SplitBillAndDebtTests: XCTestCase {
    private let userID = UUIDv7.generate()
    private let t0 = Date(timeIntervalSince1970: 1_735_200_000)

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

    func testSplitBillEqualConservesRp100kAcrossThreePeople() async throws {
        let engine = LedgerEngine()
        let bca = makeAccount(name: "BCA", type: .asset, subtype: .bank)
        let food = makeAccount(name: "Food", type: .expense, subtype: .food)
        let andi = makeAccount(name: "Piutang Andi", type: .asset, subtype: .receivable)
        let budi = makeAccount(name: "Piutang Budi", type: .asset, subtype: .receivable)

        for account in [bca, food, andi, budi] {
            try await engine.registerAccount(account)
        }

        let draft = try JournalBuilders.splitBillEqual(
            userID: userID,
            occurredAt: t0,
            memo: "Makan bertiga",
            paymentAccountID: bca.id,
            expenseAccountID: food.id,
            receivableAccountIDs: [andi.id, budi.id],
            total: Money(amountMinor: 100_000, currency: .idr)
        )
        let posted = try await engine.post(draft)
        let entries = await engine.allEntries()

        try AccountBalanceCalculator.verifyZeroSumTrialBalance(entries: entries)
        XCTAssertEqual(posted.source, .split)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: food, entries: entries).amountMinor, 33_334)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: andi, entries: entries).amountMinor, 33_333)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: budi, entries: entries).amountMinor, 33_333)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: bca, entries: entries).amountMinor, -100_000)

        let totalDebits = posted.lines.filter { $0.side == .debit }.reduce(Int64(0)) { $0 + $1.amount.amountMinor }
        XCTAssertEqual(totalDebits, 100_000)
    }

    func testSplitBillExactValidatesSum() async throws {
        let engine = LedgerEngine()
        let bca = makeAccount(name: "BCA", type: .asset, subtype: .bank)
        let food = makeAccount(name: "Food", type: .expense, subtype: .food)
        let andi = makeAccount(name: "Piutang Andi", type: .asset, subtype: .receivable)
        let budi = makeAccount(name: "Piutang Budi", type: .asset, subtype: .receivable)
        for account in [bca, food, andi, budi] {
            try await engine.registerAccount(account)
        }

        let valid = try JournalBuilders.splitBillExact(
            userID: userID,
            occurredAt: t0,
            memo: "Exact split",
            paymentAccountID: bca.id,
            myExpenseAccountID: food.id,
            myShare: Money(amountMinor: 50_000, currency: .idr),
            participantShares: [
                SplitAmountShare(receivableAccountID: andi.id, amount: Money(amountMinor: 30_000, currency: .idr)),
                SplitAmountShare(receivableAccountID: budi.id, amount: Money(amountMinor: 20_000, currency: .idr)),
            ],
            total: Money(amountMinor: 100_000, currency: .idr)
        )
        _ = try await engine.post(valid)
        try AccountBalanceCalculator.verifyZeroSumTrialBalance(entries: await engine.allEntries())

        XCTAssertThrowsError(
            try JournalBuilders.splitBillExact(
                userID: userID,
                paymentAccountID: bca.id,
                myExpenseAccountID: food.id,
                myShare: Money(amountMinor: 50_000, currency: .idr),
                participantShares: [
                    SplitAmountShare(receivableAccountID: andi.id, amount: Money(amountMinor: 30_000, currency: .idr)),
                ],
                total: Money(amountMinor: 100_000, currency: .idr)
            )
        ) { error in
            guard case LedgerError.invalidSplitSpecification = error else {
                return XCTFail("Expected invalidSplitSpecification, got \(error)")
            }
        }
    }

    func testSplitBillPercentLargestRemainderConservesTotal() async throws {
        let engine = LedgerEngine()
        let bca = makeAccount(name: "BCA", type: .asset, subtype: .bank)
        let food = makeAccount(name: "Food", type: .expense, subtype: .food)
        let p1 = makeAccount(name: "P1", type: .asset, subtype: .receivable)
        let p2 = makeAccount(name: "P2", type: .asset, subtype: .receivable)
        for account in [bca, food, p1, p2] {
            try await engine.registerAccount(account)
        }

        // 33% + 33% + 34% = 100% of Rp 101 -> exact: 33.33, 33.33, 34.34 -> floors: 33, 33, 34 (sum 100, leftover 1)
        // Highest fractional remainder is 0.34 -> p2 gets +1 -> [33, 33, 35] = 101!
        let draft = try JournalBuilders.splitBillPercent(
            userID: userID,
            occurredAt: t0,
            memo: "Percent split",
            paymentAccountID: bca.id,
            myExpenseAccountID: food.id,
            myPercent: Decimal(33),
            participantShares: [
                SplitPercentShare(receivableAccountID: p1.id, percent: Decimal(33)),
                SplitPercentShare(receivableAccountID: p2.id, percent: Decimal(34)),
            ],
            total: Money(amountMinor: 101, currency: .idr)
        )
        _ = try await engine.post(draft)
        let entries = await engine.allEntries()
        try AccountBalanceCalculator.verifyZeroSumTrialBalance(entries: entries)

        XCTAssertEqual(try AccountBalanceCalculator.balance(for: food, entries: entries).amountMinor, 33)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: p1, entries: entries).amountMinor, 33)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: p2, entries: entries).amountMinor, 35)

        XCTAssertThrowsError(
            try JournalBuilders.splitBillPercent(
                userID: userID,
                paymentAccountID: bca.id,
                myExpenseAccountID: food.id,
                myPercent: Decimal(50),
                participantShares: [
                    SplitPercentShare(receivableAccountID: p1.id, percent: Decimal(49)),
                ],
                total: Money(amountMinor: 100_000, currency: .idr)
            )
        )
    }

    func testSplitBillItemizedProratesTaxServiceAndDiscountExactly() async throws {
        let engine = LedgerEngine()
        let bca = makeAccount(name: "BCA", type: .asset, subtype: .bank)
        let food = makeAccount(name: "Food", type: .expense, subtype: .food)
        let andi = makeAccount(name: "Andi", type: .asset, subtype: .receivable)
        let budi = makeAccount(name: "Budi", type: .asset, subtype: .receivable)
        for account in [bca, food, andi, budi] {
            try await engine.registerAccount(account)
        }

        // Subtotals: 100k + 100k + 100k = 300k
        // Tax: 33k, Service: 17k, Discount: 20k -> Grand total = 330k
        let draft = try JournalBuilders.splitBillItemized(
            userID: userID,
            occurredAt: t0,
            memo: "Dinner with tax/service/discount",
            paymentAccountID: bca.id,
            myExpenseAccountID: food.id,
            mySubtotal: Money(amountMinor: 100_000, currency: .idr),
            participantShares: [
                SplitItemizedShare(receivableAccountID: andi.id, subtotal: Money(amountMinor: 100_000, currency: .idr)),
                SplitItemizedShare(receivableAccountID: budi.id, subtotal: Money(amountMinor: 100_000, currency: .idr)),
            ],
            tax: Money(amountMinor: 33_000, currency: .idr),
            serviceCharge: Money(amountMinor: 17_000, currency: .idr),
            discount: Money(amountMinor: 20_000, currency: .idr)
        )
        let posted = try await engine.post(draft)
        let entries = await engine.allEntries()
        try AccountBalanceCalculator.verifyZeroSumTrialBalance(entries: entries)

        let totalCredit = posted.lines.filter { $0.side == .credit }.reduce(Int64(0)) { $0 + $1.amount.amountMinor }
        let totalDebit = posted.lines.filter { $0.side == .debit }.reduce(Int64(0)) { $0 + $1.amount.amountMinor }
        XCTAssertEqual(totalCredit, 330_000)
        XCTAssertEqual(totalDebit, 330_000)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: food, entries: entries).amountMinor, 110_000)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: andi, entries: entries).amountMinor, 110_000)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: budi, entries: entries).amountMinor, 110_000)
    }

    func testUtangAndPiutangSettlementNeverDoubleCountExpenses() async throws {
        let engine = LedgerEngine()
        let cash = makeAccount(name: "Cash", type: .asset, subtype: .cash)
        let gopay = makeAccount(name: "GoPay", type: .asset, subtype: .ewallet)
        let food = makeAccount(name: "Food", type: .expense, subtype: .food)
        let receivableAndi = makeAccount(name: "Piutang Andi", type: .asset, subtype: .receivable)
        let payableDina = makeAccount(name: "Utang Dina", type: .liability, subtype: .payable)

        let accounts = [cash, gopay, food, receivableAndi, payableDina]
        for account in accounts {
            try await engine.registerAccount(account)
        }

        // 1. Borrow Rp 1.000.000 from Dina into Cash (net worth effect = 0, expense = 0)
        let borrow = try JournalBuilders.borrowMoney(
            userID: userID,
            occurredAt: t0,
            memo: "Pinjam dari Dina",
            destinationAssetAccountID: cash.id,
            payableAccountID: payableDina.id,
            amount: Money(amountMinor: 1_000_000, currency: .idr)
        )
        _ = try await engine.post(borrow)

        // 2. Pay dinner Rp 200.000 split equally with Andi (my expense = 100k, Andi owes 100k)
        let split = try JournalBuilders.splitBillEqual(
            userID: userID,
            occurredAt: t0.addingTimeInterval(60),
            memo: "Makan bareng Andi",
            paymentAccountID: cash.id,
            expenseAccountID: food.id,
            receivableAccountIDs: [receivableAndi.id],
            total: Money(amountMinor: 200_000, currency: .idr)
        )
        _ = try await engine.post(split)

        // 3. Andi repays Rp 100.000 into GoPay (zero income/expense)
        let settlePiutang = try JournalBuilders.settleReceivable(
            userID: userID,
            occurredAt: t0.addingTimeInterval(120),
            memo: "Andi bayar piutang",
            destinationAssetAccountID: gopay.id,
            receivableAccountID: receivableAndi.id,
            amount: Money(amountMinor: 100_000, currency: .idr)
        )
        _ = try await engine.post(settlePiutang)

        // 4. Repay Dina Rp 500.000 from Cash (zero expense)
        let settleUtang = try JournalBuilders.settlePayable(
            userID: userID,
            occurredAt: t0.addingTimeInterval(180),
            memo: "Cicil utang Dina",
            payableAccountID: payableDina.id,
            sourceAssetAccountID: cash.id,
            amount: Money(amountMinor: 500_000, currency: .idr)
        )
        _ = try await engine.post(settleUtang)

        let entries = await engine.allEntries()
        try AccountBalanceCalculator.verifyZeroSumTrialBalance(entries: entries)

        XCTAssertEqual(try AccountBalanceCalculator.balance(for: cash, entries: entries).amountMinor, 300_000)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: gopay, entries: entries).amountMinor, 100_000)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: receivableAndi, entries: entries).amountMinor, 0)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: payableDina, entries: entries).amountMinor, 500_000)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: food, entries: entries).amountMinor, 100_000)

        // Net worth = Assets (300k + 100k + 0) - Liabilities (500k) = -100k (only my dinner share!)
        let nw = try AccountBalanceCalculator.netWorth(accounts: accounts, entries: entries, baseCurrency: .idr)
        XCTAssertEqual(nw.amountMinor, -100_000)

        let cashflow = try AccountBalanceCalculator.cashflowSummary(
            accounts: accounts,
            entries: entries,
            from: t0,
            to: t0.addingTimeInterval(3_600),
            baseCurrency: .idr
        )
        XCTAssertEqual(cashflow.totalIncomeMinor, 0)
        XCTAssertEqual(cashflow.totalExpenseMinor, 100_000)
    }

    func testSplitBillItemizedUnevenRemainderConservesGrandTotal() async throws {
        let engine = LedgerEngine()
        let bca = makeAccount(name: "BCA", type: .asset, subtype: .bank)
        let food = makeAccount(name: "Food", type: .expense, subtype: .food)
        let andi = makeAccount(name: "Andi", type: .asset, subtype: .receivable)
        let budi = makeAccount(name: "Budi", type: .asset, subtype: .receivable)
        for account in [bca, food, andi, budi] {
            try await engine.registerAccount(account)
        }

        // Subtotals: 100k + 100k + 100k = 300k
        // Tax: 10k, Service: 0, Discount: 0 -> Grand total = 310,000 (not divisible by 3: 103,333.33...)
        // Deterministic tie-breaking gives +1 to the first share -> [103334, 103333, 103333] = 310,000!
        let draft = try JournalBuilders.splitBillItemized(
            userID: userID,
            occurredAt: t0,
            memo: "Uneven itemized split",
            paymentAccountID: bca.id,
            myExpenseAccountID: food.id,
            mySubtotal: Money(amountMinor: 100_000, currency: .idr),
            participantShares: [
                SplitItemizedShare(receivableAccountID: andi.id, subtotal: Money(amountMinor: 100_000, currency: .idr)),
                SplitItemizedShare(receivableAccountID: budi.id, subtotal: Money(amountMinor: 100_000, currency: .idr)),
            ],
            tax: Money(amountMinor: 10_000, currency: .idr)
        )
        let posted = try await engine.post(draft)
        let entries = await engine.allEntries()
        try AccountBalanceCalculator.verifyZeroSumTrialBalance(entries: entries)

        XCTAssertEqual(try AccountBalanceCalculator.balance(for: food, entries: entries).amountMinor, 103_334)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: andi, entries: entries).amountMinor, 103_333)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: budi, entries: entries).amountMinor, 103_333)
        let sumDebit = posted.lines.filter { $0.side == .debit }.reduce(Int64(0)) { $0 + $1.amount.amountMinor }
        let sumCredit = posted.lines.filter { $0.side == .credit }.reduce(Int64(0)) { $0 + $1.amount.amountMinor }
        XCTAssertEqual(sumDebit, 310_000)
        XCTAssertEqual(sumCredit, 310_000)
    }

    func testValidatedAccountDTODebtBuildersRejectWrongTypes() throws {
        let cash = makeAccount(name: "Cash", type: .asset, subtype: .cash)
        let food = makeAccount(name: "Food", type: .expense, subtype: .food)
        let receivable = makeAccount(name: "Piutang", type: .asset, subtype: .receivable)
        let payable = makeAccount(name: "Utang", type: .liability, subtype: .payable)

        // Valid happy paths compile and produce drafts
        _ = try JournalBuilders.borrowMoney(
            userID: userID,
            intoAccount: cash,
            payableAccount: payable,
            amount: Money(amountMinor: 50_000, currency: .idr)
        )
        _ = try JournalBuilders.settleReceivable(
            userID: userID,
            intoAccount: cash,
            receivableAccount: receivable,
            amount: Money(amountMinor: 50_000, currency: .idr)
        )
        _ = try JournalBuilders.settlePayable(
            userID: userID,
            payableAccount: payable,
            fromAccount: cash,
            amount: Money(amountMinor: 50_000, currency: .idr)
        )

        // Wrong types rejected with invalidAccountType
        XCTAssertThrowsError(
            try JournalBuilders.borrowMoney(
                userID: userID,
                intoAccount: cash,
                payableAccount: food,
                amount: Money(amountMinor: 50_000, currency: .idr)
            )
        ) { error in
            XCTAssertEqual(error as? LedgerError, .invalidAccountType(expected: .liability, actual: .expense))
        }

        XCTAssertThrowsError(
            try JournalBuilders.settleReceivable(
                userID: userID,
                intoAccount: cash,
                receivableAccount: food,
                amount: Money(amountMinor: 50_000, currency: .idr)
            )
        ) { error in
            XCTAssertEqual(error as? LedgerError, .invalidAccountType(expected: .asset, actual: .expense))
        }

        XCTAssertThrowsError(
            try JournalBuilders.settlePayable(
                userID: userID,
                payableAccount: cash,
                fromAccount: cash,
                amount: Money(amountMinor: 50_000, currency: .idr)
            )
        ) { error in
            XCTAssertEqual(error as? LedgerError, .invalidAccountType(expected: .liability, actual: .asset))
        }
    }
}
