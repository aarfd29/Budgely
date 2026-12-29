import Foundation

// MARK: - Auto-Capture Contracts

/// App Store–compliant ingestion channel feeding Budgely's Staging Review Queue.
public enum CaptureChannel: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case ocrReceipt
    case ocrShareExtension
    case voiceNLP
    case chatNLP
    case appleShortcut
    case csvImport
    case ofxImport
    case pdfImport
}

/// High-level accounting intent inferred from OCR, Voice/Chat NLP, Shortcuts, or statements.
public enum CaptureIntentKind: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case expense
    case income
    case transfer
}

/// Review lifecycle state for a staged transaction draft before posting to the ledger.
public enum StagingDraftStatus: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case pendingReview
    case possibleDuplicate
    case confirmed
    case dismissed
}

/// Individual line item extracted from a receipt scan for optional itemized Split Bill flows.
public struct CapturedReceiptLineItem: Sendable, Equatable, Hashable, Codable, Identifiable {
    public let id: UUID
    public let name: String
    public let quantity: Decimal
    public let unitPriceMinor: Int64
    public let lineTotalMinor: Int64

    public init(
        id: UUID = UUIDv7.generate(),
        name: String,
        quantity: Decimal = 1,
        unitPriceMinor: Int64,
        lineTotalMinor: Int64
    ) {
        self.id = id
        self.name = name
        self.quantity = quantity
        self.unitPriceMinor = unitPriceMinor
        self.lineTotalMinor = lineTotalMinor
    }
}

/// Normalized transaction draft staged for user review and deduplication before ACID posting.
///
/// Raw source text MUST have sensitive payment credentials (PAN, CVV, OTP) redacted
/// into `redactedSnippet` before persistence or logging.
public struct CapturedTransactionDraft: Sendable, Equatable, Hashable, Codable, Identifiable {
    public let id: UUID
    public let userID: UUID
    public let amountMinor: Int64
    public let currency: Currency
    public let intentKind: CaptureIntentKind
    public let suggestedSourceAccountID: UUID?
    public let suggestedDestinationAccountID: UUID?
    public let suggestedCategoryAccountID: UUID?
    public let sourceAccountHint: String?
    public let destinationAccountHint: String?
    public let categoryHint: String?
    public let merchant: String
    public let note: String
    public let occurredAt: Date
    public let lineItems: [CapturedReceiptLineItem]
    public let subtotalMinor: Int64?
    public let taxMinor: Int64?
    public let serviceChargeMinor: Int64?
    public let discountMinor: Int64?
    /// Confidence score in basis points (`0...10_000`).
    public let confidenceBps: Int
    public let channel: CaptureChannel
    public let redactedSnippet: String
    public let externalFingerprint: String
    public let status: StagingDraftStatus
    public let duplicateOfEntryID: UUID?
    public let duplicateOfDraftID: UUID?
    public let createdAt: Date

    public init(
        id: UUID = UUIDv7.generate(),
        userID: UUID,
        amountMinor: Int64,
        currency: Currency,
        intentKind: CaptureIntentKind,
        suggestedSourceAccountID: UUID? = nil,
        suggestedDestinationAccountID: UUID? = nil,
        suggestedCategoryAccountID: UUID? = nil,
        sourceAccountHint: String? = nil,
        destinationAccountHint: String? = nil,
        categoryHint: String? = nil,
        merchant: String,
        note: String = "",
        occurredAt: Date = Date(),
        lineItems: [CapturedReceiptLineItem] = [],
        subtotalMinor: Int64? = nil,
        taxMinor: Int64? = nil,
        serviceChargeMinor: Int64? = nil,
        discountMinor: Int64? = nil,
        confidenceBps: Int = 10_000,
        channel: CaptureChannel,
        redactedSnippet: String = "",
        externalFingerprint: String,
        status: StagingDraftStatus = .pendingReview,
        duplicateOfEntryID: UUID? = nil,
        duplicateOfDraftID: UUID? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.userID = userID
        self.amountMinor = amountMinor
        self.currency = currency
        self.intentKind = intentKind
        self.suggestedSourceAccountID = suggestedSourceAccountID
        self.suggestedDestinationAccountID = suggestedDestinationAccountID
        self.suggestedCategoryAccountID = suggestedCategoryAccountID
        self.sourceAccountHint = sourceAccountHint
        self.destinationAccountHint = destinationAccountHint
        self.categoryHint = categoryHint
        self.merchant = merchant
        self.note = note
        self.occurredAt = occurredAt
        self.lineItems = lineItems
        self.subtotalMinor = subtotalMinor
        self.taxMinor = taxMinor
        self.serviceChargeMinor = serviceChargeMinor
        self.discountMinor = discountMinor
        self.confidenceBps = confidenceBps
        self.channel = channel
        self.redactedSnippet = redactedSnippet
        self.externalFingerprint = externalFingerprint
        self.status = status
        self.duplicateOfEntryID = duplicateOfEntryID
        self.duplicateOfDraftID = duplicateOfDraftID
        self.createdAt = createdAt
    }

    /// Returns `true` when parser confidence falls below `75.00%` (`7_500` bps).
    public var isLowConfidence: Bool {
        confidenceBps < 7_500
    }

    /// Maps the capture channel to the canonical ledger `EntrySource`.
    public var entrySource: EntrySource {
        switch channel {
        case .ocrReceipt, .ocrShareExtension:
            return .ocr
        case .voiceNLP:
            return .voice
        case .chatNLP:
            return .chat
        case .appleShortcut:
            return .shortcut
        case .csvImport, .ofxImport, .pdfImport:
            return .import
        }
    }
}

/// Regex extraction template for bank and e-wallet alerts supplied via Apple Shortcuts.
public struct BankAlertTemplate: Sendable, Equatable, Hashable, Codable, Identifiable {
    public let id: String
    public let institutionName: String
    public let institutionCode: String
    /// `"bank"` or `"ewallet"`.
    public let channelType: String
    public let intentKind: CaptureIntentKind
    public let regexPattern: String
    public let amountGroup: Int
    public let merchantGroup: Int?
    public let counterpartyAccountGroup: Int?
    public let currencyCode: String
    public let sampleAlert: String

    public init(
        id: String,
        institutionName: String,
        institutionCode: String,
        channelType: String,
        intentKind: CaptureIntentKind,
        regexPattern: String,
        amountGroup: Int,
        merchantGroup: Int? = nil,
        counterpartyAccountGroup: Int? = nil,
        currencyCode: String = "IDR",
        sampleAlert: String
    ) {
        self.id = id
        self.institutionName = institutionName
        self.institutionCode = institutionCode
        self.channelType = channelType
        self.intentKind = intentKind
        self.regexPattern = regexPattern
        self.amountGroup = amountGroup
        self.merchantGroup = merchantGroup
        self.counterpartyAccountGroup = counterpartyAccountGroup
        self.currencyCode = currencyCode
        self.sampleAlert = sampleAlert
    }
}

/// Column-mapping preset for importing CSV bank and e-wallet account statements.
public struct StatementColumnMapping: Sendable, Equatable, Hashable, Codable, Identifiable {
    public let id: String
    public let institutionName: String
    public let dateColumn: String
    public let descriptionColumn: String
    public let amountColumn: String?
    public let debitColumn: String?
    public let creditColumn: String?
    public let currencyCode: String
    public let dateFormat: String
    public let timezoneIdentifier: String
    public let decimalSeparator: String
    public let groupingSeparator: String

    public init(
        id: String,
        institutionName: String,
        dateColumn: String,
        descriptionColumn: String,
        amountColumn: String? = nil,
        debitColumn: String? = nil,
        creditColumn: String? = nil,
        currencyCode: String = "IDR",
        dateFormat: String,
        timezoneIdentifier: String = "Asia/Jakarta",
        decimalSeparator: String = ",",
        groupingSeparator: String = "."
    ) {
        self.id = id
        self.institutionName = institutionName
        self.dateColumn = dateColumn
        self.descriptionColumn = descriptionColumn
        self.amountColumn = amountColumn
        self.debitColumn = debitColumn
        self.creditColumn = creditColumn
        self.currencyCode = currencyCode
        self.dateFormat = dateFormat
        self.timezoneIdentifier = timezoneIdentifier
        self.decimalSeparator = decimalSeparator
        self.groupingSeparator = groupingSeparator
    }
}

/// Versioned catalog bundling Shortcut alert regex templates and CSV statement presets.
public struct BankAlertTemplateCatalog: Sendable, Equatable, Codable {
    public let version: String
    public let templates: [BankAlertTemplate]
    public let csvPresets: [StatementColumnMapping]

    public init(
        version: String,
        templates: [BankAlertTemplate],
        csvPresets: [StatementColumnMapping]
    ) {
        self.version = version
        self.templates = templates
        self.csvPresets = csvPresets
    }
}

/// Typed errors emitted by OCR, NLP, Shortcut intent, statement import, and staging queue flows.
public enum CaptureError: Error, Sendable, Equatable {
    case emptyInput
    case unparseableAmount
    case invalidAmount
    case unsupportedFormat(String)
    case templateMatchFailed
    case permissionDenied(String)
    case draftNotFound(UUID)
    case draftAlreadyProcessed(UUID)
    case missingAccount(String)
    case missingCategory
    case ledgerError(LedgerError)
    case arithmeticOverflow
}

// MARK: - Collaboration Contracts (Split Bill & Utang-Piutang)

/// Supported allocation strategy for splitting a shared bill across participants.
public enum SplitMode: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case equal
    case exact
    case percent
    case itemized
}

/// Individual participant obligation inside a split bill group.
public struct SplitParticipantDTO: Sendable, Equatable, Hashable, Codable, Identifiable {
    public let id: UUID
    public let displayName: String
    public let contactHandle: String?
    public let linkedAccountID: UUID
    public let owedMinor: Int64
    public let settledMinor: Int64
    public let isCurrentUser: Bool

    public init(
        id: UUID = UUIDv7.generate(),
        displayName: String,
        contactHandle: String? = nil,
        linkedAccountID: UUID,
        owedMinor: Int64,
        settledMinor: Int64 = 0,
        isCurrentUser: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.contactHandle = contactHandle
        self.linkedAccountID = linkedAccountID
        self.owedMinor = owedMinor
        self.settledMinor = settledMinor
        self.isCurrentUser = isCurrentUser
    }

    /// Unsettled remainder in minor units clamped cleanly at zero with overflow protection.
    public var remainingMinor: Int64 {
        let (difference, overflow) = owedMinor.subtractingReportingOverflow(settledMinor)
        if overflow {
            return owedMinor > 0 ? Int64.max : 0
        }
        return max(0, difference)
    }

    /// Returns `true` when this participant owes zero remaining minor units.
    public var isSettled: Bool {
        remainingMinor == 0
    }
}

/// Shared bill group linked directly to its originating double-entry journal entry.
public struct SplitBillGroupDTO: Sendable, Equatable, Hashable, Codable, Identifiable {
    public let id: UUID
    public let userID: UUID
    public let title: String
    public let currency: Currency
    public let mode: SplitMode
    public let totalMinor: Int64
    public let paidByCurrentUser: Bool
    public let payerDisplayName: String
    public let linkedJournalEntryID: UUID
    public let occurredAt: Date
    public let dueDate: Date?
    public let participants: [SplitParticipantDTO]

    public init(
        id: UUID = UUIDv7.generate(),
        userID: UUID,
        title: String,
        currency: Currency,
        mode: SplitMode,
        totalMinor: Int64,
        paidByCurrentUser: Bool,
        payerDisplayName: String,
        linkedJournalEntryID: UUID,
        occurredAt: Date = Date(),
        dueDate: Date? = nil,
        participants: [SplitParticipantDTO]
    ) {
        self.id = id
        self.userID = userID
        self.title = title
        self.currency = currency
        self.mode = mode
        self.totalMinor = totalMinor
        self.paidByCurrentUser = paidByCurrentUser
        self.payerDisplayName = payerDisplayName
        self.linkedJournalEntryID = linkedJournalEntryID
        self.occurredAt = occurredAt
        self.dueDate = dueDate
        self.participants = participants
    }

    /// Returns `true` when every non-current-user participant share is fully settled.
    public var isSettled: Bool {
        participants.allSatisfy { $0.isCurrentUser || $0.isSettled }
    }

    /// Aggregate remaining minor units owed across all non-current-user participants.
    public var outstandingMinor: Int64 {
        var total: Int64 = 0
        for participant in participants where !participant.isCurrentUser {
            let (next, overflow) = total.addingReportingOverflow(participant.remainingMinor)
            if overflow {
                return Int64.max
            }
            total = next
        }
        return total
    }
}

/// Direction of an open Utang-Piutang balance relative to the current user.
public enum DebtDirection: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case receivable
    case payable
}

/// Aggregated Utang-Piutang summary per counterparty contact account.
public struct ContactDebtSummary: Sendable, Equatable, Hashable, Codable, Identifiable {
    public let id: UUID
    public let displayName: String
    public let contactHandle: String?
    public let accountID: UUID
    public let direction: DebtDirection
    public let currency: Currency
    public let balanceMinor: Int64
    public let earliestDueDate: Date?
    public let openGroupCount: Int

    public init(
        id: UUID? = nil,
        displayName: String,
        contactHandle: String? = nil,
        accountID: UUID,
        direction: DebtDirection,
        currency: Currency,
        balanceMinor: Int64,
        earliestDueDate: Date? = nil,
        openGroupCount: Int
    ) {
        self.id = id ?? accountID
        self.displayName = displayName
        self.contactHandle = contactHandle
        self.accountID = accountID
        self.direction = direction
        self.currency = currency
        self.balanceMinor = balanceMinor
        self.earliestDueDate = earliestDueDate
        self.openGroupCount = openGroupCount
    }
}

/// Maps an OCR receipt line item to the subset of participants sharing that item.
public struct ItemizedAssignment: Sendable, Equatable, Hashable, Codable {
    public let lineItemID: UUID
    public let participantIDs: [UUID]

    public init(lineItemID: UUID, participantIDs: [UUID]) {
        self.lineItemID = lineItemID
        self.participantIDs = participantIDs
    }
}

/// Typed errors emitted by Split Bill allocation and Utang-Piutang settlement flows.
public enum CollabError: Error, Sendable, Equatable {
    case emptyParticipants
    case invalidTotalAmount
    case invalidParticipantShare(String)
    case invalidPercentageSum(Decimal)
    case unassignedLineItem(UUID)
    case missingParticipant(UUID)
    case groupNotFound(UUID)
    case settlementExceedsOutstanding(requestedMinor: Int64, remainingMinor: Int64)
    case nonPositiveSettlement
    case currencyMismatch(expected: String, actual: String)
    case ownershipMismatch
    case arithmeticOverflow
    case ledgerError(LedgerError)
}
