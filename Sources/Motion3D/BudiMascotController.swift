import Foundation
import CoreContracts

/// Pure-`Foundation` decision logic for the interactive 3D mascot ("Budi").
public enum BudiMascotController: Sendable {
    /// Threshold at or above which any category budget switches Budi to `.cautious` (`0.85`).
    public static let cautiousBudgetThreshold = Decimal(sign: .plus, exponent: -2, significand: 85)

    /// Minimum savings rate required (with healthy budgets) for `.thriving` (`0.20`).
    public static let thrivingSavingsThreshold = Decimal(sign: .plus, exponent: -2, significand: 20)

    /// Resolves Budi's Dashboard mood strictly from fixed-point `Decimal` ratios.
    ///
    /// - `.cautious` when `maxBudgetUsageRatio >= 0.85` (takes priority over savings rate)
    /// - `.thriving` when `savingsRate >= 0.20` and budgets remain below `0.85`
    /// - `.neutral` otherwise
    public static func resolveDashboardState(
        savingsRate: Decimal,
        maxBudgetUsageRatio: Decimal
    ) -> BudiMascotState {
        if !maxBudgetUsageRatio.isNaN && maxBudgetUsageRatio >= cautiousBudgetThreshold {
            return .cautious
        }
        if !savingsRate.isNaN && savingsRate >= thrivingSavingsThreshold {
            return .thriving
        }
        return .neutral
    }

    /// Selects runtime rendering tier, guaranteeing static `@3x` fallback whenever
    /// Reduce Motion is enabled, Low Power Mode is active, or the viewport lacks a live lease.
    public static func resolveRenderTier(
        reduceMotion: Bool,
        isLowPowerMode: Bool,
        hasActiveLease: Bool
    ) -> BudiRenderTier {
        if reduceMotion || isLowPowerMode || !hasActiveLease {
            return .staticFallback3x
        }
        return .live3D
    }

    /// Maps the locked Hybrid A Light / Candidate C Dark scheme mode to Budi's material finish.
    public static func mascotFinish(for mode: BudgelyColorSchemeMode) -> BudiMascotFinish {
        switch mode {
        case .light:
            return .mintEmeraldClay
        case .dark:
            return .obsidianGoldMetallicClay
        }
    }

    /// Returns the canonical static `@3x` fallback HEIC asset name for a state/finish pair.
    public static func staticFallbackAssetName(
        for state: BudiMascotState,
        finish: BudiMascotFinish
    ) -> String {
        "\(state.rawValue)_\(finish.rawValue)_3x"
    }

    /// Returns a concise VoiceOver label describing Budi's current mood.
    public static func accessibilityDescription(
        for state: BudiMascotState,
        locale: BudgelyLocaleMode = .idID
    ) -> String {
        switch (state, locale) {
        case (.wave, .idID):
            return "Budi melambai menyapa Anda."
        case (.wave, .enUS):
            return "Budi is waving to welcome you."
        case (.vaultGuard, .idID):
            return "Budi menjaga brankas data keuangan Anda."
        case (.vaultGuard, .enUS):
            return "Budi is guarding your financial vault."
        case (.thriving, .idID):
            return "Budi tampak senang karena tabungan dan anggaran Anda sehat."
        case (.thriving, .enUS):
            return "Budi is thriving because your savings and budgets are healthy."
        case (.neutral, .idID):
            return "Budi dalam suasana tenang karena kondisi bulan ini seimbang."
        case (.neutral, .enUS):
            return "Budi is neutral with a balanced month so far."
        case (.cautious, .idID):
            return "Budi mengingatkan untuk waspada karena ada anggaran mendekati batas."
        case (.cautious, .enUS):
            return "Budi is cautious because a budget is nearing its limit."
        case (.searchCoin, .idID):
            return "Budi sedang mencari transaksi dengan koin pembesar."
        case (.searchCoin, .enUS):
            return "Budi is searching for matching transactions."
        case (.analyst, .idID):
            return "Budi sedang menganalisis kesehatan keuangan Anda."
        case (.analyst, .enUS):
            return "Budi is analyzing your financial health insights."
        case (.celebrate, .idID):
            return "Budi merayakan pencapaian keuangan Anda!"
        case (.celebrate, .enUS):
            return "Budi is celebrating your financial milestone!"
        }
    }
}

/// Coordinates exclusive ownership of the single permitted live 3D mascot viewport
/// (`BudiAssetBudget.maxActiveLiveViewports == 1`).
public actor BudiViewportLeaseManager {
    public private(set) var activeOwnerID: String?

    public init() {
        self.activeOwnerID = nil
    }

    /// Releases any prior lease owner and grants the single live 3D viewport lease to `ownerID`.
    /// Returns `false` if `ownerID` is empty after trimming whitespace.
    @discardableResult
    public func acquireLease(for ownerID: String) -> Bool {
        let trimmed = ownerID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return false
        }
        activeOwnerID = trimmed
        return true
    }

    /// Releases the active lease if it is currently held by `ownerID`.
    public func releaseLease(for ownerID: String) {
        let trimmed = ownerID.trimmingCharacters(in: .whitespacesAndNewlines)
        if activeOwnerID == trimmed || activeOwnerID == ownerID {
            activeOwnerID = nil
        }
    }

    /// Pauses and releases all active live 3D viewport leases (e.g., on app backgrounding).
    public func pauseAll() {
        activeOwnerID = nil
    }

    /// Returns `true` only if `ownerID` currently owns the live 3D viewport lease.
    public func isActiveOwner(_ ownerID: String) -> Bool {
        let trimmed = ownerID.trimmingCharacters(in: .whitespacesAndNewlines)
        return activeOwnerID == trimmed || activeOwnerID == ownerID
    }
}

/// Validation result emitted by `BudiAssetBudgetValidator`.
public enum BudiAssetBudgetValidationResult: Sendable, Equatable {
    case valid(totalBundleBytes: Int, peakMemoryBytes: Int)
    case exceeded(violations: [String])
}

/// Validates Hybrid 3D mascot asset descriptors against `BudiAssetBudget`.
public enum BudiAssetBudgetValidator: Sendable {
    /// Checks per-file `.usdz` size (`<= 1.5 MB`), total initial bundle size (`<= 12 MB`),
    /// peak single-viewport memory (`<= 60 MB`), and non-empty static `@3x` fallbacks.
    public static func validate(_ assets: [Budi3DAssetDescriptor]) -> BudiAssetBudgetValidationResult {
        var violations: [String] = []
        var totalBundleBytes = 0
        var peakMemoryBytes = 0
        var bundleOverflowed = false

        for asset in assets {
            if asset.usdzSizeBytes < 0 {
                violations.append("Asset '\(asset.id)' has negative usdzSizeBytes (\(asset.usdzSizeBytes)).")
            } else if asset.usdzSizeBytes > BudiAssetBudget.maxUsdzBytes {
                violations.append(
                    "Asset '\(asset.id)' exceeds maxUsdzBytes (\(asset.usdzSizeBytes) > \(BudiAssetBudget.maxUsdzBytes))."
                )
            }

            if asset.usdzSizeBytes >= 0 && !bundleOverflowed {
                let (sum, overflow) = totalBundleBytes.addingReportingOverflow(asset.usdzSizeBytes)
                if overflow {
                    bundleOverflowed = true
                    violations.append("Total initial 3D bundle size overflowed Int bounds.")
                } else {
                    totalBundleBytes = sum
                }
            }

            if asset.estimatedPeakMemoryBytes < 0 {
                violations.append(
                    "Asset '\(asset.id)' has negative estimatedPeakMemoryBytes (\(asset.estimatedPeakMemoryBytes))."
                )
            } else if asset.estimatedPeakMemoryBytes > BudiAssetBudget.maxPeakMemoryBytes {
                violations.append(
                    "Asset '\(asset.id)' exceeds maxPeakMemoryBytes (\(asset.estimatedPeakMemoryBytes) > \(BudiAssetBudget.maxPeakMemoryBytes))."
                )
            }

            if asset.estimatedPeakMemoryBytes > peakMemoryBytes {
                peakMemoryBytes = asset.estimatedPeakMemoryBytes
            }

            if asset.staticFallbackAssetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                violations.append("Asset '\(asset.id)' is missing staticFallbackAssetName.")
            }
        }

        if !bundleOverflowed && totalBundleBytes > BudiAssetBudget.maxInitialBundleBytes {
            violations.append(
                "Total initial 3D bundle exceeds maxInitialBundleBytes (\(totalBundleBytes) > \(BudiAssetBudget.maxInitialBundleBytes))."
            )
        }

        if violations.isEmpty {
            return .valid(totalBundleBytes: totalBundleBytes, peakMemoryBytes: peakMemoryBytes)
        }
        return .exceeded(violations: violations)
    }
}
