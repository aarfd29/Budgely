import Foundation
import CoreContracts
import BudgelyLedger
import BudgelyPersistence
import BudgelyWidgets
import BudgelyWidgetIntents
import BudgelyDesignSystem

/// Pure-`Foundation` ViewModel driving the Widget Gallery & Lock Screen Privacy Hub.
///
/// Manages App Group snapshot publishing, Lock Screen balance masking, interactive Quick-Add
/// presets, and draining queued widget intents atomically into `LocalFirstLedgerStore`.
@MainActor
public final class WidgetGalleryViewModel {
    public var hideAllBalances: Bool
    public var hideBalancesOnLockScreen: Bool
    public var presets: [WidgetQuickLogPreset]
    public private(set) var latestSnapshot: WidgetSnapshot?
    public private(set) var queuedQuickLogCount: Int = 0
    public private(set) var statusMessage: String?
    public private(set) var errorMessage: String?
    public private(set) var stateVersion: Int = 0
    public var onStateChanged: (@MainActor () -> Void)?

    public let userID: UUID
    public let currency: Currency
    public let localeMode: BudgelyLocaleMode
    public let appGroupStore: AppGroupContainerStore
    public let timelineCoordinator: WidgetTimelineCoordinator
    public let quickLogHandler: WidgetQuickLogHandler

    public init(
        userID: UUID,
        currency: Currency = .idr,
        localeMode: BudgelyLocaleMode = .idID,
        appGroupStore: AppGroupContainerStore,
        reloadTrigger: any WidgetReloadTrigger,
        hideAllBalances: Bool = false,
        hideBalancesOnLockScreen: Bool = true,
        presets: [WidgetQuickLogPreset] = []
    ) {
        self.userID = userID
        self.currency = currency
        self.localeMode = localeMode
        self.appGroupStore = appGroupStore
        self.timelineCoordinator = WidgetTimelineCoordinator(store: appGroupStore, reloadTrigger: reloadTrigger)
        self.quickLogHandler = WidgetQuickLogHandler(appGroupStore: appGroupStore, reloadTrigger: reloadTrigger)
        self.hideAllBalances = hideAllBalances
        self.hideBalancesOnLockScreen = hideBalancesOnLockScreen
        self.presets = presets
    }

    public func loadState() async {
        latestSnapshot = try? await timelineCoordinator.loadCurrentSnapshot()
        queuedQuickLogCount = (try? await appGroupStore.loadQuickLogQueue().count) ?? 0
        notifyStateChanged()
    }

    /// Writes non-secret `AppGroupSessionState`, builds `WidgetSnapshot`, and publishes via `WidgetTimelineCoordinator`.
    @discardableResult
    public func refreshSnapshot(
        accounts: [AccountDTO],
        entries: [PostedJournalEntry],
        monthlyBudgets: [BudgetRuleDTO] = [],
        now: Date = Date()
    ) async throws -> WidgetSnapshot {
        errorMessage = nil
        let defaultPaymentID = accounts.first(where: { $0.type == .asset && !$0.isArchived && $0.currency == currency })?.id
        let defaultCategoryID = accounts.first(where: { $0.type == .expense && !$0.isArchived && $0.currency == currency })?.id

        let session = AppGroupSessionState(
            activeUserID: userID,
            defaultCurrency: currency,
            defaultPaymentAccountID: defaultPaymentID,
            defaultExpenseCategoryAccountID: defaultCategoryID,
            hideAllBalances: hideAllBalances,
            hideBalancesOnLockScreen: hideBalancesOnLockScreen,
            localeMode: localeMode,
            updatedAt: now
        )
        try await appGroupStore.saveSessionState(session)

        let snapshot = try WidgetSnapshotBuilder.buildSnapshot(
            accounts: accounts,
            entries: entries,
            monthlyBudgets: monthlyBudgets,
            currency: currency,
            quickAddPresets: Array(presets.prefix(WidgetSnapshotBuilder.maxQuickAddPresets)),
            hideAllBalances: hideAllBalances,
            hideBalancesOnLockScreen: hideBalancesOnLockScreen,
            localeMode: localeMode,
            now: now
        )
        try await timelineCoordinator.publishCommittedSnapshot(snapshot)
        latestSnapshot = snapshot
        queuedQuickLogCount = (try? await appGroupStore.loadQuickLogQueue().count) ?? 0
        statusMessage = localeMode == .idID
            ? "Snapshot widget diperbarui."
            : "Widget snapshot refreshed."
        notifyStateChanged()
        return snapshot
    }

    /// Toggles Lock Screen balance privacy and republishes the committed snapshot immediately.
    public func toggleLockScreenPrivacy(
        accounts: [AccountDTO],
        entries: [PostedJournalEntry],
        monthlyBudgets: [BudgetRuleDTO] = [],
        now: Date = Date()
    ) async throws {
        hideBalancesOnLockScreen.toggle()
        _ = try await refreshSnapshot(
            accounts: accounts,
            entries: entries,
            monthlyBudgets: monthlyBudgets,
            now: now
        )
    }

    /// Updates a Quick-Add widget preset using exact exponent-aware `BudgelyMoneyFormatter.parseMinorUnits`.
    @discardableResult
    public func updatePreset(
        at index: Int,
        title: String,
        amountInput: String,
        currency presetCurrency: Currency? = nil
    ) -> Bool {
        guard presets.indices.contains(index) else { return false }
        let targetCurrency = presetCurrency ?? currency
        guard let amountMinor = BudgelyMoneyFormatter.parseMinorUnits(from: amountInput, currency: targetCurrency),
              amountMinor > 0 else {
            errorMessage = localeMode == .idID
                ? "Nominal preset tidak valid."
                : "Invalid preset amount."
            notifyStateChanged()
            return false
        }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else {
            errorMessage = localeMode == .idID
                ? "Nama preset tidak boleh kosong."
                : "Preset title cannot be empty."
            notifyStateChanged()
            return false
        }

        let existing = presets[index]
        presets[index] = WidgetQuickLogPreset(
            id: existing.id,
            title: cleanTitle,
            emojiOrSymbol: existing.emojiOrSymbol,
            amountMinor: amountMinor,
            currency: targetCurrency,
            sourceAccountID: existing.sourceAccountID,
            categoryAccountID: existing.categoryAccountID
        )
        errorMessage = nil
        notifyStateChanged()
        return true
    }

    /// Queues an interactive widget preset into the App Group store with a fresh `UUIDv7` idempotency key.
    @discardableResult
    public func queuePreset(_ preset: WidgetQuickLogPreset, at date: Date = Date()) async throws -> WidgetQuickLogQueueItem {
        errorMessage = nil
        let item = try await quickLogHandler.queuePresetExpense(preset: preset, at: date)
        queuedQuickLogCount = (try? await appGroupStore.loadQuickLogQueue().count) ?? 0
        statusMessage = localeMode == .idID
            ? "Preset \"\(preset.title)\" masuk antrean widget."
            : "Queued preset \"\(preset.title)\"."
        notifyStateChanged()
        return item
    }

    /// Drains all queued interactive widget intents atomically into `LocalFirstLedgerStore`.
    @discardableResult
    public func drainQueuedQuickLogs(
        accounts: [AccountDTO],
        monthlyBudgets: [BudgetRuleDTO] = [],
        into store: LocalFirstLedgerStore,
        at now: Date = Date()
    ) async throws -> [PostedJournalEntry] {
        errorMessage = nil
        let posted = try await quickLogHandler.drainQueuedQuickLogs(
            accounts: accounts,
            monthlyBudgets: monthlyBudgets,
            quickAddPresets: presets,
            into: store,
            at: now
        )
        queuedQuickLogCount = (try? await appGroupStore.loadQuickLogQueue().count) ?? 0
        latestSnapshot = try? await timelineCoordinator.loadCurrentSnapshot()
        statusMessage = localeMode == .idID
            ? "\(posted.count) transaksi widget dicatat ke buku besar."
            : "\(posted.count) widget entries posted to ledger."
        notifyStateChanged()
        return posted
    }

    private func notifyStateChanged() {
        stateVersion += 1
        onStateChanged?()
    }
}
