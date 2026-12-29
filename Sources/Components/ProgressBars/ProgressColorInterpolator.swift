import Foundation
import CoreContracts

/// Budget consumption health zone driving color shifts and accessibility alerts.
public enum ProgressHealthZone: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case healthy
    case caution
    case danger
}

/// Visual-only normalized sRGB color container in `[0.0, 1.0]` for smooth progress bar lerp.
///
/// Never used for monetary or accounting values.
public struct ProgressRGB: Sendable, Equatable {
    public let red: Double
    public let green: Double
    public let blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = Self.clamp(red)
        self.green = Self.clamp(green)
        self.blue = Self.clamp(blue)
    }

    public init(hexColor: BudgelyHexColor) {
        self.init(
            red: Double(hexColor.red) / 255.0,
            green: Double(hexColor.green) / 255.0,
            blue: Double(hexColor.blue) / 255.0
        )
    }

    /// Linearly interpolates between `start` and `end` with `t` clamped to `[0.0, 1.0]`.
    public static func lerp(from start: ProgressRGB, to end: ProgressRGB, t: Double) -> ProgressRGB {
        let clamped = clamp(t)
        return ProgressRGB(
            red: start.red + (end.red - start.red) * clamped,
            green: start.green + (end.green - start.green) * clamped,
            blue: start.blue + (end.blue - start.blue) * clamped
        )
    }

    private static func clamp(_ value: Double) -> Double {
        if value.isNaN { return 0.0 }
        return min(max(value, 0.0), 1.0)
    }
}

/// Pure-`Foundation` threshold, stagger, pulse, and smooth color interpolation logic
/// for Pillar 3 budget & savings progress bars.
public enum ProgressColorInterpolator: Sendable {
    /// Exact `Decimal` threshold where status shifts from `.healthy` to `.caution` (`0.70`).
    public static let cautionThreshold = Decimal(sign: .plus, exponent: -2, significand: 70)

    /// Exact `Decimal` threshold where status shifts from `.caution` to `.danger` (`0.90`).
    public static let dangerThreshold = Decimal(sign: .plus, exponent: -2, significand: 90)

    /// Exact `Decimal` threshold where a single exceed pulse fires (`1.00`).
    public static let exceededThreshold = Decimal(1)

    /// Locked row stagger delay per item in milliseconds (`60ms`).
    public static let staggerStepMilliseconds: Int = 60

    /// Locked spring parameters for horizontal progressive fill.
    public static let fillSpringResponse: Double = 0.65
    public static let fillSpringDampingFraction: Double = 0.82

    /// Evaluates the health zone strictly using exact `Decimal` comparisons.
    ///
    /// - `< 0.70` → `.healthy`
    /// - `0.70..<0.90` → `.caution`
    /// - `>= 0.90` → `.danger`
    public static func zone(for ratio: Decimal) -> ProgressHealthZone {
        guard !ratio.isNaN else {
            return .healthy
        }
        if ratio < cautionThreshold {
            return .healthy
        }
        if ratio < dangerThreshold {
            return .caution
        }
        return .danger
    }

    /// Clamps a `Decimal` progress ratio strictly to `0...1`.
    public static func clampedFillRatio(for ratio: Decimal) -> Decimal {
        guard !ratio.isNaN else {
            return 0
        }
        if ratio <= 0 {
            return 0
        }
        if ratio >= 1 {
            return 1
        }
        return ratio
    }

    /// Visual-only fill fraction in `[0.0, 1.0]` for SwiftUI bar geometry.
    public static func clampedFillVisual(for ratio: Decimal) -> Double {
        let clamped = clampedFillRatio(for: ratio)
        return NSDecimalNumber(decimal: clamped).doubleValue
    }

    /// Smoothly interpolates sRGB color matching Hybrid A Light (`#16A34A` → `#D97706` → `#DC2626`)
    /// or Candidate C Dark (`#22C55E` → `#F59E0B` → `#EF4444`) semantic tokens.
    public static func interpolateColor(
        ratio: Decimal,
        mode: BudgelyColorSchemeMode
    ) -> ProgressRGB {
        let palette = BudgelyThemePalette.palette(for: mode)
        let healthy = ProgressRGB(hexColor: palette.semanticIncome)
        let caution = ProgressRGB(hexColor: palette.semanticCaution)
        let danger = ProgressRGB(hexColor: palette.semanticExpense)

        guard !ratio.isNaN, ratio > 0 else {
            return healthy
        }
        if ratio >= dangerThreshold {
            return danger
        }

        // Visual-only interpolation parameter derived after exact Decimal guard checks.
        if ratio < cautionThreshold {
            let t = NSDecimalNumber(decimal: ratio / cautionThreshold).doubleValue
            return ProgressRGB.lerp(from: healthy, to: caution, t: t)
        }

        let span = dangerThreshold - cautionThreshold
        let t = NSDecimalNumber(decimal: (ratio - cautionThreshold) / span).doubleValue
        return ProgressRGB.lerp(from: caution, to: danger, t: t)
    }

    /// Returns staggered appearance delay in milliseconds (`index * 60`).
    public static func staggerDelayMilliseconds(forIndex index: Int) -> Int {
        max(0, index) * staggerStepMilliseconds
    }

    /// Returns `true` strictly once when crossing from `< 1.00` to `>= 1.00`
    /// so the bar emits a single subtle pulse rather than looping infinitely.
    public static func shouldPulseOnExceed(previousRatio: Decimal, newRatio: Decimal) -> Bool {
        guard !previousRatio.isNaN && !newRatio.isNaN else {
            return false
        }
        return previousRatio < exceededThreshold && newRatio >= exceededThreshold
    }
}
