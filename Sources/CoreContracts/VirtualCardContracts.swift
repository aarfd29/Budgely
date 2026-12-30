import Foundation

/// Functional classification of a card stored inside Budgely's Virtual Card Vault.
public enum CardKind: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case debit
    case credit
    case ewallet
    case virtual
    case emoney
    case prepaid
}

/// Payment rail or network brand associated with a virtual card display.
public enum CardNetwork: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case visa
    case mastercard
    case gpn
    case jcb
    case amex
    case qris
    case other
}

/// Visual finish preset for rendering a virtual card surface.
public enum CardThemeStyle: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case midnightIndigo
    case oceanBlue
    case emeraldClay
    case obsidianGold
    case crimsonMetal
    case frostedGlass
}

/// Non-sensitive card metadata persisted locally and eligible for RLS-isolated cloud sync.
///
/// Contains strictly masked card identification (`last4` and `expiryMonth`/`expiryYear`).
/// Full card numbers and CVV/CVC values are NEVER permitted on this DTO.
public struct VirtualCardMetadataDTO: Sendable, Equatable, Hashable, Codable, Identifiable {
    public let id: UUID
    public let userID: UUID
    public let linkedAccountID: UUID
    public let displayName: String
    public let issuerName: String
    public let cardholderName: String
    public let cardKind: CardKind
    public let network: CardNetwork
    public let last4: String
    public let expiryMonth: Int
    public let expiryYear: Int
    public let themeStyle: CardThemeStyle
    public let creditLimitMinor: Int64?
    public let billingCycleDay: Int?
    public let isFrozen: Bool
    public let sortOrder: Int
    public let createdAt: Date
    public let updatedAt: Date

    public init(
        id: UUID,
        userID: UUID,
        linkedAccountID: UUID,
        displayName: String,
        issuerName: String,
        cardholderName: String,
        cardKind: CardKind,
        network: CardNetwork,
        last4: String,
        expiryMonth: Int,
        expiryYear: Int,
        themeStyle: CardThemeStyle,
        creditLimitMinor: Int64? = nil,
        billingCycleDay: Int? = nil,
        isFrozen: Bool = false,
        sortOrder: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.userID = userID
        self.linkedAccountID = linkedAccountID
        self.displayName = displayName
        self.issuerName = issuerName
        self.cardholderName = cardholderName
        self.cardKind = cardKind
        self.network = network
        self.last4 = last4
        self.expiryMonth = expiryMonth
        self.expiryYear = expiryYear
        self.themeStyle = themeStyle
        self.creditLimitMinor = creditLimitMinor
        self.billingCycleDay = billingCycleDay
        self.isFrozen = isFrozen
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// Safe masked card number display derived strictly from `last4`.
    public var maskedNumber: String {
        "•••• •••• •••• \(last4)"
    }

    /// Two-digit month/year expiry display (for example `"08/29"`).
    public var formattedExpiry: String {
        let monthString = expiryMonth < 10 ? "0\(expiryMonth)" : "\(expiryMonth)"
        let twoDigitYear = abs(expiryYear) % 100
        let yearString = twoDigitYear < 10 ? "0\(twoDigitYear)" : "\(twoDigitYear)"
        return "\(monthString)/\(yearString)"
    }
}

/// Device-only sensitive card details stored exclusively in Keychain (`SecretStore`).
///
/// Explicitly excludes CVV/CVC security codes and MUST never be synced to Supabase
/// or written into SwiftData, `UserDefaults`, or logs.
public struct VirtualCardSensitivePayload: Sendable, Equatable, Codable {
    public let fullNumberDigits: String?
    public let virtualAccountNumber: String?
    public let privateNote: String?

    public init(
        fullNumberDigits: String? = nil,
        virtualAccountNumber: String? = nil,
        privateNote: String? = nil
    ) {
        self.fullNumberDigits = fullNumberDigits
        self.virtualAccountNumber = virtualAccountNumber
        self.privateNote = privateNote
    }
}

/// Ephemeral, time-bounded reveal session granting temporary access to sensitive card data
/// after biometric/passcode authentication.
public struct CardRevealSession: Sendable, Equatable {
    public let cardID: UUID
    public let maskedNumber: String
    public let payload: VirtualCardSensitivePayload
    public let revealedAt: Date
    public let expiresAt: Date

    public init(
        cardID: UUID,
        maskedNumber: String,
        payload: VirtualCardSensitivePayload,
        revealedAt: Date,
        expiresAt: Date
    ) {
        self.cardID = cardID
        self.maskedNumber = maskedNumber
        self.payload = payload
        self.revealedAt = revealedAt
        self.expiresAt = expiresAt
    }

    /// Returns `true` only while `now` falls within `[revealedAt, expiresAt)`.
    public func isActive(at now: Date) -> Bool {
        now >= revealedAt && now < expiresAt
    }
}

/// Typed validation, ownership, and authentication errors for the Virtual Card Vault.
public enum VirtualCardError: Error, Sendable, Equatable {
    case invalidDisplayName
    case invalidIssuerName
    case invalidLast4
    case invalidExpiry(month: Int, year: Int)
    case invalidCardNumber
    case last4Mismatch
    case invalidCreditLimit
    case invalidBillingDay(Int)
    case linkedAccountNotFound(UUID)
    case ownershipMismatch(expectedUserID: UUID, actualUserID: UUID)
    case cardNotFound(UUID)
    case authenticationRequired
    case revealSessionExpired
}

/// Service boundary separating syncable card metadata from biometric-gated Keychain secrets.
public protocol VirtualCardVaultService: Sendable {
    func saveCardMetadata(_ card: VirtualCardMetadataDTO) async throws
    func allCards(for userID: UUID) async -> [VirtualCardMetadataDTO]
    func card(id: UUID) async -> VirtualCardMetadataDTO?
    func setFrozen(cardID: UUID, userID: UUID, isFrozen: Bool, at: Date) async throws -> VirtualCardMetadataDTO
    func deleteCard(id: UUID, userID: UUID) async throws
    func saveSensitivePayload(_ payload: VirtualCardSensitivePayload, forCardID: UUID, userID: UUID) async throws
    func revealSensitivePayload(forCardID: UUID, userID: UUID, reason: String, at: Date) async throws -> CardRevealSession
    func activeRevealSession(forCardID: UUID, at: Date) async -> CardRevealSession?
    func hideRevealedPayload(forCardID: UUID) async
    func hideAllRevealed() async
}

/// Durable persistence boundary for strictly masked `VirtualCardMetadataDTO` records.
///
/// Full card numbers (PAN) and CVV/CVC security codes MUST NEVER pass through this backend;
/// sensitive card payloads remain isolated exclusively inside Keychain (`SecretStore`).
public protocol VirtualCardPersistenceBackend: Sendable {
    func loadAllCards() async throws -> [VirtualCardMetadataDTO]
    func upsertCard(_ card: VirtualCardMetadataDTO) async throws
    func deleteCard(id: UUID) async throws
}
