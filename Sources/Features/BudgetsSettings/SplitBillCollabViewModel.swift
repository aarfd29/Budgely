import Foundation
import CoreContracts
import BudgelyLedger
import BudgelyPersistence
import BudgelyCollaboration

/// Pure-`Foundation` ViewModel driving the Split Bill & Utang-Piutang collaboration hub.
///
/// All allocations use exact integer minor units (`SplitBillCalculator`) and all postings
/// flow strictly through `SplitBillManager` + `LocalFirstLedgerStore` (zero double-counted expenses).
@MainActor
public final class SplitBillCollabViewModel {
    public private(set) var groups: [SplitBillGroupDTO] = []
    public private(set) var debtPosition: DebtPositionSummary?
    public private(set) var lastShareText: String = ""
    public private(set) var lastErrorMessage: String?
    public private(set) var stateVersion: Int = 0
    public var onStateChanged: (@MainActor () -> Void)?

    public let userID: UUID
    public let currency: Currency
    public let manager: SplitBillManager

    public init(
        userID: UUID,
        currency: Currency = .idr,
        manager: SplitBillManager = SplitBillManager()
    ) {
        self.userID = userID
        self.currency = currency
        self.manager = manager
    }

    public var openGroups: [SplitBillGroupDTO] {
        groups.filter { !$0.isSettled }
    }

    public var totalReceivableMinor: Int64 {
        debtPosition?.totalReceivableMinor ?? 0
    }

    public var totalPayableMinor: Int64 {
        debtPosition?.totalPayableMinor ?? 0
    }

    public var contactSummaries: [ContactDebtSummary] {
        debtPosition?.contacts ?? []
    }

    public func refresh(accounts: [AccountDTO], entries: [PostedJournalEntry], includeSettled: Bool = false) async {
        groups = await manager.allGroups()
        do {
            debtPosition = try DebtTrackerService.positionSummary(
                accounts: accounts,
                entries: entries,
                groups: groups,
                currency: currency,
                includeSettled: includeSettled
            )
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = "Gagal memuat ringkasan utang-piutang."
        }
        notifyStateChanged()
    }

    /// Computes exact minor-unit shares using `SplitBillCalculator.equal`.
    public func previewEqualSplit(
        totalMinor: Int64,
        participantIDs: [UUID],
        remainderRecipientID: UUID? = nil
    ) throws -> [UUID: Int64] {
        try SplitBillCalculator.equal(
            totalMinor: totalMinor,
            participantIDs: participantIDs,
            remainderRecipientID: remainderRecipientID
        )
    }

    /// Creates an equal split bill paid by the current user, conserving every single minor unit.
    @discardableResult
    public func createEqualSplitPaidByMe(
        title: String,
        totalMinor: Int64,
        paymentAccount: AccountDTO,
        myExpenseAccount: AccountDTO,
        friendReceivables: [(name: String, contactHandle: String?, account: AccountDTO)],
        occurredAt: Date = Date(),
        dueDate: Date? = nil,
        into store: LocalFirstLedgerStore
    ) async throws -> (group: SplitBillGroupDTO, entry: PostedJournalEntry) {
        lastErrorMessage = nil
        let myID = UUIDv7.generate(at: occurredAt)
        let friendIDs = friendReceivables.map { _ in UUIDv7.generate(at: occurredAt) }
        let orderedIDs = [myID] + friendIDs

        let shares = try SplitBillCalculator.equal(
            totalMinor: totalMinor,
            participantIDs: orderedIDs,
            remainderRecipientID: myID
        )

        var participants: [SplitParticipantInput] = [
            SplitParticipantInput(
                id: myID,
                displayName: "Saya",
                linkedAccount: myExpenseAccount,
                owedMinor: shares[myID] ?? 0,
                isCurrentUser: true
            )
        ]

        for (index, friend) in friendReceivables.enumerated() {
            let pid = friendIDs[index]
            participants.append(
                SplitParticipantInput(
                    id: pid,
                    displayName: friend.name,
                    contactHandle: friend.contactHandle,
                    linkedAccount: friend.account,
                    owedMinor: shares[pid] ?? 0,
                    isCurrentUser: false
                )
            )
        }

        let result = try await manager.createSplitPaidByCurrentUser(
            userID: userID,
            title: title,
            mode: .equal,
            total: Money(amountMinor: totalMinor, currency: currency),
            paymentAccount: paymentAccount,
            participants: participants,
            occurredAt: occurredAt,
            dueDate: dueDate,
            into: store
        )
        lastShareText = SplitBillShareFormatter.formatGroupSummary(result.group, locale: .idID)
        let accounts = await store.allAccounts()
        let entries = await store.allEntries()
        await refresh(accounts: accounts, entries: entries)
        return result
    }

    /// Creates a friend-paid split bill recording only the current user's share as `EXPENSE` + `LIABILITY:payable`.
    @discardableResult
    public func createSplitPaidByFriend(
        title: String,
        totalMinor: Int64? = nil,
        myShareMinor: Int64,
        friendName: String,
        friendContactHandle: String? = nil,
        myExpenseAccount: AccountDTO,
        payableAccount: AccountDTO,
        occurredAt: Date = Date(),
        dueDate: Date? = nil,
        into store: LocalFirstLedgerStore
    ) async throws -> (group: SplitBillGroupDTO, entry: PostedJournalEntry) {
        lastErrorMessage = nil
        let totalMoney = totalMinor.map { Money(amountMinor: $0, currency: currency) }
        let result = try await manager.createSplitPaidByFriend(
            userID: userID,
            title: title,
            mode: .exact,
            total: totalMoney,
            myShare: Money(amountMinor: myShareMinor, currency: currency),
            friendDisplayName: friendName,
            friendContactHandle: friendContactHandle,
            myExpenseAccount: myExpenseAccount,
            payableAccount: payableAccount,
            occurredAt: occurredAt,
            dueDate: dueDate,
            into: store
        )
        lastShareText = SplitBillShareFormatter.formatGroupSummary(result.group, locale: .idID)
        let accounts = await store.allAccounts()
        let entries = await store.allEntries()
        await refresh(accounts: accounts, entries: entries)
        return result
    }

    /// Records a partial or full repayment against an open participant share (zero expense double-counting).
    @discardableResult
    public func settleShare(
        groupID: UUID,
        participantID: UUID,
        amountMinor: Int64,
        settlementAccount: AccountDTO,
        counterpartyAccount: AccountDTO,
        at date: Date = Date(),
        into store: LocalFirstLedgerStore
    ) async throws -> (group: SplitBillGroupDTO, entry: PostedJournalEntry) {
        lastErrorMessage = nil
        let result = try await manager.settleShare(
            groupID: groupID,
            participantID: participantID,
            amountMinor: amountMinor,
            settlementAccount: settlementAccount,
            counterpartyAccount: counterpartyAccount,
            at: date,
            into: store
        )
        lastShareText = SplitBillShareFormatter.formatGroupSummary(result.group, locale: .idID)
        let accounts = await store.allAccounts()
        let entries = await store.allEntries()
        await refresh(accounts: accounts, entries: entries)
        return result
    }

    /// Produces sanitized WhatsApp-ready share text for a split bill group.
    public func formattedShareText(for group: SplitBillGroupDTO, locale: BudgelyLocaleMode = .idID) -> String {
        let shareLocale: ShareLocale = locale == .idID ? .idID : .enUS
        let text = SplitBillShareFormatter.formatGroupSummary(group, locale: shareLocale)
        lastShareText = text
        return text
    }

    /// Produces a gentle repayment reminder for a contact debt summary.
    public func formattedDebtReminder(for summary: ContactDebtSummary, locale: BudgelyLocaleMode = .idID) -> String {
        let shareLocale: ShareLocale = locale == .idID ? .idID : .enUS
        return SplitBillShareFormatter.formatDebtReminder(summary: summary, locale: shareLocale)
    }

    private func notifyStateChanged() {
        stateVersion += 1
        onStateChanged?()
    }
}
