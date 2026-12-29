import Foundation
import CoreContracts
import BudgelyLedger
import BudgelyPersistence

/// Input descriptor pairing a split participant with their authoritative ledger account and exact share.
public struct SplitParticipantInput: Sendable, Equatable, Hashable {
    public let id: UUID
    public let displayName: String
    public let contactHandle: String?
    public let linkedAccount: AccountDTO
    public let owedMinor: Int64
    public let isCurrentUser: Bool

    public init(
        id: UUID = UUIDv7.generate(),
        displayName: String,
        contactHandle: String? = nil,
        linkedAccount: AccountDTO,
        owedMinor: Int64,
        isCurrentUser: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.contactHandle = contactHandle
        self.linkedAccount = linkedAccount
        self.owedMinor = owedMinor
        self.isCurrentUser = isCurrentUser
    }
}

/// Thread-safe, actor-isolated coordinator managing Split Bill groups and Utang-Piutang settlements.
///
/// Every financial posting flows exclusively through `JournalBuilders` and `LocalFirstLedgerStore`
/// so double-entry invariants, offline-first sync outbox entries, and zero double-counting hold.
public actor SplitBillManager {
    private struct SettlementReservationKey: Hashable, Sendable {
        let groupID: UUID
        let participantID: UUID
    }

    private var groupsByID: [UUID: SplitBillGroupDTO] = [:]
    private var groupOrder: [UUID] = []
    private var inFlightSettlements: [SettlementReservationKey: Int64] = [:]
    private var appliedSettlementEntryIDs: Set<UUID> = []
    private var appliedSettlementsByIdempotencyKey: [UUID: (groupID: UUID, participantID: UUID, entry: PostedJournalEntry)] = [:]

    public init(initialGroups: [SplitBillGroupDTO] = []) {
        for group in initialGroups where groupsByID[group.id] == nil {
            groupsByID[group.id] = group
            groupOrder.append(group.id)
        }
    }

    // MARK: - Queries

    public func allGroups() -> [SplitBillGroupDTO] {
        groupOrder.compactMap { groupsByID[$0] }
    }

    public func group(id: UUID) -> SplitBillGroupDTO? {
        groupsByID[id]
    }

    public func openGroups() -> [SplitBillGroupDTO] {
        groupOrder.compactMap { id in
            guard let group = groupsByID[id], !group.isSettled else { return nil }
            return group
        }
    }

    // MARK: - Split Creation

    /// Records a split bill paid by the current user.
    ///
    /// Routes strictly through `JournalBuilders.splitBillExact(...)` + `LocalFirstLedgerStore`:
    /// - Current user's share debits `EXPENSE:*`
    /// - Each friend's share debits `ASSET:receivable`
    /// - Full total credits `paymentAccount` (`ASSET:*` or `LIABILITY:*` such as credit card)
    public func createSplitPaidByCurrentUser(
        id: UUID = UUIDv7.generate(),
        userID: UUID,
        title: String,
        mode: SplitMode,
        total: Money,
        payerDisplayName: String = "Saya",
        paymentAccount: AccountDTO,
        participants: [SplitParticipantInput],
        occurredAt: Date = Date(),
        dueDate: Date? = nil,
        memo: String? = nil,
        idempotencyKey: UUID = UUIDv7.generate(),
        into store: LocalFirstLedgerStore
    ) async throws -> (group: SplitBillGroupDTO, entry: PostedJournalEntry) {
        guard total.amountMinor > 0 else {
            throw CollabError.invalidTotalAmount
        }
        guard !participants.isEmpty else {
            throw CollabError.emptyParticipants
        }
        guard paymentAccount.userID == userID else {
            throw CollabError.ownershipMismatch
        }
        guard paymentAccount.currency == total.currency else {
            throw CollabError.currencyMismatch(
                expected: total.currency.code,
                actual: paymentAccount.currency.code
            )
        }
        guard paymentAccount.type == .asset || paymentAccount.type == .liability else {
            throw CollabError.ledgerError(
                .invalidAccountType(expected: .asset, actual: paymentAccount.type)
            )
        }

        var seenParticipantIDs = Set<UUID>()
        seenParticipantIDs.reserveCapacity(participants.count)

        var myExpenseAccountID: UUID?
        var myShare: Money?
        var friendShares: [SplitAmountShare] = []
        var participantDTOs: [SplitParticipantDTO] = []
        participantDTOs.reserveCapacity(participants.count)

        var runningSum: Int64 = 0
        for input in participants {
            guard seenParticipantIDs.insert(input.id).inserted else {
                throw CollabError.invalidParticipantShare("Duplicate participant ID: \(input.id)")
            }
            guard input.linkedAccount.userID == userID else {
                throw CollabError.ownershipMismatch
            }
            guard input.linkedAccount.currency == total.currency else {
                throw CollabError.currencyMismatch(
                    expected: total.currency.code,
                    actual: input.linkedAccount.currency.code
                )
            }
            guard input.owedMinor >= 0 else {
                throw CollabError.invalidParticipantShare("Participant share must be non-negative.")
            }

            let (nextSum, overflow) = runningSum.addingReportingOverflow(input.owedMinor)
            guard !overflow else {
                throw CollabError.arithmeticOverflow
            }
            runningSum = nextSum

            if input.isCurrentUser {
                guard myExpenseAccountID == nil else {
                    throw CollabError.invalidParticipantShare(
                        "At most one participant can be marked as current user."
                    )
                }
                guard input.linkedAccount.type == .expense else {
                    throw CollabError.ledgerError(
                        .invalidAccountType(expected: .expense, actual: input.linkedAccount.type)
                    )
                }
                myExpenseAccountID = input.linkedAccount.id
                myShare = Money(amountMinor: input.owedMinor, currency: total.currency)
                participantDTOs.append(
                    SplitParticipantDTO(
                        id: input.id,
                        displayName: input.displayName,
                        contactHandle: input.contactHandle,
                        linkedAccountID: input.linkedAccount.id,
                        owedMinor: input.owedMinor,
                        settledMinor: input.owedMinor,
                        isCurrentUser: true
                    )
                )
            } else {
                guard input.linkedAccount.type == .asset else {
                    throw CollabError.ledgerError(
                        .invalidAccountType(expected: .asset, actual: input.linkedAccount.type)
                    )
                }
                guard input.linkedAccount.subtype == .receivable else {
                    throw CollabError.ledgerError(
                        .invalidSplitSpecification(
                            "Expected receivable subtype for participant \(input.displayName)."
                        )
                    )
                }
                friendShares.append(
                    SplitAmountShare(
                        receivableAccountID: input.linkedAccount.id,
                        amount: Money(amountMinor: input.owedMinor, currency: total.currency)
                    )
                )
                participantDTOs.append(
                    SplitParticipantDTO(
                        id: input.id,
                        displayName: input.displayName,
                        contactHandle: input.contactHandle,
                        linkedAccountID: input.linkedAccount.id,
                        owedMinor: input.owedMinor,
                        settledMinor: 0,
                        isCurrentUser: false
                    )
                )
            }
        }

        guard !friendShares.isEmpty else {
            throw CollabError.emptyParticipants
        }
        guard runningSum == total.amountMinor else {
            throw CollabError.invalidParticipantShare(
                "Split shares sum (\(runningSum)) must equal total (\(total.amountMinor))."
            )
        }

        let draft: JournalDraft
        do {
            draft = try JournalBuilders.splitBillExact(
                userID: userID,
                idempotencyKey: idempotencyKey,
                occurredAt: occurredAt,
                memo: memo ?? "Split bill: \(title)",
                paymentAccountID: paymentAccount.id,
                myExpenseAccountID: myExpenseAccountID,
                myShare: myShare,
                participantShares: friendShares,
                total: total
            )
        } catch let ledgerError as LedgerError {
            throw CollabError.ledgerError(ledgerError)
        }

        let entry: PostedJournalEntry
        do {
            entry = try await store.post(draft)
        } catch let ledgerError as LedgerError {
            throw CollabError.ledgerError(ledgerError)
        }

        let group = SplitBillGroupDTO(
            id: id,
            userID: userID,
            title: title,
            currency: total.currency,
            mode: mode,
            totalMinor: total.amountMinor,
            paidByCurrentUser: true,
            payerDisplayName: payerDisplayName,
            linkedJournalEntryID: entry.id,
            occurredAt: occurredAt,
            dueDate: dueDate,
            participants: participantDTOs
        )
        storeGroup(group)
        return (group, entry)
    }

    /// Records the current user's share of a shared bill paid by a friend (Utang).
    ///
    /// Note: `JournalBuilders` models an expense paid on credit via
    /// `JournalBuilders.expense(expenseAccountID:paymentAccountID:amount:)`, debiting
    /// `EXPENSE:*` for only `myShare` and crediting `LIABILITY:payable:<Friend>`.
    public func createSplitPaidByFriend(
        id: UUID = UUIDv7.generate(),
        userID: UUID,
        title: String,
        mode: SplitMode,
        total: Money? = nil,
        myShare: Money,
        currentUserDisplayName: String = "Saya",
        currentUserParticipantID: UUID = UUIDv7.generate(),
        friendDisplayName: String,
        friendContactHandle: String? = nil,
        friendParticipantID: UUID = UUIDv7.generate(),
        myExpenseAccount: AccountDTO,
        payableAccount: AccountDTO,
        occurredAt: Date = Date(),
        dueDate: Date? = nil,
        memo: String? = nil,
        idempotencyKey: UUID = UUIDv7.generate(),
        into store: LocalFirstLedgerStore
    ) async throws -> (group: SplitBillGroupDTO, entry: PostedJournalEntry) {
        guard myShare.amountMinor > 0 else {
            throw CollabError.invalidTotalAmount
        }
        guard currentUserParticipantID != friendParticipantID else {
            throw CollabError.invalidParticipantShare("Current user and friend participant IDs must differ.")
        }

        let billTotal = total ?? myShare
        guard billTotal.currency == myShare.currency else {
            throw CollabError.currencyMismatch(
                expected: billTotal.currency.code,
                actual: myShare.currency.code
            )
        }
        guard billTotal.amountMinor >= myShare.amountMinor else {
            throw CollabError.invalidParticipantShare(
                "Current user share (\(myShare.amountMinor)) cannot exceed bill total (\(billTotal.amountMinor))."
            )
        }

        guard myExpenseAccount.userID == userID, payableAccount.userID == userID else {
            throw CollabError.ownershipMismatch
        }
        guard myExpenseAccount.currency == myShare.currency else {
            throw CollabError.currencyMismatch(
                expected: myShare.currency.code,
                actual: myExpenseAccount.currency.code
            )
        }
        guard payableAccount.currency == myShare.currency else {
            throw CollabError.currencyMismatch(
                expected: myShare.currency.code,
                actual: payableAccount.currency.code
            )
        }
        guard myExpenseAccount.type == .expense else {
            throw CollabError.ledgerError(
                .invalidAccountType(expected: .expense, actual: myExpenseAccount.type)
            )
        }
        guard payableAccount.type == .liability else {
            throw CollabError.ledgerError(
                .invalidAccountType(expected: .liability, actual: payableAccount.type)
            )
        }
        guard payableAccount.subtype == .payable else {
            throw CollabError.ledgerError(
                .invalidSplitSpecification("Expected payable subtype for friend-paid split bill.")
            )
        }

        let draft: JournalDraft
        do {
            draft = try JournalBuilders.expense(
                userID: userID,
                idempotencyKey: idempotencyKey,
                occurredAt: occurredAt,
                memo: memo ?? "Split bill (dibayar \(friendDisplayName)): \(title)",
                source: .split,
                expenseAccountID: myExpenseAccount.id,
                paymentAccountID: payableAccount.id,
                amount: myShare
            )
        } catch let ledgerError as LedgerError {
            throw CollabError.ledgerError(ledgerError)
        }

        let entry: PostedJournalEntry
        do {
            entry = try await store.post(draft)
        } catch let ledgerError as LedgerError {
            throw CollabError.ledgerError(ledgerError)
        }

        // The non-current-user participant carries the payable obligation so
        // `SplitBillGroupDTO.outstandingMinor` and `isSettled` reflect the remaining Utang.
        let participantDTOs = [
            SplitParticipantDTO(
                id: currentUserParticipantID,
                displayName: currentUserDisplayName,
                contactHandle: nil,
                linkedAccountID: myExpenseAccount.id,
                owedMinor: myShare.amountMinor,
                settledMinor: myShare.amountMinor,
                isCurrentUser: true
            ),
            SplitParticipantDTO(
                id: friendParticipantID,
                displayName: friendDisplayName,
                contactHandle: friendContactHandle,
                linkedAccountID: payableAccount.id,
                owedMinor: myShare.amountMinor,
                settledMinor: 0,
                isCurrentUser: false
            ),
        ]

        let group = SplitBillGroupDTO(
            id: id,
            userID: userID,
            title: title,
            currency: myShare.currency,
            mode: mode,
            totalMinor: billTotal.amountMinor,
            paidByCurrentUser: false,
            payerDisplayName: friendDisplayName,
            linkedJournalEntryID: entry.id,
            occurredAt: occurredAt,
            dueDate: dueDate,
            participants: participantDTOs
        )
        storeGroup(group)
        return (group, entry)
    }

    // MARK: - Settlements (Utang & Piutang)

    /// Records a partial or full repayment against an open split participant share.
    ///
    /// Routes through `JournalBuilders.settleReceivable(...)` when `paidByCurrentUser == true`
    /// or `JournalBuilders.settlePayable(...)` when `paidByCurrentUser == false` — never touching
    /// expense accounts (zero double-counted expenses).
    public func settleShare(
        groupID: UUID,
        participantID: UUID,
        amountMinor: Int64,
        settlementAccount: AccountDTO,
        counterpartyAccount: AccountDTO,
        at date: Date = Date(),
        idempotencyKey: UUID = UUIDv7.generate(),
        memo: String? = nil,
        into store: LocalFirstLedgerStore
    ) async throws -> (group: SplitBillGroupDTO, entry: PostedJournalEntry) {
        guard amountMinor > 0 else {
            throw CollabError.nonPositiveSettlement
        }
        // True idempotency: replaying a committed settlement key returns the original result
        // even when remainingMinor is now zero.
        if let existing = appliedSettlementsByIdempotencyKey[idempotencyKey] {
            guard existing.groupID == groupID, existing.participantID == participantID else {
                throw CollabError.ledgerError(.idempotencyConflict(idempotencyKey))
            }
            guard let currentGroup = groupsByID[groupID] else {
                throw CollabError.groupNotFound(groupID)
            }
            return (currentGroup, existing.entry)
        }

        guard let initialGroup = groupsByID[groupID] else {
            throw CollabError.groupNotFound(groupID)
        }
        guard let participant = initialGroup.participants.first(where: { $0.id == participantID }) else {
            throw CollabError.missingParticipant(participantID)
        }
        guard !participant.isCurrentUser else {
            throw CollabError.invalidParticipantShare("Cannot settle the current user's own expense share.")
        }
        guard settlementAccount.userID == initialGroup.userID,
              counterpartyAccount.userID == initialGroup.userID else {
            throw CollabError.ownershipMismatch
        }
        guard settlementAccount.currency == initialGroup.currency else {
            throw CollabError.currencyMismatch(
                expected: initialGroup.currency.code,
                actual: settlementAccount.currency.code
            )
        }
        guard counterpartyAccount.currency == initialGroup.currency else {
            throw CollabError.currencyMismatch(
                expected: initialGroup.currency.code,
                actual: counterpartyAccount.currency.code
            )
        }
        guard counterpartyAccount.id == participant.linkedAccountID else {
            throw CollabError.invalidParticipantShare(
                "Counterparty account \(counterpartyAccount.id) does not match participant linked account \(participant.linkedAccountID)."
            )
        }

        // Synchronously reserve against re-entrant concurrent settlements on the same share.
        let reservationKey = SettlementReservationKey(groupID: groupID, participantID: participantID)
        let reserved = inFlightSettlements[reservationKey] ?? 0
        let effectiveRemaining = max(0, participant.remainingMinor - reserved)
        guard amountMinor <= effectiveRemaining else {
            throw CollabError.settlementExceedsOutstanding(
                requestedMinor: amountMinor,
                remainingMinor: effectiveRemaining
            )
        }

        let (nextReserved, reserveOverflow) = reserved.addingReportingOverflow(amountMinor)
        guard !reserveOverflow else {
            throw CollabError.arithmeticOverflow
        }
        inFlightSettlements[reservationKey] = nextReserved
        defer {
            let remainingReserved = (inFlightSettlements[reservationKey] ?? 0) - amountMinor
            inFlightSettlements[reservationKey] = remainingReserved > 0 ? remainingReserved : nil
        }

        let amount = Money(amountMinor: amountMinor, currency: initialGroup.currency)
        let draft: JournalDraft
        do {
            if initialGroup.paidByCurrentUser {
                draft = try JournalBuilders.settleReceivable(
                    userID: initialGroup.userID,
                    idempotencyKey: idempotencyKey,
                    occurredAt: date,
                    memo: memo ?? "Pelunasan piutang \(participant.displayName): \(initialGroup.title)",
                    source: .split,
                    intoAccount: settlementAccount,
                    receivableAccount: counterpartyAccount,
                    amount: amount
                )
            } else {
                draft = try JournalBuilders.settlePayable(
                    userID: initialGroup.userID,
                    idempotencyKey: idempotencyKey,
                    occurredAt: date,
                    memo: memo ?? "Pelunasan utang \(participant.displayName): \(initialGroup.title)",
                    source: .split,
                    payableAccount: counterpartyAccount,
                    fromAccount: settlementAccount,
                    amount: amount
                )
            }
        } catch let ledgerError as LedgerError {
            throw CollabError.ledgerError(ledgerError)
        }

        let entry: PostedJournalEntry
        do {
            entry = try await store.post(draft)
        } catch let ledgerError as LedgerError {
            throw CollabError.ledgerError(ledgerError)
        }

        guard let latestGroup = groupsByID[groupID] else {
            throw CollabError.groupNotFound(groupID)
        }

        // Prevent double-counting `settledMinor` when replaying the same idempotency key.
        if appliedSettlementEntryIDs.contains(entry.id) {
            return (latestGroup, entry)
        }
        appliedSettlementEntryIDs.insert(entry.id)
        appliedSettlementsByIdempotencyKey[idempotencyKey] = (groupID: groupID, participantID: participantID, entry: entry)

        var updatedParticipants = latestGroup.participants
        guard let latestIndex = updatedParticipants.firstIndex(where: { $0.id == participantID }) else {
            throw CollabError.missingParticipant(participantID)
        }
        let latestParticipant = updatedParticipants[latestIndex]
        let (newSettledMinor, settledOverflow) = latestParticipant.settledMinor.addingReportingOverflow(amountMinor)
        guard !settledOverflow else {
            throw CollabError.arithmeticOverflow
        }

        updatedParticipants[latestIndex] = SplitParticipantDTO(
            id: latestParticipant.id,
            displayName: latestParticipant.displayName,
            contactHandle: latestParticipant.contactHandle,
            linkedAccountID: latestParticipant.linkedAccountID,
            owedMinor: latestParticipant.owedMinor,
            settledMinor: newSettledMinor,
            isCurrentUser: latestParticipant.isCurrentUser
        )

        let updatedGroup = SplitBillGroupDTO(
            id: latestGroup.id,
            userID: latestGroup.userID,
            title: latestGroup.title,
            currency: latestGroup.currency,
            mode: latestGroup.mode,
            totalMinor: latestGroup.totalMinor,
            paidByCurrentUser: latestGroup.paidByCurrentUser,
            payerDisplayName: latestGroup.payerDisplayName,
            linkedJournalEntryID: latestGroup.linkedJournalEntryID,
            occurredAt: latestGroup.occurredAt,
            dueDate: latestGroup.dueDate,
            participants: updatedParticipants
        )
        groupsByID[groupID] = updatedGroup
        return (updatedGroup, entry)
    }

    // MARK: - Private Helpers

    private func storeGroup(_ group: SplitBillGroupDTO) {
        if groupsByID[group.id] == nil {
            groupOrder.append(group.id)
        }
        groupsByID[group.id] = group
    }
}
