import Foundation
import CoreContracts

#if canImport(SwiftUI)
import SwiftUI
#endif

#if canImport(UIKit)
import UIKit
#endif

// MARK: - Pure-Foundation Design Tokens (Linux Swift 6 & iOS Safe)

/// Canonical spacing scale (in points) matching `design/figma/tokens/budgely-figma-tokens.json`.
public enum BudgelySpacing {
    public static let xs: Int = 4
    public static let sm: Int = 8
    public static let md: Int = 12
    public static let lg: Int = 16
    public static let xl: Int = 20
    public static let xxl: Int = 24
    public static let xxxl: Int = 32
}

/// Canonical continuous corner radii (in points).
public enum BudgelyRadius {
    public static let pill: Int = 12
    public static let card: Int = 16
    public static let hero: Int = 20
    public static let sheet: Int = 28
    public static let device: Int = 40
}

/// Apple HIG ergonomic dimensions and layout guardrails (in points).
public enum BudgelyErgonomics {
    public static let minTouchTarget: Int = 44
    public static let heroCardRadius: Int = 20
    public static let cardRadius: Int = 16
    public static let pillRadius: Int = 12
    public static let screenWidth: Int = 393
    public static let screenHeight: Int = 852
}

/// Production theme facade wrapping Budgely's locked `budgely-production-hybrid` palette
/// (Candidate A Light — Clean Apple HIG Clay, Candidate C Dark — Executive Dark Wealth).
public enum BudgelyTheme {
    /// Canonical identifier matching `design/figma/tokens/budgely-figma-tokens.json`.
    public static let identifier: String = "budgely-production-hybrid"

    /// Display label summarizing the locked appearance pairing.
    public static let displayName: String = "Hybrid A Light + C Dark"

    /// Locked Light Mode palette (Candidate A).
    public static let light: BudgelyThemePalette = .hybridLight

    /// Locked Dark Mode palette (Candidate C).
    public static let dark: BudgelyThemePalette = .hybridDark

    /// Returns the locked semantic color and mascot finish palette for the given appearance mode.
    public static func palette(for mode: BudgelyColorSchemeMode) -> BudgelyThemePalette {
        BudgelyThemePalette.palette(for: mode)
    }

    /// Returns the matched 3D mascot ("Budi") material finish for the given appearance mode.
    public static func mascotFinish(for mode: BudgelyColorSchemeMode) -> BudiMascotFinish {
        palette(for: mode).mascotFinish
    }
}

// MARK: - SwiftUI Adaptive Colors, Card Style & Dynamic Type Typography

#if canImport(SwiftUI)
public extension Color {
    /// Creates an sRGB SwiftUI `Color` from a validated `BudgelyHexColor` token.
    ///
    /// Note: `Double` scaling is strictly for visual sRGB channel normalization — never money.
    init(budgelyHex: BudgelyHexColor) {
        self.init(
            .sRGB,
            red: Double(budgelyHex.red) / 255.0,
            green: Double(budgelyHex.green) / 255.0,
            blue: Double(budgelyHex.blue) / 255.0,
            opacity: 1.0
        )
    }

    /// Creates an sRGB SwiftUI `Color` from a 24-bit RGB hex literal (for example `0x4F46E5`).
    ///
    /// Note: `Double` scaling is strictly for visual sRGB channel normalization — never money.
    init(budgelyHex rgb: UInt32) {
        self.init(
            .sRGB,
            red: Double((rgb >> 16) & 0xFF) / 255.0,
            green: Double((rgb >> 8) & 0xFF) / 255.0,
            blue: Double(rgb & 0xFF) / 255.0,
            opacity: 1.0
        )
    }

    /// Creates an sRGB SwiftUI `Color` from a `#RRGGBB` hex string, returning `nil` if invalid.
    init?(budgelyHexString: String) {
        guard let parsed = BudgelyHexColor(hex: budgelyHexString) else {
            return nil
        }
        self.init(budgelyHex: parsed)
    }
}

/// Adaptive SwiftUI semantic colors for Budgely's locked `budgely-production-hybrid` theme.
///
/// Always pair filled `brandAccent` surfaces with `brandAccentOnPrimary`:
/// - Light Mode: `#FFFFFF` on `#4F46E5` (6.29:1 AA)
/// - Dark Mode: `#111827` Obsidian Ink on `#F59E0B` Warm Gold (8.26:1 AAA — never white!)
///
/// Note: Dark Mode `brandSecondary` (`#6366F1` on `#1C1C1E`, 3.81:1) is restricted to
/// icons, active strokes, chart series, and large headings — not small body text.
public struct BudgelyColors: Sendable {
    public let mode: BudgelyColorSchemeMode
    public let palette: BudgelyThemePalette

    public init(mode: BudgelyColorSchemeMode) {
        self.mode = mode
        self.palette = BudgelyTheme.palette(for: mode)
    }

    public init(colorScheme: ColorScheme) {
        self.init(mode: colorScheme == .dark ? .dark : .light)
    }

    public var surfaceCanvas: Color { Color(budgelyHex: palette.surfaceCanvas) }
    public var surfaceCard: Color { Color(budgelyHex: palette.surfaceCard) }
    public var surfaceElevated: Color { Color(budgelyHex: palette.surfaceElevated) }
    public var textPrimary: Color { Color(budgelyHex: palette.textPrimary) }
    public var textSecondary: Color { Color(budgelyHex: palette.textSecondary) }
    public var borderSubtle: Color { Color(budgelyHex: palette.borderSubtle) }
    public var brandAccent: Color { Color(budgelyHex: palette.brandAccent) }
    public var brandAccentOnPrimary: Color { Color(budgelyHex: palette.brandAccentOnPrimary) }
    public var brandSecondary: Color { Color(budgelyHex: palette.brandSecondary) }
    public var semanticIncome: Color { Color(budgelyHex: palette.semanticIncome) }
    public var semanticCaution: Color { Color(budgelyHex: palette.semanticCaution) }
    public var semanticExpense: Color { Color(budgelyHex: palette.semanticExpense) }
    public var semanticTransfer: Color { Color(budgelyHex: palette.semanticTransfer) }

    public static func surfaceCanvas(for mode: BudgelyColorSchemeMode) -> Color {
        Color(budgelyHex: BudgelyTheme.palette(for: mode).surfaceCanvas)
    }

    public static func surfaceCard(for mode: BudgelyColorSchemeMode) -> Color {
        Color(budgelyHex: BudgelyTheme.palette(for: mode).surfaceCard)
    }

    public static func surfaceElevated(for mode: BudgelyColorSchemeMode) -> Color {
        Color(budgelyHex: BudgelyTheme.palette(for: mode).surfaceElevated)
    }

    public static func textPrimary(for mode: BudgelyColorSchemeMode) -> Color {
        Color(budgelyHex: BudgelyTheme.palette(for: mode).textPrimary)
    }

    public static func textSecondary(for mode: BudgelyColorSchemeMode) -> Color {
        Color(budgelyHex: BudgelyTheme.palette(for: mode).textSecondary)
    }

    public static func borderSubtle(for mode: BudgelyColorSchemeMode) -> Color {
        Color(budgelyHex: BudgelyTheme.palette(for: mode).borderSubtle)
    }

    public static func brandAccent(for mode: BudgelyColorSchemeMode) -> Color {
        Color(budgelyHex: BudgelyTheme.palette(for: mode).brandAccent)
    }

    public static func brandAccentOnPrimary(for mode: BudgelyColorSchemeMode) -> Color {
        Color(budgelyHex: BudgelyTheme.palette(for: mode).brandAccentOnPrimary)
    }

    public static func brandSecondary(for mode: BudgelyColorSchemeMode) -> Color {
        Color(budgelyHex: BudgelyTheme.palette(for: mode).brandSecondary)
    }

    public static func semanticIncome(for mode: BudgelyColorSchemeMode) -> Color {
        Color(budgelyHex: BudgelyTheme.palette(for: mode).semanticIncome)
    }

    public static func semanticCaution(for mode: BudgelyColorSchemeMode) -> Color {
        Color(budgelyHex: BudgelyTheme.palette(for: mode).semanticCaution)
    }

    public static func semanticExpense(for mode: BudgelyColorSchemeMode) -> Color {
        Color(budgelyHex: BudgelyTheme.palette(for: mode).semanticExpense)
    }

    public static func semanticTransfer(for mode: BudgelyColorSchemeMode) -> Color {
        Color(budgelyHex: BudgelyTheme.palette(for: mode).semanticTransfer)
    }

    private static func mode(for colorScheme: ColorScheme) -> BudgelyColorSchemeMode {
        colorScheme == .dark ? BudgelyColorSchemeMode.dark : BudgelyColorSchemeMode.light
    }

    public static func surfaceCanvas(for colorScheme: ColorScheme) -> Color {
        surfaceCanvas(for: mode(for: colorScheme))
    }

    public static func surfaceCard(for colorScheme: ColorScheme) -> Color {
        surfaceCard(for: mode(for: colorScheme))
    }

    public static func surfaceElevated(for colorScheme: ColorScheme) -> Color {
        surfaceElevated(for: mode(for: colorScheme))
    }

    public static func textPrimary(for colorScheme: ColorScheme) -> Color {
        textPrimary(for: mode(for: colorScheme))
    }

    public static func textSecondary(for colorScheme: ColorScheme) -> Color {
        textSecondary(for: mode(for: colorScheme))
    }

    public static func borderSubtle(for colorScheme: ColorScheme) -> Color {
        borderSubtle(for: mode(for: colorScheme))
    }

    public static func brandAccent(for colorScheme: ColorScheme) -> Color {
        brandAccent(for: mode(for: colorScheme))
    }

    public static func brandAccentOnPrimary(for colorScheme: ColorScheme) -> Color {
        brandAccentOnPrimary(for: mode(for: colorScheme))
    }

    public static func brandSecondary(for colorScheme: ColorScheme) -> Color {
        brandSecondary(for: mode(for: colorScheme))
    }

    public static func semanticIncome(for colorScheme: ColorScheme) -> Color {
        semanticIncome(for: mode(for: colorScheme))
    }

    public static func semanticCaution(for colorScheme: ColorScheme) -> Color {
        semanticCaution(for: mode(for: colorScheme))
    }

    public static func semanticExpense(for colorScheme: ColorScheme) -> Color {
        semanticExpense(for: mode(for: colorScheme))
    }

    public static func semanticTransfer(for colorScheme: ColorScheme) -> Color {
        semanticTransfer(for: mode(for: colorScheme))
    }
}

/// Card surface elevation presets matching Budgely's continuous corner radii.
public enum BudgelyCardVariant: Sendable, Equatable {
    case standard
    case hero
    case elevated

    public var cornerRadius: CGFloat {
        switch self {
        case .standard, .elevated:
            return CGFloat(BudgelyErgonomics.cardRadius)
        case .hero:
            return CGFloat(BudgelyErgonomics.heroCardRadius)
        }
    }
}

/// Continuous-corner card container applying adaptive Light/Dark surface and hairline border.
public struct BudgelyCardStyle: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    private let variant: BudgelyCardVariant
    private let padding: CGFloat

    public init(variant: BudgelyCardVariant = .standard, padding: CGFloat = CGFloat(BudgelySpacing.lg)) {
        self.variant = variant
        self.padding = padding
    }

    public func body(content: Content) -> some View {
        let colors = BudgelyColors(colorScheme: colorScheme)
        let shape = RoundedRectangle(cornerRadius: variant.cornerRadius, style: .continuous)
        let backgroundColor = variant == .elevated ? colors.surfaceElevated : colors.surfaceCard

        content
            .padding(padding)
            .background(shape.fill(backgroundColor))
            .overlay(
                shape.strokeBorder(colors.borderSubtle, lineWidth: 1)
            )
            .clipShape(shape)
    }
}

public extension View {
    /// Applies Budgely's adaptive continuous-corner card surface and subtle border.
    func budgelyCardStyle(
        _ variant: BudgelyCardVariant = .standard,
        padding: CGFloat = CGFloat(BudgelySpacing.lg)
    ) -> some View {
        modifier(BudgelyCardStyle(variant: variant, padding: padding))
    }

    /// Ensures a view meets Apple HIG's minimum `44 × 44 pt` interactive hit target.
    func budgelyMinTouchTarget() -> some View {
        frame(
            minWidth: CGFloat(BudgelyErgonomics.minTouchTarget),
            minHeight: CGFloat(BudgelyErgonomics.minTouchTarget)
        )
    }

    /// Applies Apple HIG `.insetGrouped` list styling on iOS and `.inset` on macOS.
    @ViewBuilder
    func budgelyInsetGroupedListStyle() -> some View {
        #if os(iOS)
        listStyle(.insetGrouped)
        #else
        listStyle(.inset)
        #endif
    }
}

/// Typography tokens obeying Dynamic Type (`SF Pro` UI + `SF Pro Rounded` tabular numbers).
public enum BudgelyTypography {
    // Primary UI (`SF Pro`, Dynamic Type safe)
    public static var largeTitle: Font { .largeTitle.weight(.bold) }
    public static var title: Font { .title2.weight(.bold) }
    public static var headline: Font { .headline }
    public static var body: Font { .body }
    public static var callout: Font { .callout }
    public static var subheadline: Font { .subheadline }
    public static var footnote: Font { .footnote }
    public static var caption: Font { .caption }

    // Financial Numerals (`SF Pro Rounded` + `.monospacedDigit()` prevents horizontal jitter)
    public static var heroBalance: Font {
        .system(.largeTitle, design: .rounded).weight(.bold).monospacedDigit()
    }

    public static var cardBalance: Font {
        .system(.title2, design: .rounded).weight(.bold).monospacedDigit()
    }

    public static var chartReadout: Font {
        .system(.title3, design: .rounded).weight(.semibold).monospacedDigit()
    }

    public static var rowAmount: Font {
        .system(.body, design: .rounded).weight(.semibold).monospacedDigit()
    }

    public static var pillNumber: Font {
        .system(.caption, design: .rounded).weight(.semibold).monospacedDigit()
    }

    public static var numpadDigit: Font {
        .system(.title, design: .rounded).weight(.medium).monospacedDigit()
    }

    /// Returns an `SF Pro Rounded` monospaced-digit font scaled with the requested Dynamic Type style.
    public static func roundedAmount(
        _ style: Font.TextStyle = .body,
        weight: Font.Weight = .semibold
    ) -> Font {
        .system(style, design: .rounded).weight(weight).monospacedDigit()
    }
}
#endif

// MARK: - UIKit Haptic Feedback Map

#if canImport(UIKit)
/// Tactile feedback helpers mapped directly to `docs/03-DESIGN-MOTION-3D-SPEC.md` Section 1.
@MainActor
public enum BudgelyHaptics {
    /// Light impact fired on custom numpad digit entry.
    public static func numpadTap() {
        #if os(iOS)
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.prepare()
        generator.impactOccurred()
        #endif
    }

    /// Medium impact fired when pressing the elevated center Quick Add (`+`) button.
    public static func quickAddPress() {
        #if os(iOS)
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.prepare()
        generator.impactOccurred()
        #endif
    }

    /// Selection tick fired when dragging or tapping across donut chart slices.
    public static func donutSelectionChanged() {
        #if os(iOS)
        let generator = UISelectionFeedbackGenerator()
        generator.prepare()
        generator.selectionChanged()
        #endif
    }

    /// Notification feedback fired on posted ledger entry or goal milestone.
    public static func success() {
        #if os(iOS)
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        generator.notificationOccurred(.success)
        #endif
    }

    /// Notification feedback fired on budget exceeded / caution alert.
    public static func warning() {
        #if os(iOS)
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        generator.notificationOccurred(.warning)
        #endif
    }

    /// Notification feedback fired on validation or authentication error.
    public static func error() {
        #if os(iOS)
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        generator.notificationOccurred(.error)
        #endif
    }
}
#endif
