import Foundation
import CoreContracts

/// Actor managing Budgely's Virtual Card Vault:
/// - Stores strictly masked metadata in memory (mirroring `VirtualCardModel` / `public.virtual_cards`).
/// - Isolates sensitive payloads strictly inside Keychain (`SecretStore`).
/// - Requires fresh biometric/passcode authentication on every reveal and enforces a
///   time-bounded reveal TTL (default 30s) that fails closed on backward clock skew.
public actor VirtualCardVaultManager: VirtualCardVaultService {
    private let secretStore: any SecretStore
    private let authProvider: any BiometricAuthProvider
    private let accountValidator: (@Sendable (UUID, UUID) async -> Bool)?
    private let persistenceBackend: (any VirtualCardPersistenceBackend)?
    private let revealDurationSeconds: TimeInterval

    private var cardsByID: [UUID: VirtualCardMetadataDTO] = [:]
    private var activeSessions: [UUID: CardRevealSession] = [:]
    private var hasLoadedPersistence: Bool = false

    public init(
        secretStore: any SecretStore,
        authProvider: any BiometricAuthProvider,
        accountValidator: (@Sendable (UUID, UUID) async -> Bool)? = nil,
        persistenceBackend: (any VirtualCardPersistenceBackend)? = nil,
        revealDurationSeconds: TimeInterval = 30
    ) {
        self.secretStore = secretStore
        self.authProvider = authProvider
        self.accountValidator = accountValidator
        self.persistenceBackend = persistenceBackend
        if revealDurationSeconds.isFinite && revealDurationSeconds > 0 {
            self.revealDurationSeconds = revealDurationSeconds
        } else {
            self.revealDurationSeconds = 30
        }
    }

    /// Hydrates strictly masked virtual card metadata from the durable persistence backend once per launch.
    public func loadFromPersistence() async throws {
        guard let persistenceBackend, !hasLoadedPersistence else { return }
        let persisted = try await persistenceBackend.loadAllCards()
        for card in persisted {
            if cardsByID[card.id] == nil {
                cardsByID[card.id] = card
            }
        }
        hasLoadedPersistence = true
    }

    public func saveCardMetadata(_ card: VirtualCardMetadataDTO) async throws {
        let trimmedDisplayName = card.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedDisplayName.isEmpty, trimmedDisplayName.count <= 80 else {
            throw VirtualCardError.invalidDisplayName
        }

        let trimmedIssuerName = card.issuerName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedIssuerName.isEmpty, trimmedIssuerName.count <= 60 else {
            throw VirtualCardError.invalidIssuerName
        }

        guard Self.isExactASCIIDigits(card.last4, count: 4) else {
            throw VirtualCardError.invalidLast4
        }

        guard (1...12).contains(card.expiryMonth), (2020...2099).contains(card.expiryYear) else {
            throw VirtualCardError.invalidExpiry(month: card.expiryMonth, year: card.expiryYear)
        }

        if let creditLimit = card.creditLimitMinor, creditLimit <= 0 {
            throw VirtualCardError.invalidCreditLimit
        }

        if let billingDay = card.billingCycleDay, !(1...31).contains(billingDay) {
            throw VirtualCardError.invalidBillingDay(billingDay)
        }

        if let existing = cardsByID[card.id], existing.userID != card.userID {
            throw VirtualCardError.ownershipMismatch(
                expectedUserID: existing.userID,
                actualUserID: card.userID
            )
        }

        if let accountValidator {
            let isValid = await accountValidator(card.linkedAccountID, card.userID)
            guard isValid else {
                throw VirtualCardError.linkedAccountNotFound(card.linkedAccountID)
            }
        }

        // Re-check ownership after suspension to guard against concurrent cross-user upsert
        if let existing = cardsByID[card.id], existing.userID != card.userID {
            throw VirtualCardError.ownershipMismatch(
                expectedUserID: existing.userID,
                actualUserID: card.userID
            )
        }

        try await persistenceBackend?.upsertCard(card)
        cardsByID[card.id] = card
    }

    public func allCards(for userID: UUID) async -> [VirtualCardMetadataDTO] {
        cardsByID.values
            .filter { $0.userID == userID }
            .sorted { lhs, rhs in
                if lhs.sortOrder != rhs.sortOrder {
                    return lhs.sortOrder < rhs.sortOrder
                }
                if lhs.createdAt != rhs.createdAt {
                    return lhs.createdAt < rhs.createdAt
                }
                return lhs.id.uuidString < rhs.id.uuidString
            }
    }

    public func card(id: UUID) async -> VirtualCardMetadataDTO? {
        cardsByID[id]
    }

    public func setFrozen(
        cardID: UUID,
        userID: UUID,
        isFrozen: Bool,
        at: Date = Date()
    ) async throws -> VirtualCardMetadataDTO {
        let existing = try requireOwnedCard(id: cardID, userID: userID)
        let updated = VirtualCardMetadataDTO(
            id: existing.id,
            userID: existing.userID,
            linkedAccountID: existing.linkedAccountID,
            displayName: existing.displayName,
            issuerName: existing.issuerName,
            cardholderName: existing.cardholderName,
            cardKind: existing.cardKind,
            network: existing.network,
            last4: existing.last4,
            expiryMonth: existing.expiryMonth,
            expiryYear: existing.expiryYear,
            themeStyle: existing.themeStyle,
            creditLimitMinor: existing.creditLimitMinor,
            billingCycleDay: existing.billingCycleDay,
            isFrozen: isFrozen,
            sortOrder: existing.sortOrder,
            createdAt: existing.createdAt,
            updatedAt: at
        )
        try await persistenceBackend?.upsertCard(updated)
        cardsByID[cardID] = updated
        return updated
    }

    public func deleteCard(id: UUID, userID: UUID) async throws {
        _ = try requireOwnedCard(id: id, userID: userID)
        try await persistenceBackend?.deleteCard(id: id)
        try await secretStore.delete(forKey: Self.secretKey(for: id))
        cardsByID.removeValue(forKey: id)
        activeSessions.removeValue(forKey: id)
    }

    public func saveSensitivePayload(
        _ payload: VirtualCardSensitivePayload,
        forCardID cardID: UUID,
        userID: UUID
    ) async throws {
        let card = try requireOwnedCard(id: cardID, userID: userID)

        if let fullDigits = payload.fullNumberDigits {
            guard Self.isASCIIDigits(fullDigits, minLength: 8, maxLength: 19) else {
                throw VirtualCardError.invalidCardNumber
            }
            guard fullDigits.hasSuffix(card.last4) else {
                throw VirtualCardError.last4Mismatch
            }
        }

        try await secretStore.saveCodable(payload, forKey: Self.secretKey(for: cardID))
    }

    public func revealSensitivePayload(
        forCardID cardID: UUID,
        userID: UUID,
        reason: String = "Authenticate to view card details",
        at: Date = Date()
    ) async throws -> CardRevealSession {
        let card = try requireOwnedCard(id: cardID, userID: userID)

        let authResult = await authProvider.authenticate(reason: reason, allowPasscodeFallback: true)
        guard authResult == .authenticated else {
            activeSessions.removeValue(forKey: cardID)
            throw VirtualCardError.authenticationRequired
        }

        let payload = try await secretStore.readCodable(
            VirtualCardSensitivePayload.self,
            forKey: Self.secretKey(for: cardID)
        ) ?? VirtualCardSensitivePayload()

        // Re-verify card wasn't deleted or reassigned while awaiting biometrics/Keychain
        let currentCard = try requireOwnedCard(id: cardID, userID: userID)

        let session = CardRevealSession(
            cardID: cardID,
            maskedNumber: currentCard.maskedNumber,
            payload: payload,
            revealedAt: at,
            expiresAt: at.addingTimeInterval(revealDurationSeconds)
        )
        _ = card
        activeSessions[cardID] = session
        return session
    }

    public func activeRevealSession(forCardID cardID: UUID, at: Date = Date()) async -> CardRevealSession? {
        guard let session = activeSessions[cardID] else {
            return nil
        }
        guard session.isActive(at: at) else {
            activeSessions.removeValue(forKey: cardID)
            return nil
        }
        return session
    }

    public func hideRevealedPayload(forCardID cardID: UUID) async {
        activeSessions.removeValue(forKey: cardID)
    }

    public func hideAllRevealed() async {
        activeSessions.removeAll()
    }

    /// Pure `Decimal` credit utilization ratio (`usedMinor / limitMinor`), strictly avoiding `Double`/`Float`.
    public static func creditUtilizationRatio(usedMinor: Int64, limitMinor: Int64) throws -> Decimal {
        guard limitMinor > 0, usedMinor >= 0 else {
            throw VirtualCardError.invalidCreditLimit
        }
        return Decimal(usedMinor) / Decimal(limitMinor)
    }

    // MARK: - Helpers

    private func requireOwnedCard(id: UUID, userID: UUID) throws -> VirtualCardMetadataDTO {
        guard let card = cardsByID[id] else {
            throw VirtualCardError.cardNotFound(id)
        }
        guard card.userID == userID else {
            throw VirtualCardError.ownershipMismatch(
                expectedUserID: card.userID,
                actualUserID: userID
            )
        }
        return card
    }

    private static func secretKey(for cardID: UUID) -> String {
        "budgely.card.sensitive.\(cardID.uuidString.lowercased())"
    }

    private static func isExactASCIIDigits(_ value: String, count: Int) -> Bool {
        let bytes = Array(value.utf8)
        guard bytes.count == count else { return false }
        return bytes.allSatisfy { $0 >= 48 && $0 <= 57 }
    }

    private static func isASCIIDigits(_ value: String, minLength: Int, maxLength: Int) -> Bool {
        let bytes = Array(value.utf8)
        guard bytes.count >= minLength && bytes.count <= maxLength else { return false }
        return bytes.allSatisfy { $0 >= 48 && $0 <= 57 }
    }
}
