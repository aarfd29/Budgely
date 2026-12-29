import Foundation
import CoreContracts
import BudgelyLedger

/// Aggregate Utang-Piutang snapshot derived strictly from ledger journal entries.
public struct DebtPositionSummary: Sendable, Equatable, Hashable, Codable {
    public let currency: Currency
    public let totalReceivableMinor: Int64
    public let totalPayableMinor: Int64
    public let netDebtPositionMinor: Int64
    public let contacts: [ContactDebtSummary]

    public init(
        currency: Currency,
        totalReceivableMinor: Int64,
        totalPayableMinor: Int64,
        netDebtPositionMinor: Int64,
        contacts: [ContactDebtSummary]
    ) {
        self.currency = currency
        self.totalReceivableMinor = totalReceivableMinor
        self.totalPayableMinor = totalPayableMinor
        self.netDebtPositionMinor = netDebtPositionMinor
        self.contacts = contacts
    }
}

/// Pure ledger-backed tracker computing live Utang-Piutang balances per contact and overall position.
///
/// Authoritative balances come exclusively from `AccountBalanceCalculator.balance(for:entries:asOf:)`
/// on `.receivable` and `.payable` accounts; split bill groups enrich only due dates, contact handles,
/// and open group counts.
public enum DebtTrackerService: Sendable {
    /// Computes per-contact `ContactDebtSummary` entries for all `.receivable` and `.payable` accounts
    /// denominated in `currency`.
    public static func summaries(
        accounts: [AccountDTO],
        entries: [PostedJournalEntry],
        groups: [SplitBillGroupDTO],
        currency: Currency,
        asOf: Date? = nil,
        includeSettled: Bool = false
    ) throws -> [ContactDebtSummary] {
        let relevantAccounts = accounts.filter { account in
            account.currency == currency
                && ((account.type == .asset && account.subtype == .receivable)
                    || (account.type == .liability && account.subtype == .payable))
        }

        // Index open split metadata keyed by counterparty accountID.
        var openGroupIDsByAccount: [UUID: Set<UUID>] = [:]
        var earliestDueDateByAccount: [UUID: Date] = [:]
        var contactHandleByAccount: [UUID: String] = [:]

        for group in groups where group.currency == currency && !group.isSettled {
            for participant in group.participants where !participant.isCurrentUser && !participant.isSettled {
                let accountID = participant.linkedAccountID
                openGroupIDsByAccount[accountID, default: []].insert(group.id)

                if let dueDate = group.dueDate {
                    if let existing = earliestDueDateByAccount[accountID] {
                        if dueDate < existing {
                            earliestDueDateByAccount[accountID] = dueDate
                        }
                    } else {
                        earliestDueDateByAccount[accountID] = dueDate
                    }
                }

                if contactHandleByAccount[accountID] == nil,
                   let handle = participant.contactHandle?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !handle.isEmpty {
                    contactHandleByAccount[accountID] = handle
                }
            }
        }

        var result: [ContactDebtSummary] = []
        result.reserveCapacity(relevantAccounts.count)

        for account in relevantAccounts {
            let balance = try AccountBalanceCalculator.balance(
                for: account,
                entries: entries,
                asOf: asOf
            )
            if !includeSettled && balance.amountMinor == 0 {
                continue
            }

            let direction: DebtDirection = (account.subtype == .receivable) ? .receivable : .payable
            let summary = ContactDebtSummary(
                displayName: account.name,
                contactHandle: contactHandleByAccount[account.id],
                accountID: account.id,
                direction: direction,
                currency: currency,
                balanceMinor: balance.amountMinor,
                earliestDueDate: earliestDueDateByAccount[account.id],
                openGroupCount: openGroupIDsByAccount[account.id]?.count ?? 0
            )
            result.append(summary)
        }

        return result.sorted { lhs, rhs in
            if lhs.balanceMinor != rhs.balanceMinor {
                return lhs.balanceMinor > rhs.balanceMinor
            }
            switch (lhs.earliestDueDate, rhs.earliestDueDate) {
            case let (lDate?, rDate?) where lDate != rDate:
                return lDate < rDate
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            default:
                break
            }
            if lhs.displayName != rhs.displayName {
                return lhs.displayName < rhs.displayName
            }
            return lhs.accountID.uuidString < rhs.accountID.uuidString
        }
    }

    /// Computes per-contact summaries along with aggregate receivable, payable, and net position totals
    /// (`netDebtPositionMinor = totalReceivableMinor - totalPayableMinor`).
    public static func positionSummary(
        accounts: [AccountDTO],
        entries: [PostedJournalEntry],
        groups: [SplitBillGroupDTO],
        currency: Currency,
        asOf: Date? = nil,
        includeSettled: Bool = false
    ) throws -> DebtPositionSummary {
        let contacts = try summaries(
            accounts: accounts,
            entries: entries,
            groups: groups,
            currency: currency,
            asOf: asOf,
            includeSettled: includeSettled
        )

        var totalReceivableMinor: Int64 = 0
        var totalPayableMinor: Int64 = 0

        for contact in contacts {
            switch contact.direction {
            case .receivable:
                let (next, overflow) = totalReceivableMinor.addingReportingOverflow(contact.balanceMinor)
                guard !overflow else {
                    throw CollabError.arithmeticOverflow
                }
                totalReceivableMinor = next
            case .payable:
                let (next, overflow) = totalPayableMinor.addingReportingOverflow(contact.balanceMinor)
                guard !overflow else {
                    throw CollabError.arithmeticOverflow
                }
                totalPayableMinor = next
            }
        }

        let (netMinor, netOverflow) = totalReceivableMinor.subtractingReportingOverflow(totalPayableMinor)
        guard !netOverflow else {
            throw CollabError.arithmeticOverflow
        }

        return DebtPositionSummary(
            currency: currency,
            totalReceivableMinor: totalReceivableMinor,
            totalPayableMinor: totalPayableMinor,
            netDebtPositionMinor: netMinor,
            contacts: contacts
        )
    }
}
