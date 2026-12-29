import Foundation
import CoreContracts
import BudgelyLedger
import BudgelyPersistence
import BudgelySecurity

/// Errors emitted while validating onboarding inputs.
public enum OnboardingValidationError: Error, Sendable, Equatable {
    case emptyDisplayName
    case negativeOpeningBalance
    case overflow
}

/// Result returned when onboarding finishes creating opening accounts and balanced entries.
public struct OnboardingSetupResult: Sendable, Equatable {
    public let userID: UUID
    public let cashAccount: AccountDTO
    public let bankAccount: AccountDTO
    public let openingEquityAccount: AccountDTO
    public let postedEntries: [PostedJournalEntry]

    public init(
        userID: UUID,
        cashAccount: AccountDTO,
        bankAccount: AccountDTO,
        openingEquityAccount: AccountDTO,
        postedEntries: [PostedJournalEntry]
    ) {
        self.userID = userID
        self.cashAccount = cashAccount
        self.bankAccount = bankAccount
        self.openingEquityAccount = openingEquityAccount
        self.postedEntries = postedEntries
    }
}

/// Pure-`Foundation` ViewModel driving the Root/Gate surface (3-step Onboarding + Biometric Lock).
@MainActor
public final class OnboardingViewModel {
    public enum GateMode: String, Sendable, Equatable, CaseIterable {
        case onboarding
        case biometricLock
    }

    public private(set) var gateMode: GateMode
    public private(set) var step: Int
    public var displayName: String
    public var defaultCurrency: Currency
    public var openingCashMinor: Int64
    public var openingBankMinor: Int64
    public private(set) var isUnlocking: Bool = false
    public private(set) var isSubmitting: Bool = false
    public private(set) var errorMessage: String?
    public private(set) var lastAuthResult: BiometricAuthResult?
    public private(set) var isCompleted: Bool = false

    private let store: LocalFirstLedgerStore
    private let lockManager: BiometricLockManager
    public let userID: UUID

    public init(
        userID: UUID,
        store: LocalFirstLedgerStore,
        lockManager: BiometricLockManager,
        initialGateMode: GateMode = .onboarding,
        defaultCurrency: Currency = .idr
    ) {
        self.userID = userID
        self.store = store
        self.lockManager = lockManager
        self.gateMode = initialGateMode
        self.step = 1
        self.displayName = ""
        self.defaultCurrency = defaultCurrency
        self.openingCashMinor = 0
        self.openingBankMinor = 0
    }

    public var currentMascotState: BudiMascotState {
        gateMode == .biometricLock ? .vaultGuard : .wave
    }

    public var canAdvanceStep: Bool {
        switch step {
        case 1:
            return !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case 2:
            return openingCashMinor >= 0 && openingBankMinor >= 0
        default:
            return true
        }
    }

    public func switchGateMode(to mode: GateMode) {
        gateMode = mode
        errorMessage = nil
    }

    public func nextStep() {
        errorMessage = nil
        if step == 1 && displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errorMessage = "Nama tampilan tidak boleh kosong."
            return
        }
        if step == 2 && (openingCashMinor < 0 || openingBankMinor < 0) {
            errorMessage = "Saldo awal tidak boleh negatif."
            return
        }
        step = min(3, step + 1)
    }

    public func previousStep() {
        errorMessage = nil
        step = max(1, step - 1)
    }

    /// Validates inputs, creates `cash`, `bank`, and `openingBalance` equity accounts,
    /// and posts zero-sum opening journal entries via `LocalFirstLedgerStore`.
    public func completeOnboarding(at date: Date = Date()) async throws -> OnboardingSetupResult {
        let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            errorMessage = "Nama tampilan tidak boleh kosong."
            throw OnboardingValidationError.emptyDisplayName
        }
        guard openingCashMinor >= 0 && openingBankMinor >= 0 else {
            errorMessage = "Saldo awal tidak boleh negatif."
            throw OnboardingValidationError.negativeOpeningBalance
        }

        let (_, sumOverflow) = openingCashMinor.addingReportingOverflow(openingBankMinor)
        guard !sumOverflow else {
            errorMessage = "Nominal saldo awal terlalu besar."
            throw OnboardingValidationError.overflow
        }

        isSubmitting = true
        defer { isSubmitting = false }
        errorMessage = nil

        let cashAccount = AccountDTO(
            id: UUIDv7.generate(at: date),
            userID: userID,
            name: "Kas Tunai",
            type: .asset,
            subtype: .cash,
            currency: defaultCurrency,
            createdAt: date,
            updatedAt: date
        )
        let bankAccount = AccountDTO(
            id: UUIDv7.generate(at: date),
            userID: userID,
            name: "Bank Utama",
            type: .asset,
            subtype: .bank,
            currency: defaultCurrency,
            createdAt: date,
            updatedAt: date
        )
        let openingEquityAccount = AccountDTO(
            id: UUIDv7.generate(at: date),
            userID: userID,
            name: "Saldo Awal",
            type: .equity,
            subtype: .openingBalance,
            currency: defaultCurrency,
            createdAt: date,
            updatedAt: date
        )

        try await store.registerAccount(cashAccount)
        try await store.registerAccount(bankAccount)
        try await store.registerAccount(openingEquityAccount)

        var postedEntries: [PostedJournalEntry] = []

        if openingCashMinor > 0 {
            let cashAmount = Money(amountMinor: openingCashMinor, currency: defaultCurrency)
            let draft = JournalDraft(
                id: UUIDv7.generate(at: date),
                userID: userID,
                idempotencyKey: UUIDv7.generate(at: date),
                occurredAt: date,
                memo: "Saldo awal kas — \(trimmedName)",
                source: .manual,
                lines: [
                    JournalLineDraft(accountID: cashAccount.id, side: .debit, amount: cashAmount),
                    JournalLineDraft(accountID: openingEquityAccount.id, side: .credit, amount: cashAmount),
                ]
            )
            postedEntries.append(try await store.post(draft))
        }

        if openingBankMinor > 0 {
            let bankAmount = Money(amountMinor: openingBankMinor, currency: defaultCurrency)
            let draft = JournalDraft(
                id: UUIDv7.generate(at: date),
                userID: userID,
                idempotencyKey: UUIDv7.generate(at: date),
                occurredAt: date,
                memo: "Saldo awal bank — \(trimmedName)",
                source: .manual,
                lines: [
                    JournalLineDraft(accountID: bankAccount.id, side: .debit, amount: bankAmount),
                    JournalLineDraft(accountID: openingEquityAccount.id, side: .credit, amount: bankAmount),
                ]
            )
            postedEntries.append(try await store.post(draft))
        }

        isCompleted = true
        return OnboardingSetupResult(
            userID: userID,
            cashAccount: cashAccount,
            bankAccount: bankAccount,
            openingEquityAccount: openingEquityAccount,
            postedEntries: postedEntries
        )
    }

    /// Delegates biometric authentication (Face ID / Touch ID + passcode fallback) to `BiometricLockManager`.
    public func unlockWithBiometrics(
        reason: String = "Buka Budgely untuk melihat saldo dan kartu virtual Anda"
    ) async -> Bool {
        isUnlocking = true
        defer { isUnlocking = false }
        errorMessage = nil

        let result = await lockManager.unlock(reason: reason, allowPasscodeFallback: true)
        lastAuthResult = result

        switch result {
        case .authenticated:
            return true
        case .cancelled:
            errorMessage = "Autentikasi dibatalkan."
            return false
        case .failed(let message):
            errorMessage = message.isEmpty ? "Verifikasi biometrik gagal." : message
            return false
        case .unavailable(let message):
            errorMessage = message.isEmpty ? "Biometrik tidak tersedia di perangkat ini." : message
            return false
        }
    }
}
