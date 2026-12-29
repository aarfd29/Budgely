import XCTest
import Foundation
import CoreContracts
import BudgelyLedger
import BudgelyPersistence
import BudgelyCollaboration

final class SplitBillAndDebtCollabTests: XCTestCase {
    private let userID = UUIDv7.generate()
    private let otherUserID = UUIDv7.generate()
    private let t0 = Date(timeIntervalSince1970: 1_735_200_000)

    private func makeAccount(
        name: String,
        type: AccountType,
        subtype: AccountSubtype,
        currency: Currency = .idr,
        ownerID: UUID? = nil
    ) -> AccountDTO {
        AccountDTO(
            id: UUIDv7.generate(),
            userID: ownerID ?? userID,
            name: name,
            type: type,
            subtype: subtype,
            currency: currency,
            createdAt: t0,
            updatedAt: t0
        )
    }

    // MARK: - SplitBillCalculator: Equal

    func testEqualSplitConservesRp100kAndRp100001AcrossThreeParticipants() throws {
        let p1 = UUIDv7.generate()
        let p2 = UUIDv7.generate()
        let p3 = UUIDv7.generate()

        let split100k = try SplitBillCalculator.equal(
            totalMinor: 100_000,
            participantIDs: [p1, p2, p3]
        )
        XCTAssertEqual(split100k[p1], 33_334)
        XCTAssertEqual(split100k[p2], 33_333)
        XCTAssertEqual(split100k[p3], 33_333)
        XCTAssertEqual(split100k.values.reduce(Int64(0), +), 100_000)

        let split100001 = try SplitBillCalculator.equal(
            totalMinor: 100_001,
            participantIDs: [p1, p2, p3]
        )
        XCTAssertEqual(split100001[p1], 33_334)
        XCTAssertEqual(split100001[p2], 33_334)
        XCTAssertEqual(split100001[p3], 33_333)
        XCTAssertEqual(split100001.values.reduce(Int64(0), +), 100_001)

        // Remainder assigned deterministically to specified recipient
        let customRecipient = try SplitBillCalculator.equal(
            totalMinor: 100_000,
            participantIDs: [p1, p2, p3],
            remainderRecipientID: p3
        )
        XCTAssertEqual(customRecipient[p1], 33_333)
        XCTAssertEqual(customRecipient[p2], 33_333)
        XCTAssertEqual(customRecipient[p3], 33_334)
        XCTAssertEqual(customRecipient.values.reduce(Int64(0), +), 100_000)
    }

    func testEqualSplitValidationErrors() {
        let p1 = UUIDv7.generate()
        let unknown = UUIDv7.generate()

        XCTAssertThrowsError(try SplitBillCalculator.equal(totalMinor: 10_000, participantIDs: [])) { error in
            XCTAssertEqual(error as? CollabError, .emptyParticipants)
        }
        XCTAssertThrowsError(try SplitBillCalculator.equal(totalMinor: 0, participantIDs: [p1])) { error in
            XCTAssertEqual(error as? CollabError, .invalidTotalAmount)
        }
        XCTAssertThrowsError(try SplitBillCalculator.equal(totalMinor: -500, participantIDs: [p1])) { error in
            XCTAssertEqual(error as? CollabError, .invalidTotalAmount)
        }
        XCTAssertThrowsError(try SplitBillCalculator.equal(totalMinor: 100, participantIDs: [p1, p1])) { error in
            guard case CollabError.invalidParticipantShare = error else {
                return XCTFail("Expected invalidParticipantShare, got \(error)")
            }
        }
        XCTAssertThrowsError(
            try SplitBillCalculator.equal(totalMinor: 100, participantIDs: [p1], remainderRecipientID: unknown)
        ) { error in
            XCTAssertEqual(error as? CollabError, .missingParticipant(unknown))
        }
    }

    // MARK: - SplitBillCalculator: Exact

    func testExactSplitValidAndRejectsMismatchDuplicateNegativeOverflow() throws {
        let p1 = UUIDv7.generate()
        let p2 = UUIDv7.generate()
        let p3 = UUIDv7.generate()

        let valid = try SplitBillCalculator.exact(
            totalMinor: 100_000,
            shares: [
                (participantID: p1, amountMinor: 50_000),
                (participantID: p2, amountMinor: 30_000),
                (participantID: p3, amountMinor: 20_000),
            ]
        )
        XCTAssertEqual(valid[p1], 50_000)
        XCTAssertEqual(valid[p2], 30_000)
        XCTAssertEqual(valid[p3], 20_000)
        XCTAssertEqual(valid.values.reduce(Int64(0), +), 100_000)

        // Mismatched sum
        XCTAssertThrowsError(
            try SplitBillCalculator.exact(
                totalMinor: 100_000,
                shares: [
                    (participantID: p1, amountMinor: 50_000),
                    (participantID: p2, amountMinor: 49_999),
                ]
            )
        ) { error in
            guard case CollabError.invalidParticipantShare = error else {
                return XCTFail("Expected invalidParticipantShare, got \(error)")
            }
        }

        // Duplicate participant
        XCTAssertThrowsError(
            try SplitBillCalculator.exact(
                totalMinor: 100_000,
                shares: [
                    (participantID: p1, amountMinor: 50_000),
                    (participantID: p1, amountMinor: 50_000),
                ]
            )
        ) { error in
            guard case CollabError.invalidParticipantShare = error else {
                return XCTFail("Expected invalidParticipantShare, got \(error)")
            }
        }

        // Negative share
        XCTAssertThrowsError(
            try SplitBillCalculator.exact(
                totalMinor: 100_000,
                shares: [
                    (participantID: p1, amountMinor: 100_500),
                    (participantID: p2, amountMinor: -500),
                ]
            )
        ) { error in
            guard case CollabError.invalidParticipantShare = error else {
                return XCTFail("Expected invalidParticipantShare, got \(error)")
            }
        }

        // Int64 overflow
        XCTAssertThrowsError(
            try SplitBillCalculator.exact(
                totalMinor: Int64.max,
                shares: [
                    (participantID: p1, amountMinor: Int64.max),
                    (participantID: p2, amountMinor: 1),
                ]
            )
        ) { error in
            XCTAssertEqual(error as? CollabError, .arithmeticOverflow)
        }
    }

    // MARK: - SplitBillCalculator: Percent

    func testPercentSplitLargestRemainderAndRejectsInvalidSum() throws {
        let p1 = UUIDv7.generate()
        let p2 = UUIDv7.generate()
        let p3 = UUIDv7.generate()

        let pct1 = Decimal(string: "33.33")!
        let pct2 = Decimal(string: "33.33")!
        let pct3 = Decimal(string: "33.34")!

        let exact100k = try SplitBillCalculator.percent(
            totalMinor: 100_000,
            percentages: [
                (participantID: p1, percent: pct1),
                (participantID: p2, percent: pct2),
                (participantID: p3, percent: pct3),
            ]
        )
        XCTAssertEqual(exact100k[p1], 33_330)
        XCTAssertEqual(exact100k[p2], 33_330)
        XCTAssertEqual(exact100k[p3], 33_340)
        XCTAssertEqual(exact100k.values.reduce(Int64(0), +), 100_000)

        // With remainder: 100_001 -> p3 has largest fractional remainder (0.3334 > 0.3333)
        let withRemainder = try SplitBillCalculator.percent(
            totalMinor: 100_001,
            percentages: [
                (participantID: p1, percent: pct1),
                (participantID: p2, percent: pct2),
                (participantID: p3, percent: pct3),
            ]
        )
        XCTAssertEqual(withRemainder[p1], 33_330)
        XCTAssertEqual(withRemainder[p2], 33_330)
        XCTAssertEqual(withRemainder[p3], 33_341)
        XCTAssertEqual(withRemainder.values.reduce(Int64(0), +), 100_001)

        // Tie-break with remainderRecipientID: 50/50 on 101 -> remainder goes to p2
        let tied = try SplitBillCalculator.percent(
            totalMinor: 101,
            percentages: [
                (participantID: p1, percent: Decimal(50)),
                (participantID: p2, percent: Decimal(50)),
            ],
            remainderRecipientID: p2
        )
        XCTAssertEqual(tied[p1], 50)
        XCTAssertEqual(tied[p2], 51)
        XCTAssertEqual(tied.values.reduce(Int64(0), +), 101)

        // Invalid percentage sum != 100
        let badSum = Decimal(string: "99.99")!
        XCTAssertThrowsError(
            try SplitBillCalculator.percent(
                totalMinor: 100_000,
                percentages: [
                    (participantID: p1, percent: pct1),
                    (participantID: p2, percent: pct1),
                    (participantID: p3, percent: pct1),
                ]
            )
        ) { error in
            XCTAssertEqual(error as? CollabError, .invalidPercentageSum(badSum))
        }
    }

    // MARK: - SplitBillCalculator: Itemized OCR Receipt

    func testItemizedSplitWithSharedItemsTaxServiceDiscountConservesGrandTotal() throws {
        let me = UUIDv7.generate()
        let andi = UUIDv7.generate()
        let budi = UUIDv7.generate()

        let ramen = CapturedReceiptLineItem(name: "Ramen", unitPriceMinor: 60_000, lineTotalMinor: 60_000)
        let kopi = CapturedReceiptLineItem(name: "Kopi", unitPriceMinor: 30_000, lineTotalMinor: 30_000)
        let gyoza = CapturedReceiptLineItem(name: "Gyoza Sharing", unitPriceMinor: 35_000, lineTotalMinor: 35_000)

        let subtotal: Int64 = 60_000 + 30_000 + 35_000 // 125_000
        let ppn11: Int64 = 13_750 // PPN 11% of 125_000
        let serviceCharge: Int64 = 6_250 // 5% service charge
        let discount: Int64 = 10_000
        let grandTotal = subtotal + ppn11 + serviceCharge - discount // 135_000

        let shares = try SplitBillCalculator.itemized(
            lineItems: [ramen, kopi, gyoza],
            assignments: [
                ItemizedAssignment(lineItemID: ramen.id, participantIDs: [me]),
                ItemizedAssignment(lineItemID: kopi.id, participantIDs: [andi]),
                ItemizedAssignment(lineItemID: gyoza.id, participantIDs: [me, andi, budi]),
            ],
            taxMinor: ppn11,
            serviceChargeMinor: serviceCharge,
            discountMinor: discount,
            participantIDs: [me, andi, budi]
        )

        XCTAssertEqual(shares.values.reduce(Int64(0), +), grandTotal)
        XCTAssertGreaterThan(shares[me]!, shares[andi]!)
        XCTAssertGreaterThan(shares[andi]!, shares[budi]!)

        // Unassigned line item rejected
        XCTAssertThrowsError(
            try SplitBillCalculator.itemized(
                lineItems: [ramen, kopi],
                assignments: [ItemizedAssignment(lineItemID: ramen.id, participantIDs: [me])],
                taxMinor: 0,
                serviceChargeMinor: 0,
                discountMinor: 0,
                participantIDs: [me, andi]
            )
        ) { error in
            XCTAssertEqual(error as? CollabError, .unassignedLineItem(kopi.id))
        }

        // Missing participant rejected
        let stranger = UUIDv7.generate()
        XCTAssertThrowsError(
            try SplitBillCalculator.itemized(
                lineItems: [ramen],
                assignments: [ItemizedAssignment(lineItemID: ramen.id, participantIDs: [stranger])],
                taxMinor: 0,
                serviceChargeMinor: 0,
                discountMinor: 0,
                participantIDs: [me, andi]
            )
        ) { error in
            XCTAssertEqual(error as? CollabError, .missingParticipant(stranger))
        }

        // Discount wiping out grand total rejected
        XCTAssertThrowsError(
            try SplitBillCalculator.itemized(
                lineItems: [kopi],
                assignments: [ItemizedAssignment(lineItemID: kopi.id, participantIDs: [me])],
                taxMinor: 0,
                serviceChargeMinor: 0,
                discountMinor: 30_000,
                participantIDs: [me]
            )
        ) { error in
            XCTAssertEqual(error as? CollabError, .invalidTotalAmount)
        }
    }

    // MARK: - SplitBillManager Lifecycle: Paid By Current User + Piutang Settlement

    func testSplitPaidByCurrentUserAndPartialFullSettlementNoDoubleCounting() async throws {
        let store = LocalFirstLedgerStore()
        let manager = SplitBillManager()

        let bca = makeAccount(name: "BCA", type: .asset, subtype: .bank)
        let gopay = makeAccount(name: "GoPay", type: .asset, subtype: .ewallet)
        let food = makeAccount(name: "Makan", type: .expense, subtype: .food)
        let piutangAndi = makeAccount(name: "Piutang Andi", type: .asset, subtype: .receivable)
        let piutangBudi = makeAccount(name: "Piutang Budi", type: .asset, subtype: .receivable)

        for account in [bca, gopay, food, piutangAndi, piutangBudi] {
            try await store.registerAccount(account)
        }

        let meID = UUIDv7.generate()
        let andiID = UUIDv7.generate()
        let budiID = UUIDv7.generate()
        let shares = try SplitBillCalculator.equal(totalMinor: 100_000, participantIDs: [meID, andiID, budiID])

        let dueDate = t0.addingTimeInterval(7 * 86_400)
        let (created, splitEntry) = try await manager.createSplitPaidByCurrentUser(
            userID: userID,
            title: "Makan Siang Tim",
            mode: .equal,
            total: Money(amountMinor: 100_000, currency: .idr),
            paymentAccount: bca,
            participants: [
                SplitParticipantInput(
                    id: meID,
                    displayName: "Saya",
                    linkedAccount: food,
                    owedMinor: shares[meID]!,
                    isCurrentUser: true
                ),
                SplitParticipantInput(
                    id: andiID,
                    displayName: "Andi",
                    contactHandle: "@andi",
                    linkedAccount: piutangAndi,
                    owedMinor: shares[andiID]!
                ),
                SplitParticipantInput(
                    id: budiID,
                    displayName: "Budi",
                    contactHandle: "@budi",
                    linkedAccount: piutangBudi,
                    owedMinor: shares[budiID]!
                ),
            ],
            occurredAt: t0,
            dueDate: dueDate,
            into: store
        )

        XCTAssertEqual(splitEntry.source, .split)
        XCTAssertEqual(created.outstandingMinor, 66_666)
        XCTAssertFalse(created.isSettled)

        var entries = await store.allEntries()
        try AccountBalanceCalculator.verifyZeroSumTrialBalance(entries: entries)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: food, entries: entries).amountMinor, 33_334)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: piutangAndi, entries: entries).amountMinor, 33_333)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: piutangBudi, entries: entries).amountMinor, 33_333)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: bca, entries: entries).amountMinor, -100_000)

        // Zero / negative settlements rejected
        do {
            _ = try await manager.settleShare(
                groupID: created.id,
                participantID: andiID,
                amountMinor: 0,
                settlementAccount: gopay,
                counterpartyAccount: piutangAndi,
                at: t0.addingTimeInterval(3_600),
                into: store
            )
            XCTFail("Expected nonPositiveSettlement")
        } catch let error as CollabError {
            XCTAssertEqual(error, .nonPositiveSettlement)
        }

        // Overpayment rejected
        do {
            _ = try await manager.settleShare(
                groupID: created.id,
                participantID: andiID,
                amountMinor: 33_334,
                settlementAccount: gopay,
                counterpartyAccount: piutangAndi,
                at: t0.addingTimeInterval(3_600),
                into: store
            )
            XCTFail("Expected settlementExceedsOutstanding")
        } catch let error as CollabError {
            XCTAssertEqual(error, .settlementExceedsOutstanding(requestedMinor: 33_334, remainingMinor: 33_333))
        }

        // Partial settlement for Andi (Rp 20.000)
        let (afterPartial, _) = try await manager.settleShare(
            groupID: created.id,
            participantID: andiID,
            amountMinor: 20_000,
            settlementAccount: gopay,
            counterpartyAccount: piutangAndi,
            at: t0.addingTimeInterval(3_600),
            into: store
        )
        XCTAssertEqual(afterPartial.outstandingMinor, 46_666)
        XCTAssertFalse(afterPartial.isSettled)

        // Full remaining settlement for Andi (Rp 13.333) with replay idempotency
        let replayKey = UUIDv7.generate()
        let (afterAndiPaid, _) = try await manager.settleShare(
            groupID: created.id,
            participantID: andiID,
            amountMinor: 13_333,
            settlementAccount: gopay,
            counterpartyAccount: piutangAndi,
            at: t0.addingTimeInterval(7_200),
            idempotencyKey: replayKey,
            into: store
        )
        // Replay same idempotencyKey -> must NOT double-increment settledMinor
        let (afterReplay, _) = try await manager.settleShare(
            groupID: created.id,
            participantID: andiID,
            amountMinor: 13_333,
            settlementAccount: gopay,
            counterpartyAccount: piutangAndi,
            at: t0.addingTimeInterval(7_200),
            idempotencyKey: replayKey,
            into: store
        )
        XCTAssertEqual(afterAndiPaid.outstandingMinor, 33_333)
        XCTAssertEqual(afterReplay.outstandingMinor, 33_333)

        // Settle Budi completely (Rp 33.333)
        let (fullySettled, _) = try await manager.settleShare(
            groupID: created.id,
            participantID: budiID,
            amountMinor: 33_333,
            settlementAccount: bca,
            counterpartyAccount: piutangBudi,
            at: t0.addingTimeInterval(10_800),
            into: store
        )
        XCTAssertTrue(fullySettled.isSettled)
        XCTAssertEqual(fullySettled.outstandingMinor, 0)
        let openGroups = await manager.openGroups()
        XCTAssertTrue(openGroups.isEmpty)

        // Assert zero double-counting of EXPENSE
        entries = await store.allEntries()
        try AccountBalanceCalculator.verifyZeroSumTrialBalance(entries: entries)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: food, entries: entries).amountMinor, 33_334)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: piutangAndi, entries: entries).amountMinor, 0)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: piutangBudi, entries: entries).amountMinor, 0)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: gopay, entries: entries).amountMinor, 33_333)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: bca, entries: entries).amountMinor, -66_667)

        // Outbox holds account registrations + split entry + 3 settlement entries
        let outbox = await store.allOutboxItems()
        let journalOutbox = outbox.filter { $0.entityType == .journalEntry }
        XCTAssertEqual(journalOutbox.count, 4)
    }

    // MARK: - SplitBillManager Lifecycle: Paid By Friend + Utang Settlement

    func testSplitPaidByFriendAndSettlePayableNoDoubleCounting() async throws {
        let store = LocalFirstLedgerStore()
        let manager = SplitBillManager()

        let bca = makeAccount(name: "BCA", type: .asset, subtype: .bank)
        let food = makeAccount(name: "Makan", type: .expense, subtype: .food)
        let utangCitra = makeAccount(name: "Utang Citra", type: .liability, subtype: .payable)

        for account in [bca, food, utangCitra] {
            try await store.registerAccount(account)
        }

        let citraParticipantID = UUIDv7.generate()
        let (group, _) = try await manager.createSplitPaidByFriend(
            userID: userID,
            title: "Ngopi Sore",
            mode: .exact,
            total: Money(amountMinor: 120_000, currency: .idr),
            myShare: Money(amountMinor: 45_000, currency: .idr),
            friendDisplayName: "Citra",
            friendContactHandle: "@citra",
            friendParticipantID: citraParticipantID,
            myExpenseAccount: food,
            payableAccount: utangCitra,
            occurredAt: t0,
            dueDate: t0.addingTimeInterval(3 * 86_400),
            into: store
        )

        XCTAssertFalse(group.paidByCurrentUser)
        XCTAssertFalse(group.isSettled)
        XCTAssertEqual(group.outstandingMinor, 45_000)

        var entries = await store.allEntries()
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: food, entries: entries).amountMinor, 45_000)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: utangCitra, entries: entries).amountMinor, 45_000)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: bca, entries: entries).amountMinor, 0)

        // Overpayment rejected on payable
        do {
            _ = try await manager.settleShare(
                groupID: group.id,
                participantID: citraParticipantID,
                amountMinor: 50_000,
                settlementAccount: bca,
                counterpartyAccount: utangCitra,
                at: t0.addingTimeInterval(3_600),
                into: store
            )
            XCTFail("Expected settlementExceedsOutstanding")
        } catch let error as CollabError {
            XCTAssertEqual(error, .settlementExceedsOutstanding(requestedMinor: 50_000, remainingMinor: 45_000))
        }

        // Full settlement clears Payable while leaving Expense strictly unchanged
        let (settled, _) = try await manager.settleShare(
            groupID: group.id,
            participantID: citraParticipantID,
            amountMinor: 45_000,
            settlementAccount: bca,
            counterpartyAccount: utangCitra,
            at: t0.addingTimeInterval(3_600),
            into: store
        )
        XCTAssertTrue(settled.isSettled)
        XCTAssertEqual(settled.outstandingMinor, 0)

        entries = await store.allEntries()
        try AccountBalanceCalculator.verifyZeroSumTrialBalance(entries: entries)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: food, entries: entries).amountMinor, 45_000)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: utangCitra, entries: entries).amountMinor, 0)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: bca, entries: entries).amountMinor, -45_000)
    }

    func testSplitManagerRejectsOwnershipAndCurrencyMismatch() async throws {
        let store = LocalFirstLedgerStore()
        let manager = SplitBillManager()

        let bcaIDR = makeAccount(name: "BCA", type: .asset, subtype: .bank, currency: .idr)
        let foodUSD = makeAccount(name: "Food USD", type: .expense, subtype: .food, currency: .usd)
        let piutangOtherUser = makeAccount(
            name: "Piutang X",
            type: .asset,
            subtype: .receivable,
            ownerID: otherUserID
        )
        let piutangAndi = makeAccount(name: "Piutang Andi", type: .asset, subtype: .receivable)

        for account in [bcaIDR, foodUSD, piutangOtherUser, piutangAndi] {
            try await store.registerAccount(account)
        }

        do {
            _ = try await manager.createSplitPaidByCurrentUser(
                userID: userID,
                title: "Mismatch Currency",
                mode: .equal,
                total: Money(amountMinor: 100_000, currency: .idr),
                paymentAccount: bcaIDR,
                participants: [
                    SplitParticipantInput(displayName: "Saya", linkedAccount: foodUSD, owedMinor: 50_000, isCurrentUser: true),
                    SplitParticipantInput(displayName: "Andi", linkedAccount: piutangAndi, owedMinor: 50_000),
                ],
                into: store
            )
            XCTFail("Expected currencyMismatch")
        } catch let error as CollabError {
            XCTAssertEqual(error, .currencyMismatch(expected: "IDR", actual: "USD"))
        }

        do {
            _ = try await manager.createSplitPaidByCurrentUser(
                userID: userID,
                title: "Mismatch Owner",
                mode: .equal,
                total: Money(amountMinor: 100_000, currency: .idr),
                paymentAccount: bcaIDR,
                participants: [
                    SplitParticipantInput(displayName: "Andi", linkedAccount: piutangOtherUser, owedMinor: 100_000),
                ],
                into: store
            )
            XCTFail("Expected ownershipMismatch")
        } catch let error as CollabError {
            XCTAssertEqual(error, .ownershipMismatch)
        }
    }

    // MARK: - DebtTrackerService

    func testDebtTrackerAggregatesMultipleContactsFromLedgerTruth() async throws {
        let store = LocalFirstLedgerStore()
        let manager = SplitBillManager()

        let bca = makeAccount(name: "BCA", type: .asset, subtype: .bank)
        let food = makeAccount(name: "Makan", type: .expense, subtype: .food)
        let piutangAndi = makeAccount(name: "Piutang Andi", type: .asset, subtype: .receivable)
        let utangCitra = makeAccount(name: "Utang Citra", type: .liability, subtype: .payable)
        let piutangSettled = makeAccount(name: "Piutang Dini", type: .asset, subtype: .receivable)

        for account in [bca, food, piutangAndi, utangCitra, piutangSettled] {
            try await store.registerAccount(account)
        }

        let dueSoon = t0.addingTimeInterval(2 * 86_400)
        let dueLater = t0.addingTimeInterval(10 * 86_400)

        // Group 1: Andi owes 60_000 (due later)
        _ = try await manager.createSplitPaidByCurrentUser(
            userID: userID,
            title: "Dinner 1",
            mode: .exact,
            total: Money(amountMinor: 100_000, currency: .idr),
            paymentAccount: bca,
            participants: [
                SplitParticipantInput(displayName: "Saya", linkedAccount: food, owedMinor: 40_000, isCurrentUser: true),
                SplitParticipantInput(displayName: "Andi", contactHandle: "@andi", linkedAccount: piutangAndi, owedMinor: 60_000),
            ],
            occurredAt: t0,
            dueDate: dueLater,
            into: store
        )

        // Group 2: Andi owes 40_000 (due sooner)
        _ = try await manager.createSplitPaidByCurrentUser(
            userID: userID,
            title: "Dinner 2",
            mode: .exact,
            total: Money(amountMinor: 40_000, currency: .idr),
            paymentAccount: bca,
            participants: [
                SplitParticipantInput(displayName: "Andi", contactHandle: "@andi", linkedAccount: piutangAndi, owedMinor: 40_000),
            ],
            occurredAt: t0,
            dueDate: dueSoon,
            into: store
        )

        // Group 3: I owe Citra 35_000
        _ = try await manager.createSplitPaidByFriend(
            userID: userID,
            title: "Coffee",
            mode: .exact,
            myShare: Money(amountMinor: 35_000, currency: .idr),
            friendDisplayName: "Citra",
            friendContactHandle: "@citra",
            myExpenseAccount: food,
            payableAccount: utangCitra,
            occurredAt: t0,
            dueDate: dueSoon,
            into: store
        )

        // Direct borrowing (no split group): +25_000 payable to Citra
        let borrowDraft = try JournalBuilders.borrowMoney(
            userID: userID,
            occurredAt: t0,
            memo: "Pinjam cash",
            intoAccount: bca,
            payableAccount: utangCitra,
            amount: Money(amountMinor: 25_000, currency: .idr)
        )
        _ = try await store.post(borrowDraft)

        let accounts = await store.allAccounts()
        let entries = await store.allEntries()
        let groups = await manager.allGroups()

        let position = try DebtTrackerService.positionSummary(
            accounts: accounts,
            entries: entries,
            groups: groups,
            currency: .idr
        )

        // Ledger truth: Andi receivable = 100_000; Citra payable = 35_000 + 25_000 = 60_000
        XCTAssertEqual(position.totalReceivableMinor, 100_000)
        XCTAssertEqual(position.totalPayableMinor, 60_000)
        XCTAssertEqual(position.netDebtPositionMinor, 40_000)
        XCTAssertEqual(position.contacts.count, 2) // Dini settled (0) excluded

        let andiSummary = try XCTUnwrap(position.contacts.first { $0.accountID == piutangAndi.id })
        XCTAssertEqual(andiSummary.direction, .receivable)
        XCTAssertEqual(andiSummary.balanceMinor, 100_000)
        XCTAssertEqual(andiSummary.openGroupCount, 2)
        XCTAssertEqual(andiSummary.earliestDueDate, dueSoon)
        XCTAssertEqual(andiSummary.contactHandle, "@andi")

        let citraSummary = try XCTUnwrap(position.contacts.first { $0.accountID == utangCitra.id })
        XCTAssertEqual(citraSummary.direction, .payable)
        XCTAssertEqual(citraSummary.balanceMinor, 60_000)
        XCTAssertEqual(citraSummary.openGroupCount, 1)
        XCTAssertEqual(citraSummary.earliestDueDate, dueSoon)

        // Cross-check directly against AccountBalanceCalculator
        XCTAssertEqual(
            andiSummary.balanceMinor,
            try AccountBalanceCalculator.balance(for: piutangAndi, entries: entries).amountMinor
        )
        XCTAssertEqual(
            citraSummary.balanceMinor,
            try AccountBalanceCalculator.balance(for: utangCitra, entries: entries).amountMinor
        )
    }

    // MARK: - SplitBillShareFormatter

    func testShareFormatterLocalesInt64MinAndPrivacySanitization() {
        XCTAssertEqual(SplitBillShareFormatter.formatMoney(amountMinor: 33_334, currency: .idr, locale: .idID), "Rp 33.334")
        XCTAssertEqual(SplitBillShareFormatter.formatMoney(amountMinor: 33_334, currency: .idr, locale: .enUS), "IDR 33,334")
        XCTAssertEqual(SplitBillShareFormatter.formatMoney(amountMinor: 1_250, currency: .usd, locale: .enUS), "$12.50")

        // Int64.min must never trap or overflow
        let minFormatted = SplitBillShareFormatter.formatMoney(amountMinor: Int64.min, currency: .idr, locale: .idID)
        XCTAssertEqual(minFormatted, "-Rp 9.223.372.036.854.775.808")

        let foodID = UUIDv7.generate()
        let andiAccID = UUIDv7.generate()
        let sensitiveGroup = SplitBillGroupDTO(
            userID: userID,
            title: "Makan BCA 4111-2222-3333-4444 CVV 123 rek 1234567890",
            currency: .idr,
            mode: .equal,
            totalMinor: 100_000,
            paidByCurrentUser: true,
            payerDisplayName: "Budi",
            linkedJournalEntryID: UUIDv7.generate(),
            occurredAt: t0,
            dueDate: t0.addingTimeInterval(86_400),
            participants: [
                SplitParticipantDTO(displayName: "Budi", linkedAccountID: foodID, owedMinor: 33_334, settledMinor: 33_334, isCurrentUser: true),
                SplitParticipantDTO(displayName: "Andi", contactHandle: "081234567890", linkedAccountID: andiAccID, owedMinor: 66_666, settledMinor: 0, isCurrentUser: false),
            ]
        )

        let idSummary = SplitBillShareFormatter.formatGroupSummary(sensitiveGroup, locale: .idID)
        XCTAssertTrue(idSummary.contains("Rp 100.000"))
        XCTAssertTrue(idSummary.contains("Rp 66.666"))
        XCTAssertTrue(idSummary.contains("Rp 33.334"))
        XCTAssertFalse(idSummary.contains("4111-2222-3333-4444"))
        XCTAssertFalse(idSummary.contains("CVV 123"))
        XCTAssertFalse(idSummary.contains("1234567890"))
        XCTAssertFalse(idSummary.contains("081234567890"))

        let enSummary = SplitBillShareFormatter.formatGroupSummary(sensitiveGroup, locale: .enUS)
        XCTAssertTrue(enSummary.contains("IDR 100,000"))
        XCTAssertTrue(enSummary.contains("IDR 66,666"))
        XCTAssertFalse(enSummary.contains("4111-2222-3333-4444"))
        XCTAssertFalse(enSummary.contains("CVV 123"))
        XCTAssertFalse(enSummary.contains("1234567890"))

        let reminderID = SplitBillShareFormatter.formatPaymentReminder(
            for: sensitiveGroup.participants[1],
            in: sensitiveGroup,
            locale: .idID
        )
        XCTAssertTrue(reminderID.contains("Andi"))
        XCTAssertTrue(reminderID.contains("Rp 66.666"))
        XCTAssertFalse(reminderID.contains("4111-2222-3333-4444"))

        let debtSummary = ContactDebtSummary(
            displayName: "Andi",
            accountID: andiAccID,
            direction: .receivable,
            currency: .idr,
            balanceMinor: 66_666,
            earliestDueDate: t0.addingTimeInterval(86_400),
            openGroupCount: 1
        )
        let debtReminderEN = SplitBillShareFormatter.formatDebtReminder(summary: debtSummary, locale: .enUS)
        XCTAssertTrue(debtReminderEN.contains("IDR 66,666"))
        XCTAssertTrue(debtReminderEN.contains("Andi"))
    }

    func testShareFormatterRedactionParityWithSensitiveTextRedactor() {
        let group = SplitBillGroupDTO(
            userID: userID,
            title: "Bayar VA 88012345678 kode keamanan 999 security code 123 passcode 456789 123456 adalah kode OTP",
            currency: .idr,
            mode: .equal,
            totalMinor: 50_000,
            paidByCurrentUser: true,
            payerDisplayName: "Saya",
            linkedJournalEntryID: UUIDv7.generate(),
            occurredAt: t0,
            participants: [
                SplitParticipantDTO(displayName: "Andi", linkedAccountID: UUIDv7.generate(), owedMinor: 50_000, settledMinor: 0, isCurrentUser: false)
            ]
        )

        let idText = SplitBillShareFormatter.formatGroupSummary(group, locale: .idID)
        XCTAssertFalse(idText.contains("88012345678"))
        XCTAssertFalse(idText.contains("999"))
        XCTAssertFalse(idText.contains("123"))
        XCTAssertFalse(idText.contains("456789"))
        XCTAssertFalse(idText.contains("123456"))
        XCTAssertTrue(idText.contains("•••"))

        let enText = SplitBillShareFormatter.formatGroupSummary(group, locale: .enUS)
        XCTAssertFalse(enText.contains("88012345678"))
        XCTAssertFalse(enText.contains("456789"))
        XCTAssertFalse(enText.contains("123456"))
        XCTAssertTrue(enText.contains("[account redacted]"))
    }
}
