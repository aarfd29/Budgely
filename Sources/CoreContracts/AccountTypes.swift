import Foundation

/// Top-level double-entry accounting classification.
public enum AccountType: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case asset
    case liability
    case equity
    case income
    case expense

    /// Normal balance side used when computing derived account balances.
    public var normalBalance: EntrySide {
        switch self {
        case .asset, .expense:
            return .debit
        case .liability, .equity, .income:
            return .credit
        }
    }
}

/// Specific Budgely account subtype mapped to a default `AccountType`.
public enum AccountSubtype: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    // Asset subtypes
    case cash
    case bank
    case ewallet
    case savings
    case emergencyFund
    case receivable

    // Liability subtypes
    case creditCard
    case payable

    // Equity subtypes
    case openingBalance
    case adjustment

    // Income subtypes
    case salary
    case bonus
    case investment
    case refund
    case otherIncome

    // Expense subtypes
    case food
    case transport
    case bills
    case shopping
    case health
    case entertainment
    case transferFee
    case otherExpense

    /// Default accounting classification for this subtype.
    public var defaultType: AccountType {
        switch self {
        case .cash, .bank, .ewallet, .savings, .emergencyFund, .receivable:
            return .asset
        case .creditCard, .payable:
            return .liability
        case .openingBalance, .adjustment:
            return .equity
        case .salary, .bonus, .investment, .refund, .otherIncome:
            return .income
        case .food, .transport, .bills, .shopping, .health, .entertainment, .transferFee, .otherExpense:
            return .expense
        }
    }
}

/// Data transfer object representing a ledger account across module boundaries.
public struct AccountDTO: Sendable, Equatable, Hashable, Codable, Identifiable {
    public let id: UUID
    public let userID: UUID
    public let name: String
    public let type: AccountType
    public let subtype: AccountSubtype
    public let institutionCode: String?
    public let currency: Currency
    public let isArchived: Bool
    public let createdAt: Date
    public let updatedAt: Date

    public init(
        id: UUID,
        userID: UUID,
        name: String,
        type: AccountType,
        subtype: AccountSubtype,
        institutionCode: String? = nil,
        currency: Currency,
        isArchived: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.userID = userID
        self.name = name
        self.type = type
        self.subtype = subtype
        self.institutionCode = institutionCode
        self.currency = currency
        self.isArchived = isArchived
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
