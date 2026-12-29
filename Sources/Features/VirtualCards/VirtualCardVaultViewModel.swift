import Foundation
import CoreContracts
import BudgelySecurity
import BudgelyMotion3D

/// Pure-`Foundation` ViewModel driving the Virtual Card Vault (`Kartu Virtual`).
///
/// Security invariants:
/// - Metadata DTOs contain strictly `last4`, `expiryMonth`, and `expiryYear` (zero full PAN/CVV).
/// - Optional full card number / VA lives strictly in Keychain via `VirtualCardVaultManager`.
/// - Every reveal requires fresh biometric authentication and auto-masks after 30 seconds.
@MainActor
public final class VirtualCardVaultViewModel {
    public private(set) var cards: [VirtualCardMetadataDTO] = []
    public var selectedCardID: UUID?
    public var flipStates: [UUID: VirtualCard3DFlipState] = [:]
    public private(set) var activeRevealCardID: UUID?
    public private(set) var activeRevealText: String?
    public private(set) var activeRevealVA: String?
    public private(set) var activeRevealExpiresAt: Date?
    public private(set) var isAuthenticating: Bool = false
    public private(set) var lastErrorMessage: String?
    public private(set) var stateVersion: Int = 0
    public var onRevealStateChanged: (@MainActor () -> Void)?

    private let vaultManager: VirtualCardVaultManager
    public let userID: UUID

    public init(userID: UUID, vaultManager: VirtualCardVaultManager) {
        self.userID = userID
        self.vaultManager = vaultManager
    }

    public var selectedCard: VirtualCardMetadataDTO? {
        if let selectedCardID, let match = cards.first(where: { $0.id == selectedCardID }) {
            return match
        }
        return cards.first
    }

    public func loadCards() async {
        let fetched = await vaultManager.allCards(for: userID)
        cards = fetched
        for card in fetched {
            if var existing = flipStates[card.id] {
                existing.isFrozen = card.isFrozen
                flipStates[card.id] = existing
            } else {
                flipStates[card.id] = VirtualCard3DFlipState(face: .front, isFrozen: card.isFrozen)
            }
        }
        if selectedCardID == nil || !fetched.contains(where: { $0.id == selectedCardID }) {
            selectedCardID = fetched.first?.id
        }
        notifyStateChanged()
    }

    public func selectCard(_ cardID: UUID) {
        guard cards.contains(where: { $0.id == cardID }) else { return }
        if activeRevealCardID != cardID {
            clearRevealMemory()
        }
        selectedCardID = cardID
        notifyStateChanged()
    }

    public func flipState(for cardID: UUID) -> VirtualCard3DFlipState {
        flipStates[cardID] ?? VirtualCard3DFlipState(face: .front)
    }

    public func toggleFlip(for cardID: UUID) {
        var state = flipState(for: cardID)
        let wasBack = state.face == .back
        state.toggle()
        flipStates[cardID] = state
        if wasBack && activeRevealCardID == cardID {
            Task {
                await vaultManager.hideRevealedPayload(forCardID: cardID)
            }
            clearRevealMemory()
        }
        notifyStateChanged()
    }

    /// Validates card metadata and optionally stores full number / Virtual Account strictly in Keychain.
    /// Rejects malformed `last4` (must be 4 ASCII digits) and invalid expiry (`1...12`, `2024...2099`).
    /// Explicitly accepts NO CVV/CVC field.
    @discardableResult
    public func addCard(
        linkedAccountID: UUID,
        displayName: String,
        issuerName: String,
        cardholderName: String,
        cardKind: CardKind,
        network: CardNetwork,
        last4: String,
        expiryMonth: Int,
        expiryYear: Int,
        themeStyle: CardThemeStyle = .midnightIndigo,
        creditLimitMinor: Int64? = nil,
        billingCycleDay: Int? = nil,
        fullNumberDigits: String? = nil,
        virtualAccountNumber: String? = nil,
        at date: Date = Date()
    ) async throws -> VirtualCardMetadataDTO {
        lastErrorMessage = nil

        let trimmedLast4 = last4.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedLast4.utf8.count == 4 && trimmedLast4.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }) else {
            lastErrorMessage = "4 digit terakhir kartu tidak valid."
            throw VirtualCardError.invalidLast4
        }
        guard (1...12).contains(expiryMonth) && (2024...2099).contains(expiryYear) else {
            lastErrorMessage = "Bulan/tahun kedaluwarsa tidak valid."
            throw VirtualCardError.invalidExpiry(month: expiryMonth, year: expiryYear)
        }

        let cardID = UUIDv7.generate(at: date)
        let metadata = VirtualCardMetadataDTO(
            id: cardID,
            userID: userID,
            linkedAccountID: linkedAccountID,
            displayName: displayName,
            issuerName: issuerName,
            cardholderName: cardholderName,
            cardKind: cardKind,
            network: network,
            last4: trimmedLast4,
            expiryMonth: expiryMonth,
            expiryYear: expiryYear,
            themeStyle: themeStyle,
            creditLimitMinor: creditLimitMinor,
            billingCycleDay: billingCycleDay,
            isFrozen: false,
            sortOrder: cards.count,
            createdAt: date,
            updatedAt: date
        )

        do {
            try await vaultManager.saveCardMetadata(metadata)

            let cleanFull = fullNumberDigits?.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanVA = virtualAccountNumber?.trimmingCharacters(in: .whitespacesAndNewlines)
            let hasFull = (cleanFull?.isEmpty == false)
            let hasVA = (cleanVA?.isEmpty == false)

            if hasFull || hasVA {
                let payload = VirtualCardSensitivePayload(
                    fullNumberDigits: hasFull ? cleanFull : nil,
                    virtualAccountNumber: hasVA ? cleanVA : nil
                )
                do {
                    try await vaultManager.saveSensitivePayload(payload, forCardID: cardID, userID: userID)
                } catch {
                    try? await vaultManager.deleteCard(id: cardID, userID: userID)
                    throw error
                }
            }
        } catch {
            lastErrorMessage = "Gagal menyimpan kartu virtual."
            throw error
        }

        await loadCards()
        selectedCardID = cardID
        return metadata
    }

    /// Requires fresh biometric authentication via `VirtualCardVaultManager.revealSensitivePayload`
    /// and starts the 30-second countdown ring.
    public func requestReveal(
        cardID: UUID,
        reason: String = "Autentikasi untuk melihat nomor kartu / VA",
        at now: Date = Date()
    ) async throws -> CardRevealSession {
        isAuthenticating = true
        defer { isAuthenticating = false }
        lastErrorMessage = nil

        do {
            let session = try await vaultManager.revealSensitivePayload(
                forCardID: cardID,
                userID: userID,
                reason: reason,
                at: now
            )
            activeRevealCardID = cardID
            activeRevealText = session.payload.fullNumberDigits ?? session.maskedNumber
            activeRevealVA = session.payload.virtualAccountNumber
            activeRevealExpiresAt = session.expiresAt

            var state = flipState(for: cardID)
            state.beginRevealSession()
            flipStates[cardID] = state
            notifyStateChanged()
            return session
        } catch {
            clearRevealMemory()
            lastErrorMessage = "Autentikasi diperlukan untuk menampilkan detail kartu."
            notifyStateChanged()
            throw error
        }
    }

    /// Updates the 30-second reveal countdown and auto-masks + flips to `.front` on expiry.
    public func tickCountdown(now: Date = Date()) async {
        guard let cardID = activeRevealCardID, let expiresAt = activeRevealExpiresAt else {
            return
        }
        let activeSession = await vaultManager.activeRevealSession(forCardID: cardID, at: now)
        let remaining = Int(ceil(expiresAt.timeIntervalSince(now)))

        guard activeSession != nil && remaining > 0 else {
            await hideAllRevealed()
            return
        }

        var state = flipState(for: cardID)
        state.face = .back
        state.remainingRevealSeconds = min(state.maxRevealSeconds, remaining)
        flipStates[cardID] = state
        notifyStateChanged()
    }

    /// Immediately clears all revealed secrets from memory, invalidates reveal sessions in the vault,
    /// and resets every card back to `.front`.
    public func hideAllRevealed() async {
        await vaultManager.hideAllRevealed()
        clearRevealMemory()
        for id in flipStates.keys {
            flipStates[id]?.resetToFront()
        }
        notifyStateChanged()
    }

    public func toggleFreeze(cardID: UUID, at date: Date = Date()) async throws {
        guard let existing = cards.first(where: { $0.id == cardID }) else {
            throw VirtualCardError.cardNotFound(cardID)
        }
        let updated = try await vaultManager.setFrozen(
            cardID: cardID,
            userID: userID,
            isFrozen: !existing.isFrozen,
            at: date
        )
        var state = flipState(for: cardID)
        state.isFrozen = updated.isFrozen
        flipStates[cardID] = state
        await loadCards()
    }

    /// Pure fixed-point `Decimal` credit utilization ratio via `VirtualCardVaultManager`.
    public func creditUtilization(
        card: VirtualCardMetadataDTO,
        currentBalanceMinor: Int64
    ) -> Decimal? {
        guard let limit = card.creditLimitMinor, limit > 0 else {
            return nil
        }
        let used = max(0, currentBalanceMinor)
        return try? VirtualCardVaultManager.creditUtilizationRatio(usedMinor: used, limitMinor: limit)
    }

    private func notifyStateChanged() {
        stateVersion += 1
        onRevealStateChanged?()
    }

    private func clearRevealMemory() {
        activeRevealCardID = nil
        activeRevealText = nil
        activeRevealVA = nil
        activeRevealExpiresAt = nil
    }
}
