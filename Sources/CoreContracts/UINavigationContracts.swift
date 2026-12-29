import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

// MARK: - Production Theme Contracts (Hybrid A Light + C Dark)

/// Supported appearance modes for Budgely's locked `budgely-production-hybrid` theme.
public enum BudgelyColorSchemeMode: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case light
    case dark
}

/// Visual finish preset for the interactive 3D mascot ("Budi") matched to appearance mode.
public enum BudiMascotFinish: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case mintEmeraldClay = "mint_emerald_clay"
    case obsidianGoldMetallicClay = "obsidian_gold_metallic_clay"
}

/// Platform-independent sRGB color token with validated `#RRGGBB` hex representation.
///
/// Relative luminance and contrast ratio calculations use `Double` strictly for WCAG 2.1
/// visual colorimetry — never for monetary values.
public struct BudgelyHexColor: Sendable, Equatable, Hashable, Codable {
    public let hex: String
    public let red: UInt8
    public let green: UInt8
    public let blue: UInt8

    /// Creates a color token from 8-bit sRGB channels, optionally preserving a normalized `#RRGGBB` string.
    public init(red: UInt8, green: UInt8, blue: UInt8, hex: String? = nil) {
        self.red = red
        self.green = green
        self.blue = blue
        if let hex, let parsed = Self.parseHex(hex),
           parsed.red == red, parsed.green == green, parsed.blue == blue {
            self.hex = parsed.normalizedHex
        } else {
            self.hex = Self.formatHex(red: red, green: green, blue: blue)
        }
    }

    /// Creates a color token from a validated `#RRGGBB` hex string (case-insensitive).
    public init?(hex: String) {
        guard let parsed = Self.parseHex(hex) else {
            return nil
        }
        self.hex = parsed.normalizedHex
        self.red = parsed.red
        self.green = parsed.green
        self.blue = parsed.blue
    }

    private enum CodingKeys: String, CodingKey {
        case hex
        case red
        case green
        case blue
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let red = try container.decode(UInt8.self, forKey: .red)
        let green = try container.decode(UInt8.self, forKey: .green)
        let blue = try container.decode(UInt8.self, forKey: .blue)
        let hex = try container.decodeIfPresent(String.self, forKey: .hex)
        self.init(red: red, green: green, blue: blue, hex: hex)
    }

    // Visual WCAG 2.1 colorimetry only — never used for money.
    /// WCAG 2.1 relative luminance in `[0.0, 1.0]`.
    public var relativeLuminance: Double {
        let r = Self.linearize(red)
        let g = Self.linearize(green)
        let b = Self.linearize(blue)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    // Visual WCAG 2.1 colorimetry only — never used for money.
    /// WCAG 2.1 contrast ratio against `other` in `[1.0, 21.0]`.
    public func contrastRatio(with other: BudgelyHexColor) -> Double {
        let l1 = relativeLuminance
        let l2 = other.relativeLuminance
        let lighter = max(l1, l2)
        let darker = min(l1, l2)
        return (lighter + 0.05) / (darker + 0.05)
    }

    private static func linearize(_ channel: UInt8) -> Double {
        let srgb = Double(channel) / 255.0
        if srgb <= 0.04045 {
            return srgb / 12.92
        }
        return pow((srgb + 0.055) / 1.055, 2.4)
    }

    private static func parseHex(_ raw: String) -> (normalizedHex: String, red: UInt8, green: UInt8, blue: UInt8)? {
        let bytes = Array(raw.utf8)
        guard bytes.count == 7, bytes[0] == 35 else { return nil }
        guard let r = parseByte(bytes[1], bytes[2]),
              let g = parseByte(bytes[3], bytes[4]),
              let b = parseByte(bytes[5], bytes[6]) else {
            return nil
        }
        return (formatHex(red: r, green: g, blue: b), r, g, b)
    }

    private static func parseByte(_ high: UInt8, _ low: UInt8) -> UInt8? {
        guard let h = hexNibble(high), let l = hexNibble(low) else { return nil }
        return (h << 4) | l
    }

    private static func hexNibble(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 48...57: return byte - 48       // '0'...'9'
        case 65...70: return byte - 55       // 'A'...'F'
        case 97...102: return byte - 87      // 'a'...'f'
        default: return nil
        }
    }

    private static func formatHex(red: UInt8, green: UInt8, blue: UInt8) -> String {
        let digits: [UInt8] = Array("0123456789ABCDEF".utf8)
        let bytes: [UInt8] = [
            35, // '#'
            digits[Int(red >> 4)],
            digits[Int(red & 0x0F)],
            digits[Int(green >> 4)],
            digits[Int(green & 0x0F)],
            digits[Int(blue >> 4)],
            digits[Int(blue & 0x0F)],
        ]
        return String(decoding: bytes, as: UTF8.self)
    }
}

/// Complete semantic color and mascot finish palette for one appearance mode.
public struct BudgelyThemePalette: Sendable, Equatable, Codable {
    public let mode: BudgelyColorSchemeMode
    public let surfaceCanvas: BudgelyHexColor
    public let surfaceCard: BudgelyHexColor
    public let surfaceElevated: BudgelyHexColor
    public let textPrimary: BudgelyHexColor
    public let textSecondary: BudgelyHexColor
    public let borderSubtle: BudgelyHexColor
    public let brandAccent: BudgelyHexColor
    public let brandAccentOnPrimary: BudgelyHexColor
    public let brandSecondary: BudgelyHexColor
    public let semanticIncome: BudgelyHexColor
    public let semanticCaution: BudgelyHexColor
    public let semanticExpense: BudgelyHexColor
    public let semanticTransfer: BudgelyHexColor
    public let mascotFinish: BudiMascotFinish

    public init(
        mode: BudgelyColorSchemeMode,
        surfaceCanvas: BudgelyHexColor,
        surfaceCard: BudgelyHexColor,
        surfaceElevated: BudgelyHexColor,
        textPrimary: BudgelyHexColor,
        textSecondary: BudgelyHexColor,
        borderSubtle: BudgelyHexColor,
        brandAccent: BudgelyHexColor,
        brandAccentOnPrimary: BudgelyHexColor,
        brandSecondary: BudgelyHexColor,
        semanticIncome: BudgelyHexColor,
        semanticCaution: BudgelyHexColor,
        semanticExpense: BudgelyHexColor,
        semanticTransfer: BudgelyHexColor,
        mascotFinish: BudiMascotFinish
    ) {
        self.mode = mode
        self.surfaceCanvas = surfaceCanvas
        self.surfaceCard = surfaceCard
        self.surfaceElevated = surfaceElevated
        self.textPrimary = textPrimary
        self.textSecondary = textSecondary
        self.borderSubtle = borderSubtle
        self.brandAccent = brandAccent
        self.brandAccentOnPrimary = brandAccentOnPrimary
        self.brandSecondary = brandSecondary
        self.semanticIncome = semanticIncome
        self.semanticCaution = semanticCaution
        self.semanticExpense = semanticExpense
        self.semanticTransfer = semanticTransfer
        self.mascotFinish = mascotFinish
    }

    /// Locked Light Mode palette (Candidate A — Clean Apple HIG Clay).
    public static let hybridLight = BudgelyThemePalette(
        mode: .light,
        surfaceCanvas: BudgelyHexColor(red: 0xF2, green: 0xF2, blue: 0xF7, hex: "#F2F2F7"),
        surfaceCard: BudgelyHexColor(red: 0xFF, green: 0xFF, blue: 0xFF, hex: "#FFFFFF"),
        surfaceElevated: BudgelyHexColor(red: 0xFF, green: 0xFF, blue: 0xFF, hex: "#FFFFFF"),
        textPrimary: BudgelyHexColor(red: 0x11, green: 0x18, blue: 0x27, hex: "#111827"),
        textSecondary: BudgelyHexColor(red: 0x6B, green: 0x72, blue: 0x80, hex: "#6B7280"),
        borderSubtle: BudgelyHexColor(red: 0xE5, green: 0xE7, blue: 0xEB, hex: "#E5E7EB"),
        brandAccent: BudgelyHexColor(red: 0x4F, green: 0x46, blue: 0xE5, hex: "#4F46E5"),
        brandAccentOnPrimary: BudgelyHexColor(red: 0xFF, green: 0xFF, blue: 0xFF, hex: "#FFFFFF"),
        brandSecondary: BudgelyHexColor(red: 0x02, green: 0x84, blue: 0xC7, hex: "#0284C7"),
        semanticIncome: BudgelyHexColor(red: 0x16, green: 0xA3, blue: 0x4A, hex: "#16A34A"),
        semanticCaution: BudgelyHexColor(red: 0xD9, green: 0x77, blue: 0x06, hex: "#D97706"),
        semanticExpense: BudgelyHexColor(red: 0xDC, green: 0x26, blue: 0x26, hex: "#DC2626"),
        semanticTransfer: BudgelyHexColor(red: 0x02, green: 0x84, blue: 0xC7, hex: "#0284C7"),
        mascotFinish: .mintEmeraldClay
    )

    /// Locked Dark Mode palette (Candidate C — Executive Dark Wealth).
    ///
    /// Uses Obsidian Ink (`#111827`) on Warm Gold (`#F59E0B`) for WCAG AAA contrast (8.26:1);
    /// white text on `#F59E0B` is forbidden (2.15:1).
    public static let hybridDark = BudgelyThemePalette(
        mode: .dark,
        surfaceCanvas: BudgelyHexColor(red: 0x00, green: 0x00, blue: 0x00, hex: "#000000"),
        surfaceCard: BudgelyHexColor(red: 0x1C, green: 0x1C, blue: 0x1E, hex: "#1C1C1E"),
        surfaceElevated: BudgelyHexColor(red: 0x2C, green: 0x2C, blue: 0x2E, hex: "#2C2C2E"),
        textPrimary: BudgelyHexColor(red: 0xFF, green: 0xFF, blue: 0xFF, hex: "#FFFFFF"),
        textSecondary: BudgelyHexColor(red: 0x9C, green: 0xA3, blue: 0xAF, hex: "#9CA3AF"),
        borderSubtle: BudgelyHexColor(red: 0x2C, green: 0x2C, blue: 0x2E, hex: "#2C2C2E"),
        brandAccent: BudgelyHexColor(red: 0xF5, green: 0x9E, blue: 0x0B, hex: "#F59E0B"),
        brandAccentOnPrimary: BudgelyHexColor(red: 0x11, green: 0x18, blue: 0x27, hex: "#111827"),
        brandSecondary: BudgelyHexColor(red: 0x63, green: 0x66, blue: 0xF1, hex: "#6366F1"),
        semanticIncome: BudgelyHexColor(red: 0x22, green: 0xC5, blue: 0x5E, hex: "#22C55E"),
        semanticCaution: BudgelyHexColor(red: 0xF5, green: 0x9E, blue: 0x0B, hex: "#F59E0B"),
        semanticExpense: BudgelyHexColor(red: 0xEF, green: 0x44, blue: 0x44, hex: "#EF4444"),
        semanticTransfer: BudgelyHexColor(red: 0x38, green: 0xBD, blue: 0xF8, hex: "#38BDF8"),
        mascotFinish: .obsidianGoldMetallicClay
    )

    /// Returns the locked production palette for the requested appearance mode.
    public static func palette(for mode: BudgelyColorSchemeMode) -> BudgelyThemePalette {
        switch mode {
        case .light:
            return .hybridLight
        case .dark:
            return .hybridDark
        }
    }
}

// MARK: - Six-Surface Navigation Contracts

/// Primary tab destinations surrounding the elevated Center Quick Add trigger.
public enum BudgelyTab: String, Sendable, Equatable, Hashable, Codable, CaseIterable, Identifiable {
    case dashboard
    case transactions
    case analytics
    case budgetsSettings

    public var id: String { rawValue }
}

/// Transaction mode selector inside the Quick Add detent sheet.
public enum QuickAddMode: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case expense
    case income
    case transfer
}

/// Capture input method tab inside the Quick Add modal.
public enum CaptureInputTab: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case manual
    case ocr
    case voiceChat
    case shortcut
}

/// Reporting window selector on the Analytics tab.
public enum AnalyticsPeriod: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case week
    case month
    case year
}

/// Multi-facet filter parameters for querying ledger transactions.
public struct TransactionFilter: Sendable, Equatable, Codable {
    public let searchQuery: String
    public let accountID: UUID?
    public let categoryAccountID: UUID?
    public let entryType: EntrySource?
    public let from: Date?
    public let to: Date?

    public init(
        searchQuery: String = "",
        accountID: UUID? = nil,
        categoryAccountID: UUID? = nil,
        entryType: EntrySource? = nil,
        from: Date? = nil,
        to: Date? = nil
    ) {
        self.searchQuery = searchQuery
        self.accountID = accountID
        self.categoryAccountID = categoryAccountID
        self.entryType = entryType
        self.from = from
        self.to = to
    }

    /// Empty filter matching all posted entries.
    public static let empty = TransactionFilter()
}

/// Top-level root routing state for the application shell.
public enum BudgelyRootRoute: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case onboarding
    case biometricLock
    case mainTabs
}

// MARK: - Motion, Charts & Hybrid 3D Contracts

/// Eight canonical mood and context states for the interactive 3D mascot ("Budi").
public enum BudiMascotState: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case wave = "budi_wave"
    case vaultGuard = "budi_vault_guard"
    case thriving = "budi_thriving"
    case neutral = "budi_neutral"
    case cautious = "budi_cautious"
    case searchCoin = "budi_search_coin"
    case analyst = "budi_analyst"
    case celebrate = "budi_celebrate"
}

/// Runtime rendering tier respecting Reduce Motion, Low Power Mode, and viewport limits.
public enum BudiRenderTier: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case live3D
    case staticFallback3x
}

/// Non-negotiable Hybrid 3D performance and memory budgets from `docs/03-DESIGN-MOTION-3D-SPEC.md`.
public enum BudiAssetBudget {
    public static let maxUsdzBytes: Int = 1_572_864          // 1.5 MB per .usdz
    public static let maxInitialBundleBytes: Int = 12_582_912 // 12 MB initial 3D bundle
    public static let maxPeakMemoryBytes: Int = 62_914_560   // 60 MB peak 3D memory
    public static let maxActiveLiveViewports: Int = 1
}

/// Metadata descriptor for a mascot 3D asset and its mandatory static `@3x` fallback.
public struct Budi3DAssetDescriptor: Sendable, Equatable, Codable, Identifiable {
    public let id: String
    public let state: BudiMascotState
    public let finish: BudiMascotFinish
    public let usdzSizeBytes: Int
    public let staticFallbackAssetName: String
    public let estimatedPeakMemoryBytes: Int

    public init(
        id: String,
        state: BudiMascotState,
        finish: BudiMascotFinish,
        usdzSizeBytes: Int,
        staticFallbackAssetName: String,
        estimatedPeakMemoryBytes: Int
    ) {
        self.id = id
        self.state = state
        self.finish = finish
        self.usdzSizeBytes = usdzSizeBytes
        self.staticFallbackAssetName = staticFallbackAssetName
        self.estimatedPeakMemoryBytes = estimatedPeakMemoryBytes
    }
}

/// Monthly cashflow data point driving bottom-up Swift Charts bar visualizations.
public struct MonthlyCashflowPoint: Sendable, Equatable, Codable, Identifiable {
    public let id: String
    public let year: Int
    public let month: Int
    public let label: String
    public let currency: Currency
    public let incomeMinor: Int64
    public let expenseMinor: Int64
    public let netMinor: Int64

    public init(
        id: String,
        year: Int,
        month: Int,
        label: String,
        currency: Currency,
        incomeMinor: Int64,
        expenseMinor: Int64,
        netMinor: Int64
    ) {
        self.id = id
        self.year = year
        self.month = month
        self.label = label
        self.currency = currency
        self.incomeMinor = incomeMinor
        self.expenseMinor = expenseMinor
        self.netMinor = netMinor
    }
}

/// Category distribution slice driving the interactive `SectorMark` donut chart.
public struct CategorySlicePoint: Sendable, Equatable, Codable, Identifiable {
    public let id: UUID
    public let categoryAccountID: UUID
    public let categoryName: String
    public let subtype: AccountSubtype
    public let amountMinor: Int64
    public let currency: Currency
    public let shareRatio: Decimal

    public init(
        id: UUID,
        categoryAccountID: UUID,
        categoryName: String,
        subtype: AccountSubtype,
        amountMinor: Int64,
        currency: Currency,
        shareRatio: Decimal
    ) {
        self.id = id
        self.categoryAccountID = categoryAccountID
        self.categoryName = categoryName
        self.subtype = subtype
        self.amountMinor = amountMinor
        self.currency = currency
        self.shareRatio = shareRatio
    }
}

/// Achievement categories triggering concise 3D trophy/coin celebrations.
public enum MilestoneKind: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case streak7d
    case streak30d
    case streak90d
    case emergency25
    case emergency50
    case emergency100
    case goalCompleted
}

/// Gamification milestone celebration payload with bounded confetti duration.
public struct MilestoneEvent: Sendable, Equatable, Codable, Identifiable {
    public let id: UUID
    public let kind: MilestoneKind
    public let title: String
    public let achievedAt: Date
    public let confettiDurationSeconds: Decimal

    public init(
        id: UUID,
        kind: MilestoneKind,
        title: String,
        achievedAt: Date,
        confettiDurationSeconds: Decimal = Decimal(sign: .plus, exponent: -1, significand: 22)
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.achievedAt = achievedAt
        self.confettiDurationSeconds = confettiDurationSeconds
    }
}

/// Supported UI localization modes (`id-ID` primary, `en-US` secondary).
public enum BudgelyLocaleMode: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case idID = "id-ID"
    case enUS = "en-US"
}

/// Presentation-friendly sync banner status displayed on Dashboard and Budgets/Settings.
public enum SyncBannerState: Sendable, Equatable {
    case idle
    case syncing
    case queuedOffline(count: Int)
    case failed(message: String)
}
