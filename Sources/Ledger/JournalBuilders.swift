import Foundation
import CoreContracts

/// Exact participant share for an explicit (`exact`) split-bill journal.
public struct SplitAmountShare: Sendable, Equatable, Hashable, Codable {
    public let receivableAccountID: UUID
    public let amount: Money

    public init(receivableAccountID: UUID, amount: Money) {
        self.receivableAccountID = receivableAccountID
        self.amount = amount
    }
}

/// Percentage allocation for a percentage-based (`percent`) split-bill journal.
public struct SplitPercentShare: Sendable, Equatable, Hashable, Codable {
    public let receivableAccountID: UUID
    public let percent: Decimal

    public init(receivableAccountID: UUID, percent: Decimal) {
        self.receivableAccountID = receivableAccountID
        self.percent = percent
    }
}

/// Pre-tax/service/discount item subtotal for an itemized (`itemized`) split-bill journal.
public struct SplitItemizedShare: Sendable, Equatable, Hashable, Codable {
    public let receivableAccountID: UUID
    public let subtotal: Money

    public init(receivableAccountID: UUID, subtotal: Money) {
        self.receivableAccountID = receivableAccountID
        self.subtotal = subtotal
    }
}

/// Invariant-safe factory methods constructing `JournalDraft` instances using exclusively
/// `Int64` minor units and exact `Decimal` math.
public enum JournalBuilders: Sendable {
    // MARK: - Core Cashflow

    /// Builds an expense draft: DEBIT expense account, CREDIT source asset/liability account.
    public static func expense(
        id: UUID = UUIDv7.generate(),
        userID: UUID,
        idempotencyKey: UUID = UUIDv7.generate(),
        occurredAt: Date = Date(),
        memo: String = "",
        source: EntrySource = .manual,
        externalFingerprint: String? = nil,
        expenseAccountID: UUID,
        paymentAccountID: UUID,
        amount: Money
    ) throws -> JournalDraft {
        guard amount.amountMinor > 0 else {
            throw LedgerError.nonPositiveAmount
        }

        let lines = [
            JournalLineDraft(accountID: expenseAccountID, side: .debit, amount: amount),
            JournalLineDraft(accountID: paymentAccountID, side: .credit, amount: amount),
        ]

        return JournalDraft(
            id: id,
            userID: userID,
            idempotencyKey: idempotencyKey,
            occurredAt: occurredAt,
            memo: memo,
            source: source,
            externalFingerprint: externalFingerprint,
            lines: lines
        )
    }

    /// Builds an income draft: DEBIT destination asset account, CREDIT income account.
    public static func income(
        id: UUID = UUIDv7.generate(),
        userID: UUID,
        idempotencyKey: UUID = UUIDv7.generate(),
        occurredAt: Date = Date(),
        memo: String = "",
        source: EntrySource = .manual,
        externalFingerprint: String? = nil,
        incomeAccountID: UUID,
        destinationAccountID: UUID,
        amount: Money
    ) throws -> JournalDraft {
        guard amount.amountMinor > 0 else {
            throw LedgerError.nonPositiveAmount
        }

        let lines = [
            JournalLineDraft(accountID: destinationAccountID, side: .debit, amount: amount),
            JournalLineDraft(accountID: incomeAccountID, side: .credit, amount: amount),
        ]

        return JournalDraft(
            id: id,
            userID: userID,
            idempotencyKey: idempotencyKey,
            occurredAt: occurredAt,
            memo: memo,
            source: source,
            externalFingerprint: externalFingerprint,
            lines: lines
        )
    }

    // MARK: - Asset Transfers

    /// Builds an asset-to-asset transfer draft from raw account IDs.
    /// Principal moves strictly between `fromAccountID` and `toAccountID` (never an expense).
    /// Only a strictly positive `adminFee` hits `feeExpenseAccountID`.
    /// Callers must verify account types/ownership or prefer the `AccountDTO` overload.
    public static func transfer(
        id: UUID = UUIDv7.generate(),
        userID: UUID,
        idempotencyKey: UUID = UUIDv7.generate(),
        occurredAt: Date = Date(),
        memo: String = "",
        source: EntrySource = .manual,
        externalFingerprint: String? = nil,
        fromAccountID: UUID,
        toAccountID: UUID,
        amount: Money,
        adminFee: Money? = nil,
        feeExpenseAccountID: UUID? = nil
    ) throws -> JournalDraft {
        guard fromAccountID != toAccountID else {
            throw LedgerError.sameAccountTransfer(fromAccountID)
        }
        guard amount.amountMinor > 0 else {
            throw LedgerError.nonPositiveAmount
        }

        var lines: [JournalLineDraft] = [
            JournalLineDraft(accountID: toAccountID, side: .debit, amount: amount),
        ]

        if let fee = adminFee {
            guard fee.currency == amount.currency else {
                throw LedgerError.currencyMismatch(
                    expected: amount.currency.code,
                    actual: fee.currency.code
                )
            }
            guard fee.amountMinor >= 0 else {
                throw LedgerError.nonPositiveAmount
            }

            if fee.amountMinor > 0 {
                guard let feeAccountID = feeExpenseAccountID else {
                    throw LedgerError.invalidSplitSpecification(
                        "feeExpenseAccountID is required when adminFee is positive."
                    )
                }
                let totalCredit = try amount.adding(fee)
                lines.append(JournalLineDraft(accountID: feeAccountID, side: .debit, amount: fee))
                lines.append(JournalLineDraft(accountID: fromAccountID, side: .credit, amount: totalCredit))
            } else {
                lines.append(JournalLineDraft(accountID: fromAccountID, side: .credit, amount: amount))
            }
        } else {
            lines.append(JournalLineDraft(accountID: fromAccountID, side: .credit, amount: amount))
        }

        return JournalDraft(
            id: id,
            userID: userID,
            idempotencyKey: idempotencyKey,
            occurredAt: occurredAt,
            memo: memo,
            source: source,
            externalFingerprint: externalFingerprint,
            lines: lines
        )
    }

    /// Validated `AccountDTO` overload ensuring asset-to-asset principal movement,
    /// `expense` classification for positive admin fees, and consistent `userID` ownership.
    public static func transfer(
        id: UUID = UUIDv7.generate(),
        userID: UUID,
        idempotencyKey: UUID = UUIDv7.generate(),
        occurredAt: Date = Date(),
        memo: String = "",
        source: EntrySource = .manual,
        externalFingerprint: String? = nil,
        fromAccount: AccountDTO,
        toAccount: AccountDTO,
        amount: Money,
        adminFee: Money? = nil,
        feeExpenseAccount: AccountDTO? = nil
    ) throws -> JournalDraft {
        guard fromAccount.userID == userID else {
            throw LedgerError.ownershipMismatch(expectedUserID: userID, actualUserID: fromAccount.userID)
        }
        guard toAccount.userID == userID else {
            throw LedgerError.ownershipMismatch(expectedUserID: userID, actualUserID: toAccount.userID)
        }
        guard fromAccount.type == .asset else {
            throw LedgerError.invalidAccountType(expected: .asset, actual: fromAccount.type)
        }
        guard toAccount.type == .asset else {
            throw LedgerError.invalidAccountType(expected: .asset, actual: toAccount.type)
        }

        if let fee = adminFee, fee.amountMinor > 0 {
            guard let feeAccount = feeExpenseAccount else {
                throw LedgerError.invalidSplitSpecification(
                    "feeExpenseAccount is required when adminFee is positive."
                )
            }
            guard feeAccount.userID == userID else {
                throw LedgerError.ownershipMismatch(expectedUserID: userID, actualUserID: feeAccount.userID)
            }
            guard feeAccount.type == .expense else {
                throw LedgerError.invalidAccountType(expected: .expense, actual: feeAccount.type)
            }
        }

        return try transfer(
            id: id,
            userID: userID,
            idempotencyKey: idempotencyKey,
            occurredAt: occurredAt,
            memo: memo,
            source: source,
            externalFingerprint: externalFingerprint,
            fromAccountID: fromAccount.id,
            toAccountID: toAccount.id,
            amount: amount,
            adminFee: adminFee,
            feeExpenseAccountID: feeExpenseAccount?.id
        )
    }

    // MARK: - Multi-Currency FX

    /// Builds a foreign-currency expense draft computing `baseAmountMinor` from `fxRate` using exact `Decimal` math.
    public static func multiCurrencyExpense(
        id: UUID = UUIDv7.generate(),
        userID: UUID,
        idempotencyKey: UUID = UUIDv7.generate(),
        occurredAt: Date = Date(),
        memo: String = "",
        source: EntrySource = .manual,
        externalFingerprint: String? = nil,
        expenseAccountID: UUID,
        paymentAccountID: UUID,
        amount: Money,
        baseCurrency: Currency,
        fxRate: Decimal,
        roundingMode: NSDecimalNumber.RoundingMode = .plain
    ) throws -> JournalDraft {
        guard amount.amountMinor > 0 else {
            throw LedgerError.nonPositiveAmount
        }
        guard !fxRate.isNaN, fxRate > 0 else {
            throw LedgerError.invalidFXSnapshot
        }

        let baseMajor = amount.decimalValue * fxRate
        let baseMoney = try Money(decimal: baseMajor, currency: baseCurrency, roundingMode: roundingMode)
        guard baseMoney.amountMinor > 0 else {
            throw LedgerError.invalidFXSnapshot
        }

        let snapshot = FXSnapshot(
            baseCurrency: baseCurrency,
            baseAmountMinor: baseMoney.amountMinor,
            fxRate: fxRate
        )

        return try multiCurrencyExpense(
            id: id,
            userID: userID,
            idempotencyKey: idempotencyKey,
            occurredAt: occurredAt,
            memo: memo,
            source: source,
            externalFingerprint: externalFingerprint,
            expenseAccountID: expenseAccountID,
            paymentAccountID: paymentAccountID,
            amount: amount,
            fxSnapshot: snapshot
        )
    }

    /// Builds a foreign-currency expense draft using a caller-supplied immutable `FXSnapshot`.
    public static func multiCurrencyExpense(
        id: UUID = UUIDv7.generate(),
        userID: UUID,
        idempotencyKey: UUID = UUIDv7.generate(),
        occurredAt: Date = Date(),
        memo: String = "",
        source: EntrySource = .manual,
        externalFingerprint: String? = nil,
        expenseAccountID: UUID,
        paymentAccountID: UUID,
        amount: Money,
        fxSnapshot: FXSnapshot
    ) throws -> JournalDraft {
        guard amount.amountMinor > 0 else {
            throw LedgerError.nonPositiveAmount
        }
        guard fxSnapshot.baseAmountMinor > 0,
              !fxSnapshot.fxRate.isNaN,
              fxSnapshot.fxRate > 0 else {
            throw LedgerError.invalidFXSnapshot
        }

        let lines = [
            JournalLineDraft(accountID: expenseAccountID, side: .debit, amount: amount, fxSnapshot: fxSnapshot),
            JournalLineDraft(accountID: paymentAccountID, side: .credit, amount: amount, fxSnapshot: fxSnapshot),
        ]

        return JournalDraft(
            id: id,
            userID: userID,
            idempotencyKey: idempotencyKey,
            occurredAt: occurredAt,
            memo: memo,
            source: source,
            externalFingerprint: externalFingerprint,
            lines: lines
        )
    }

    // MARK: - Split Bills

    /// Builds an equal split-bill draft using `Money.splitEqually(into:)` for exact conservation.
    ///
    /// When `expenseAccountID` is provided, the payer absorbs the first share (including any leading
    /// remainder minor unit) and each friend's `receivableAccountID` receives one subsequent share.
    public static func splitBillEqual(
        id: UUID = UUIDv7.generate(),
        userID: UUID,
        idempotencyKey: UUID = UUIDv7.generate(),
        occurredAt: Date = Date(),
        memo: String = "",
        externalFingerprint: String? = nil,
        paymentAccountID: UUID,
        expenseAccountID: UUID? = nil,
        receivableAccountIDs: [UUID],
        total: Money
    ) throws -> JournalDraft {
        guard total.amountMinor > 0 else {
            throw LedgerError.nonPositiveAmount
        }
        guard !receivableAccountIDs.isEmpty else {
            throw LedgerError.invalidSplitSpecification(
                "At least one receivable account is required for a split bill."
            )
        }

        let participantCount = receivableAccountIDs.count + (expenseAccountID != nil ? 1 : 0)
        let shares = try total.splitEqually(into: participantCount)

        var debitTargets: [(accountID: UUID, amount: Money)] = []
        debitTargets.reserveCapacity(participantCount)

        var shareIndex = 0
        if let myExpenseID = expenseAccountID {
            debitTargets.append((accountID: myExpenseID, amount: shares[shareIndex]))
            shareIndex += 1
        }
        for receivableID in receivableAccountIDs {
            debitTargets.append((accountID: receivableID, amount: shares[shareIndex]))
            shareIndex += 1
        }

        return try buildSplitDraft(
            id: id,
            userID: userID,
            idempotencyKey: idempotencyKey,
            occurredAt: occurredAt,
            memo: memo,
            externalFingerprint: externalFingerprint,
            paymentAccountID: paymentAccountID,
            total: total,
            debitTargets: debitTargets
        )
    }

    /// Builds an exact-amount split-bill draft asserting `SUM(shares) == total`.
    public static func splitBillExact(
        id: UUID = UUIDv7.generate(),
        userID: UUID,
        idempotencyKey: UUID = UUIDv7.generate(),
        occurredAt: Date = Date(),
        memo: String = "",
        externalFingerprint: String? = nil,
        paymentAccountID: UUID,
        myExpenseAccountID: UUID? = nil,
        myShare: Money? = nil,
        participantShares: [SplitAmountShare],
        total: Money
    ) throws -> JournalDraft {
        guard total.amountMinor > 0 else {
            throw LedgerError.nonPositiveAmount
        }
        guard (myExpenseAccountID == nil) == (myShare == nil) else {
            throw LedgerError.invalidSplitSpecification(
                "myExpenseAccountID and myShare must both be provided or both be nil."
            )
        }
        guard !participantShares.isEmpty else {
            throw LedgerError.invalidSplitSpecification(
                "At least one participant share is required."
            )
        }

        var debitTargets: [(accountID: UUID, amount: Money)] = []
        var runningMinor: Int64 = 0

        if let myExpenseID = myExpenseAccountID, let share = myShare {
            guard share.currency == total.currency else {
                throw LedgerError.currencyMismatch(
                    expected: total.currency.code,
                    actual: share.currency.code
                )
            }
            guard share.amountMinor >= 0 else {
                throw LedgerError.nonPositiveAmount
            }
            let (sum, overflow) = runningMinor.addingReportingOverflow(share.amountMinor)
            guard !overflow else { throw LedgerError.arithmeticOverflow }
            runningMinor = sum
            debitTargets.append((accountID: myExpenseID, amount: share))
        }

        for share in participantShares {
            guard share.amount.currency == total.currency else {
                throw LedgerError.currencyMismatch(
                    expected: total.currency.code,
                    actual: share.amount.currency.code
                )
            }
            guard share.amount.amountMinor >= 0 else {
                throw LedgerError.nonPositiveAmount
            }
            let (sum, overflow) = runningMinor.addingReportingOverflow(share.amount.amountMinor)
            guard !overflow else { throw LedgerError.arithmeticOverflow }
            runningMinor = sum
            debitTargets.append((accountID: share.receivableAccountID, amount: share.amount))
        }

        guard runningMinor == total.amountMinor else {
            throw LedgerError.invalidSplitSpecification(
                "Split shares sum (\(runningMinor)) must equal total (\(total.amountMinor))."
            )
        }

        return try buildSplitDraft(
            id: id,
            userID: userID,
            idempotencyKey: idempotencyKey,
            occurredAt: occurredAt,
            memo: memo,
            externalFingerprint: externalFingerprint,
            paymentAccountID: paymentAccountID,
            total: total,
            debitTargets: debitTargets
        )
    }

    /// Builds a percentage split-bill draft using exact `Decimal` largest-remainder distribution.
    /// Percentages must strictly sum to `100`.
    public static func splitBillPercent(
        id: UUID = UUIDv7.generate(),
        userID: UUID,
        idempotencyKey: UUID = UUIDv7.generate(),
        occurredAt: Date = Date(),
        memo: String = "",
        externalFingerprint: String? = nil,
        paymentAccountID: UUID,
        myExpenseAccountID: UUID? = nil,
        myPercent: Decimal? = nil,
        participantShares: [SplitPercentShare],
        total: Money
    ) throws -> JournalDraft {
        guard total.amountMinor > 0 else {
            throw LedgerError.nonPositiveAmount
        }
        guard (myExpenseAccountID == nil) == (myPercent == nil) else {
            throw LedgerError.invalidSplitSpecification(
                "myExpenseAccountID and myPercent must both be provided or both be nil."
            )
        }
        guard !participantShares.isEmpty else {
            throw LedgerError.invalidSplitSpecification(
                "At least one participant share is required."
            )
        }

        var targetIDs: [UUID] = []
        var weights: [Decimal] = []
        var totalPercent = Decimal(0)

        if let myExpenseID = myExpenseAccountID, let percent = myPercent {
            guard !percent.isNaN, percent >= 0 else {
                throw LedgerError.invalidSplitSpecification("Percentages must be non-negative.")
            }
            targetIDs.append(myExpenseID)
            weights.append(percent)
            totalPercent += percent
        }

        for share in participantShares {
            guard !share.percent.isNaN, share.percent >= 0 else {
                throw LedgerError.invalidSplitSpecification("Percentages must be non-negative.")
            }
            targetIDs.append(share.receivableAccountID)
            weights.append(share.percent)
            totalPercent += share.percent
        }

        guard totalPercent == Decimal(100) else {
            throw LedgerError.invalidSplitSpecification(
                "Split percentages must sum strictly to 100."
            )
        }

        let allocatedMinor = try allocateLargestRemainder(
            totalMinor: total.amountMinor,
            weights: weights,
            weightSum: Decimal(100)
        )

        let debitTargets = zip(targetIDs, allocatedMinor).map { accountID, minor in
            (accountID: accountID, amount: Money(amountMinor: minor, currency: total.currency))
        }

        return try buildSplitDraft(
            id: id,
            userID: userID,
            idempotencyKey: idempotencyKey,
            occurredAt: occurredAt,
            memo: memo,
            externalFingerprint: externalFingerprint,
            paymentAccountID: paymentAccountID,
            total: total,
            debitTargets: debitTargets
        )
    }

    /// Builds an itemized split-bill draft prorating `tax`, `serviceCharge`, and `discount`
    /// proportionally across participant subtotals using exact `Decimal` largest-remainder rounding.
    public static func splitBillItemized(
        id: UUID = UUIDv7.generate(),
        userID: UUID,
        idempotencyKey: UUID = UUIDv7.generate(),
        occurredAt: Date = Date(),
        memo: String = "",
        externalFingerprint: String? = nil,
        paymentAccountID: UUID,
        myExpenseAccountID: UUID? = nil,
        mySubtotal: Money? = nil,
        participantShares: [SplitItemizedShare],
        tax: Money? = nil,
        serviceCharge: Money? = nil,
        discount: Money? = nil
    ) throws -> JournalDraft {
        guard (myExpenseAccountID == nil) == (mySubtotal == nil) else {
            throw LedgerError.invalidSplitSpecification(
                "myExpenseAccountID and mySubtotal must both be provided or both be nil."
            )
        }
        guard !participantShares.isEmpty else {
            throw LedgerError.invalidSplitSpecification(
                "At least one participant share is required."
            )
        }

        let currency = mySubtotal?.currency ?? participantShares[0].subtotal.currency
        var targetIDs: [UUID] = []
        var weights: [Decimal] = []
        var subtotalSumMinor: Int64 = 0

        if let myExpenseID = myExpenseAccountID, let sub = mySubtotal {
            guard sub.currency == currency else {
                throw LedgerError.currencyMismatch(expected: currency.code, actual: sub.currency.code)
            }
            guard sub.amountMinor >= 0 else {
                throw LedgerError.nonPositiveAmount
            }
            let (sum, overflow) = subtotalSumMinor.addingReportingOverflow(sub.amountMinor)
            guard !overflow else { throw LedgerError.arithmeticOverflow }
            subtotalSumMinor = sum
            targetIDs.append(myExpenseID)
            weights.append(Decimal(sub.amountMinor))
        }

        for share in participantShares {
            guard share.subtotal.currency == currency else {
                throw LedgerError.currencyMismatch(
                    expected: currency.code,
                    actual: share.subtotal.currency.code
                )
            }
            guard share.subtotal.amountMinor >= 0 else {
                throw LedgerError.nonPositiveAmount
            }
            let (sum, overflow) = subtotalSumMinor.addingReportingOverflow(share.subtotal.amountMinor)
            guard !overflow else { throw LedgerError.arithmeticOverflow }
            subtotalSumMinor = sum
            targetIDs.append(share.receivableAccountID)
            weights.append(Decimal(share.subtotal.amountMinor))
        }

        guard subtotalSumMinor > 0 else {
            throw LedgerError.nonPositiveAmount
        }

        let taxMinor = try validatedExtraMinor(tax, expectedCurrency: currency, name: "tax")
        let serviceMinor = try validatedExtraMinor(serviceCharge, expectedCurrency: currency, name: "serviceCharge")
        let discountMinor = try validatedExtraMinor(discount, expectedCurrency: currency, name: "discount")

        let (withTax, overflow1) = subtotalSumMinor.addingReportingOverflow(taxMinor)
        guard !overflow1 else { throw LedgerError.arithmeticOverflow }
        let (withService, overflow2) = withTax.addingReportingOverflow(serviceMinor)
        guard !overflow2 else { throw LedgerError.arithmeticOverflow }
        let (grandTotalMinor, overflow3) = withService.subtractingReportingOverflow(discountMinor)
        guard !overflow3 else { throw LedgerError.arithmeticOverflow }

        guard grandTotalMinor > 0 else {
            throw LedgerError.invalidSplitSpecification(
                "Grand total after tax, service charge, and discount must be positive."
            )
        }

        let grandTotal = Money(amountMinor: grandTotalMinor, currency: currency)
        let allocatedMinor = try allocateLargestRemainder(
            totalMinor: grandTotalMinor,
            weights: weights,
            weightSum: Decimal(subtotalSumMinor)
        )

        let debitTargets = zip(targetIDs, allocatedMinor).map { accountID, minor in
            (accountID: accountID, amount: Money(amountMinor: minor, currency: currency))
        }

        return try buildSplitDraft(
            id: id,
            userID: userID,
            idempotencyKey: idempotencyKey,
            occurredAt: occurredAt,
            memo: memo,
            externalFingerprint: externalFingerprint,
            paymentAccountID: paymentAccountID,
            total: grandTotal,
            debitTargets: debitTargets
        )
    }

    // MARK: - Utang & Piutang

    /// Builds a borrowing (Utang) draft from raw account IDs: DEBIT destination `ASSET`,
    /// CREDIT `LIABILITY:payable`. Net worth change is strictly zero.
    /// Callers must verify account types/ownership or prefer the `AccountDTO` overload.
    public static func borrowMoney(
        id: UUID = UUIDv7.generate(),
        userID: UUID,
        idempotencyKey: UUID = UUIDv7.generate(),
        occurredAt: Date = Date(),
        memo: String = "",
        source: EntrySource = .manual,
        externalFingerprint: String? = nil,
        destinationAssetAccountID: UUID,
        payableAccountID: UUID,
        amount: Money
    ) throws -> JournalDraft {
        guard amount.amountMinor > 0 else {
            throw LedgerError.nonPositiveAmount
        }

        let lines = [
            JournalLineDraft(accountID: destinationAssetAccountID, side: .debit, amount: amount),
            JournalLineDraft(accountID: payableAccountID, side: .credit, amount: amount),
        ]

        return JournalDraft(
            id: id,
            userID: userID,
            idempotencyKey: idempotencyKey,
            occurredAt: occurredAt,
            memo: memo,
            source: source,
            externalFingerprint: externalFingerprint,
            lines: lines
        )
    }

    /// Validated `AccountDTO` overload for borrowing (Utang): requires `.asset` destination
    /// and `.liability` / `.payable` counterparty matching `userID`.
    public static func borrowMoney(
        id: UUID = UUIDv7.generate(),
        userID: UUID,
        idempotencyKey: UUID = UUIDv7.generate(),
        occurredAt: Date = Date(),
        memo: String = "",
        source: EntrySource = .manual,
        externalFingerprint: String? = nil,
        intoAccount: AccountDTO,
        payableAccount: AccountDTO,
        amount: Money
    ) throws -> JournalDraft {
        guard intoAccount.userID == userID else {
            throw LedgerError.ownershipMismatch(expectedUserID: userID, actualUserID: intoAccount.userID)
        }
        guard payableAccount.userID == userID else {
            throw LedgerError.ownershipMismatch(expectedUserID: userID, actualUserID: payableAccount.userID)
        }
        guard intoAccount.type == .asset else {
            throw LedgerError.invalidAccountType(expected: .asset, actual: intoAccount.type)
        }
        guard payableAccount.type == .liability else {
            throw LedgerError.invalidAccountType(expected: .liability, actual: payableAccount.type)
        }
        guard payableAccount.subtype == .payable else {
            throw LedgerError.invalidSplitSpecification("Expected payable subtype for borrowing entry.")
        }

        return try borrowMoney(
            id: id,
            userID: userID,
            idempotencyKey: idempotencyKey,
            occurredAt: occurredAt,
            memo: memo,
            source: source,
            externalFingerprint: externalFingerprint,
            destinationAssetAccountID: intoAccount.id,
            payableAccountID: payableAccount.id,
            amount: amount
        )
    }

    /// Builds a Piutang repayment draft from raw account IDs: DEBIT destination `ASSET`,
    /// CREDIT `ASSET:receivable`. Never touches income or expense accounts.
    /// Callers must verify account types/ownership or prefer the `AccountDTO` overload.
    public static func settleReceivable(
        id: UUID = UUIDv7.generate(),
        userID: UUID,
        idempotencyKey: UUID = UUIDv7.generate(),
        occurredAt: Date = Date(),
        memo: String = "",
        source: EntrySource = .manual,
        externalFingerprint: String? = nil,
        destinationAssetAccountID: UUID,
        receivableAccountID: UUID,
        amount: Money
    ) throws -> JournalDraft {
        guard amount.amountMinor > 0 else {
            throw LedgerError.nonPositiveAmount
        }

        let lines = [
            JournalLineDraft(accountID: destinationAssetAccountID, side: .debit, amount: amount),
            JournalLineDraft(accountID: receivableAccountID, side: .credit, amount: amount),
        ]

        return JournalDraft(
            id: id,
            userID: userID,
            idempotencyKey: idempotencyKey,
            occurredAt: occurredAt,
            memo: memo,
            source: source,
            externalFingerprint: externalFingerprint,
            lines: lines
        )
    }

    /// Validated `AccountDTO` overload for Piutang settlement: requires `.asset` destination
    /// and `.asset` / `.receivable` counterparty matching `userID`.
    public static func settleReceivable(
        id: UUID = UUIDv7.generate(),
        userID: UUID,
        idempotencyKey: UUID = UUIDv7.generate(),
        occurredAt: Date = Date(),
        memo: String = "",
        source: EntrySource = .manual,
        externalFingerprint: String? = nil,
        intoAccount: AccountDTO,
        receivableAccount: AccountDTO,
        amount: Money
    ) throws -> JournalDraft {
        guard intoAccount.userID == userID else {
            throw LedgerError.ownershipMismatch(expectedUserID: userID, actualUserID: intoAccount.userID)
        }
        guard receivableAccount.userID == userID else {
            throw LedgerError.ownershipMismatch(expectedUserID: userID, actualUserID: receivableAccount.userID)
        }
        guard intoAccount.type == .asset else {
            throw LedgerError.invalidAccountType(expected: .asset, actual: intoAccount.type)
        }
        guard receivableAccount.type == .asset else {
            throw LedgerError.invalidAccountType(expected: .asset, actual: receivableAccount.type)
        }
        guard receivableAccount.subtype == .receivable else {
            throw LedgerError.invalidSplitSpecification("Expected receivable subtype for Piutang settlement.")
        }

        return try settleReceivable(
            id: id,
            userID: userID,
            idempotencyKey: idempotencyKey,
            occurredAt: occurredAt,
            memo: memo,
            source: source,
            externalFingerprint: externalFingerprint,
            destinationAssetAccountID: intoAccount.id,
            receivableAccountID: receivableAccount.id,
            amount: amount
        )
    }

    /// Builds an Utang repayment draft from raw account IDs: DEBIT `LIABILITY:payable`,
    /// CREDIT source `ASSET`. Never touches income or expense accounts.
    /// Callers must verify account types/ownership or prefer the `AccountDTO` overload.
    public static func settlePayable(
        id: UUID = UUIDv7.generate(),
        userID: UUID,
        idempotencyKey: UUID = UUIDv7.generate(),
        occurredAt: Date = Date(),
        memo: String = "",
        source: EntrySource = .manual,
        externalFingerprint: String? = nil,
        payableAccountID: UUID,
        sourceAssetAccountID: UUID,
        amount: Money
    ) throws -> JournalDraft {
        guard amount.amountMinor > 0 else {
            throw LedgerError.nonPositiveAmount
        }

        let lines = [
            JournalLineDraft(accountID: payableAccountID, side: .debit, amount: amount),
            JournalLineDraft(accountID: sourceAssetAccountID, side: .credit, amount: amount),
        ]

        return JournalDraft(
            id: id,
            userID: userID,
            idempotencyKey: idempotencyKey,
            occurredAt: occurredAt,
            memo: memo,
            source: source,
            externalFingerprint: externalFingerprint,
            lines: lines
        )
    }

    /// Validated `AccountDTO` overload for Utang settlement: requires `.liability` / `.payable`
    /// and `.asset` source matching `userID`.
    public static func settlePayable(
        id: UUID = UUIDv7.generate(),
        userID: UUID,
        idempotencyKey: UUID = UUIDv7.generate(),
        occurredAt: Date = Date(),
        memo: String = "",
        source: EntrySource = .manual,
        externalFingerprint: String? = nil,
        payableAccount: AccountDTO,
        fromAccount: AccountDTO,
        amount: Money
    ) throws -> JournalDraft {
        guard payableAccount.userID == userID else {
            throw LedgerError.ownershipMismatch(expectedUserID: userID, actualUserID: payableAccount.userID)
        }
        guard fromAccount.userID == userID else {
            throw LedgerError.ownershipMismatch(expectedUserID: userID, actualUserID: fromAccount.userID)
        }
        guard payableAccount.type == .liability else {
            throw LedgerError.invalidAccountType(expected: .liability, actual: payableAccount.type)
        }
        guard payableAccount.subtype == .payable else {
            throw LedgerError.invalidSplitSpecification("Expected payable subtype for Utang settlement.")
        }
        guard fromAccount.type == .asset else {
            throw LedgerError.invalidAccountType(expected: .asset, actual: fromAccount.type)
        }

        return try settlePayable(
            id: id,
            userID: userID,
            idempotencyKey: idempotencyKey,
            occurredAt: occurredAt,
            memo: memo,
            source: source,
            externalFingerprint: externalFingerprint,
            payableAccountID: payableAccount.id,
            sourceAssetAccountID: fromAccount.id,
            amount: amount
        )
    }

    // MARK: - Private Exact Helpers

    private static func validatedExtraMinor(
        _ value: Money?,
        expectedCurrency: Currency,
        name: String
    ) throws -> Int64 {
        guard let value else { return 0 }
        guard value.currency == expectedCurrency else {
            throw LedgerError.currencyMismatch(
                expected: expectedCurrency.code,
                actual: value.currency.code
            )
        }
        guard value.amountMinor >= 0 else {
            throw LedgerError.invalidSplitSpecification("\(name) must be non-negative.")
        }
        return value.amountMinor
    }

    private static func buildSplitDraft(
        id: UUID,
        userID: UUID,
        idempotencyKey: UUID,
        occurredAt: Date,
        memo: String,
        externalFingerprint: String?,
        paymentAccountID: UUID,
        total: Money,
        debitTargets: [(accountID: UUID, amount: Money)]
    ) throws -> JournalDraft {
        var lines: [JournalLineDraft] = []
        lines.reserveCapacity(debitTargets.count + 1)

        var positiveSum: Int64 = 0
        for target in debitTargets where target.amount.amountMinor > 0 {
            let (sum, overflow) = positiveSum.addingReportingOverflow(target.amount.amountMinor)
            guard !overflow else { throw LedgerError.arithmeticOverflow }
            positiveSum = sum
            lines.append(
                JournalLineDraft(accountID: target.accountID, side: .debit, amount: target.amount)
            )
        }

        guard positiveSum == total.amountMinor else {
            throw LedgerError.invalidSplitSpecification(
                "Allocated positive split shares (\(positiveSum)) do not equal total (\(total.amountMinor))."
            )
        }

        lines.append(JournalLineDraft(accountID: paymentAccountID, side: .credit, amount: total))

        guard lines.count >= 2 else {
            throw LedgerError.insufficientLines
        }

        return JournalDraft(
            id: id,
            userID: userID,
            idempotencyKey: idempotencyKey,
            occurredAt: occurredAt,
            memo: memo,
            source: .split,
            externalFingerprint: externalFingerprint,
            lines: lines
        )
    }

    /// Distributes `totalMinor` proportionally across non-negative `weights` using the
    /// largest-remainder method with exact `Decimal` math and deterministic tie-breaking.
    private static func allocateLargestRemainder(
        totalMinor: Int64,
        weights: [Decimal],
        weightSum: Decimal
    ) throws -> [Int64] {
        guard totalMinor > 0, weightSum > 0, !weights.isEmpty else {
            throw LedgerError.invalidSplitSpecification("Invalid weights for proportional split.")
        }

        let totalDecimal = Decimal(totalMinor)
        var floors: [Int64] = []
        floors.reserveCapacity(weights.count)

        var remainders: [(index: Int, fraction: Decimal)] = []
        remainders.reserveCapacity(weights.count)

        var floorSum: Int64 = 0
        for (index, weight) in weights.enumerated() {
            var exact = (totalDecimal * weight) / weightSum
            guard !exact.isNaN, exact >= 0 else {
                throw LedgerError.invalidDecimalConversion
            }

            var floored = Decimal()
            NSDecimalRound(&floored, &exact, 0, .down)
            let floorInt = try decimalIntegerToInt64(floored)
            let (sum, overflow) = floorSum.addingReportingOverflow(floorInt)
            guard !overflow else { throw LedgerError.arithmeticOverflow }
            floorSum = sum

            floors.append(floorInt)
            remainders.append((index: index, fraction: exact - floored))
        }

        let (leftover, overflow) = totalMinor.subtractingReportingOverflow(floorSum)
        guard !overflow, leftover >= 0 else {
            throw LedgerError.arithmeticOverflow
        }

        if leftover > 0 {
            let ranked = remainders.sorted { lhs, rhs in
                if lhs.fraction != rhs.fraction {
                    return lhs.fraction > rhs.fraction
                }
                return lhs.index < rhs.index
            }
            guard let countToBump = Int(exactly: leftover),
                  countToBump >= 0,
                  countToBump <= ranked.count else {
                throw LedgerError.arithmeticOverflow
            }
            for step in 0..<countToBump {
                let targetIndex = ranked[step].index
                let (bumped, bumpOverflow) = floors[targetIndex].addingReportingOverflow(1)
                guard !bumpOverflow else { throw LedgerError.arithmeticOverflow }
                floors[targetIndex] = bumped
            }
        }

        return floors
    }

    private static func decimalIntegerToInt64(_ value: Decimal) throws -> Int64 {
        guard !value.isNaN else {
            throw LedgerError.invalidDecimalConversion
        }
        guard value >= Decimal(Int64.min) && value <= Decimal(Int64.max) else {
            throw LedgerError.arithmeticOverflow
        }

        var copy = value
        let raw = NSDecimalString(&copy, nil)
        let integerPart: String
        if let dot = raw.firstIndex(of: ".") {
            let fraction = raw[raw.index(after: dot)...]
            guard fraction.allSatisfy({ $0 == "0" }) else {
                throw LedgerError.invalidDecimalConversion
            }
            integerPart = String(raw[..<dot])
        } else {
            integerPart = raw
        }

        guard let result = Int64(integerPart) else {
            throw LedgerError.arithmeticOverflow
        }
        return result
    }
}
