import Foundation
import CoreContracts

#if canImport(WidgetKit)
import WidgetKit
#endif

/// Canonical WidgetKit kind identifiers shared across timeline providers and reload triggers.
public enum BudgelyWidgetKinds: Sendable {
    public static let smallBalance = "com.budgely.widget.small-balance"
    public static let mediumWalletsBudget = "com.budgely.widget.medium-wallets-budget"
    public static let largeSummaryQuickAdd = "com.budgely.widget.large-summary-quick-add"
    public static let accessoryCircularBudget = "com.budgely.widget.accessory-circular-budget"
    public static let accessoryRectangularCashflow = "com.budgely.widget.accessory-rectangular-cashflow"

    public static let allKinds: [String] = [
        smallBalance,
        mediumWalletsBudget,
        largeSummaryQuickAdd,
        accessoryCircularBudget,
        accessoryRectangularCashflow,
    ]
}

/// Budget-aware coordinator persisting committed `WidgetSnapshot` updates and invoking
/// `WidgetReloadTrigger` strictly on committed ledger, sync, or privacy changes.
public actor WidgetTimelineCoordinator {
    private let store: AppGroupContainerStore
    private let reloadTrigger: any WidgetReloadTrigger
    public private(set) var reloadCallCount: Int = 0
    public private(set) var lastReloadedAt: Date?

    public init(
        store: AppGroupContainerStore,
        reloadTrigger: any WidgetReloadTrigger
    ) {
        self.store = store
        self.reloadTrigger = reloadTrigger
    }

    /// Writes `snapshot` atomically to the App Group and requests a single timeline reload.
    public func publishCommittedSnapshot(_ snapshot: WidgetSnapshot) async throws {
        try await store.saveWidgetSnapshot(snapshot)
        await reloadTrigger.reloadAllBudgelyTimelines()
        reloadCallCount += 1
        lastReloadedAt = snapshot.generatedAt
    }

    /// Reads the latest committed snapshot without triggering any timeline reload.
    public func loadCurrentSnapshot() async throws -> WidgetSnapshot? {
        try await store.loadWidgetSnapshot()
    }
}

#if canImport(WidgetKit)
/// Production `WidgetReloadTrigger` delegating directly to `WidgetCenter.shared.reloadTimelines(ofKind:)`.
public struct SystemWidgetReloadTrigger: WidgetReloadTrigger, Sendable {
    public init() {}

    public func reloadAllBudgelyTimelines() async {
        for kind in BudgelyWidgetKinds.allKinds {
            WidgetCenter.shared.reloadTimelines(ofKind: kind)
        }
    }

    public func reloadTimeline(ofKind kind: String) async {
        WidgetCenter.shared.reloadTimelines(ofKind: kind)
    }
}
#endif
