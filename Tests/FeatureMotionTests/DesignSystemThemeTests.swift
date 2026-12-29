import XCTest
import Foundation
@testable import CoreContracts
@testable import BudgelyDesignSystem

final class DesignSystemThemeTests: XCTestCase {
    private var repoRootURL: URL {
        // Tests/FeatureMotionTests/DesignSystemThemeTests.swift -> repo root
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    func testHybridLightAndDarkPaletteTokensAndMascotFinish() {
        let light = BudgelyTheme.palette(for: .light)
        XCTAssertEqual(BudgelyTheme.identifier, "budgely-production-hybrid")
        XCTAssertEqual(light.surfaceCanvas.hex, "#F2F2F7")
        XCTAssertEqual(light.surfaceCard.hex, "#FFFFFF")
        XCTAssertEqual(light.surfaceElevated.hex, "#FFFFFF")
        XCTAssertEqual(light.textPrimary.hex, "#111827")
        XCTAssertEqual(light.textSecondary.hex, "#6B7280")
        XCTAssertEqual(light.borderSubtle.hex, "#E5E7EB")
        XCTAssertEqual(light.brandAccent.hex, "#4F46E5")
        XCTAssertEqual(light.brandAccentOnPrimary.hex, "#FFFFFF")
        XCTAssertEqual(light.brandSecondary.hex, "#0284C7")
        XCTAssertEqual(light.semanticIncome.hex, "#16A34A")
        XCTAssertEqual(light.semanticCaution.hex, "#D97706")
        XCTAssertEqual(light.semanticExpense.hex, "#DC2626")
        XCTAssertEqual(light.semanticTransfer.hex, "#0284C7")
        XCTAssertEqual(light.mascotFinish, .mintEmeraldClay)
        XCTAssertEqual(BudgelyTheme.mascotFinish(for: .light), .mintEmeraldClay)

        let dark = BudgelyTheme.palette(for: .dark)
        XCTAssertEqual(dark.surfaceCanvas.hex, "#000000")
        XCTAssertEqual(dark.surfaceCard.hex, "#1C1C1E")
        XCTAssertEqual(dark.surfaceElevated.hex, "#2C2C2E")
        XCTAssertEqual(dark.textPrimary.hex, "#FFFFFF")
        XCTAssertEqual(dark.textSecondary.hex, "#9CA3AF")
        XCTAssertEqual(dark.borderSubtle.hex, "#2C2C2E")
        XCTAssertEqual(dark.brandAccent.hex, "#F59E0B")
        XCTAssertEqual(dark.brandAccentOnPrimary.hex, "#111827")
        XCTAssertEqual(dark.brandSecondary.hex, "#6366F1")
        XCTAssertEqual(dark.semanticIncome.hex, "#22C55E")
        XCTAssertEqual(dark.semanticCaution.hex, "#F59E0B")
        XCTAssertEqual(dark.semanticExpense.hex, "#EF4444")
        XCTAssertEqual(dark.semanticTransfer.hex, "#38BDF8")
        XCTAssertEqual(dark.mascotFinish, .obsidianGoldMetallicClay)
        XCTAssertEqual(BudgelyTheme.mascotFinish(for: .dark), .obsidianGoldMetallicClay)

        XCTAssertGreaterThanOrEqual(BudgelyErgonomics.minTouchTarget, 44)
        XCTAssertEqual(BudgelyErgonomics.heroCardRadius, 20)
        XCTAssertEqual(BudgelyErgonomics.cardRadius, 16)
        XCTAssertEqual(BudgelyErgonomics.pillRadius, 12)
    }

    func testWCAGContrastRatiosAndForbiddenWhiteOnGold() throws {
        let light = BudgelyTheme.light
        let dark = BudgelyTheme.dark
        let pureWhite = try XCTUnwrap(BudgelyHexColor(hex: "#FFFFFF"))

        // Light mode AA checks
        XCTAssertGreaterThanOrEqual(light.textPrimary.contrastRatio(with: light.surfaceCanvas), 4.5)
        XCTAssertGreaterThanOrEqual(light.textPrimary.contrastRatio(with: light.surfaceCard), 4.5)
        XCTAssertGreaterThanOrEqual(light.textSecondary.contrastRatio(with: light.surfaceCard), 4.5)
        XCTAssertEqual(light.brandAccentOnPrimary.contrastRatio(with: light.brandAccent), 6.29, accuracy: 0.05)

        // Dark mode AA / AAA checks
        XCTAssertGreaterThanOrEqual(dark.textPrimary.contrastRatio(with: dark.surfaceCanvas), 4.5)
        XCTAssertGreaterThanOrEqual(dark.textPrimary.contrastRatio(with: dark.surfaceCard), 4.5)
        XCTAssertGreaterThanOrEqual(dark.textSecondary.contrastRatio(with: dark.surfaceCard), 4.5)
        XCTAssertEqual(dark.brandAccentOnPrimary.contrastRatio(with: dark.brandAccent), 8.26, accuracy: 0.05)
        XCTAssertGreaterThanOrEqual(dark.brandAccentOnPrimary.contrastRatio(with: dark.brandAccent), 7.0)

        // Forbidden white-on-gold MUST fail WCAG AA (4.5:1)
        XCTAssertLessThan(pureWhite.contrastRatio(with: dark.brandAccent), 4.5)
    }

    func testMoneyFormatterIdIDEnUSAndInt64MinSafety() {
        XCTAssertEqual(
            BudgelyMoneyFormatter.format(Money(amountMinor: 2_450_000, currency: .idr), locale: .idID),
            "Rp 2.450.000"
        )
        XCTAssertEqual(
            BudgelyMoneyFormatter.format(Money(amountMinor: -45_000, currency: .idr), locale: .idID),
            "-Rp 45.000"
        )
        XCTAssertEqual(
            BudgelyMoneyFormatter.format(Money(amountMinor: 12_500_000, currency: .idr), locale: .idID, showSign: true),
            "+Rp 12.500.000"
        )
        XCTAssertEqual(
            BudgelyMoneyFormatter.format(Money(amountMinor: 0, currency: .idr), locale: .idID, showSign: true),
            "Rp 0"
        )

        XCTAssertEqual(
            BudgelyMoneyFormatter.format(Money(amountMinor: 1_250, currency: .usd), locale: .enUS),
            "$12.50"
        )
        XCTAssertEqual(
            BudgelyMoneyFormatter.format(Money(amountMinor: 2_450_000, currency: .idr), locale: .enUS),
            "IDR 2,450,000"
        )
        XCTAssertEqual(
            BudgelyMoneyFormatter.format(amountMinor: 125_000, currency: .jpy, locale: .enUS),
            "¥125,000"
        )

        // Overflow-safe Int64.min formatting (no trap)
        let minFormatted = BudgelyMoneyFormatter.format(amountMinor: Int64.min, currency: .idr, locale: .idID)
        XCTAssertTrue(minFormatted.hasPrefix("-Rp "))
        XCTAssertTrue(minFormatted.hasSuffix("808"))

        // Privacy mask
        XCTAssertEqual(BudgelyMoneyFormatter.maskedAmount(for: .idr, locale: .idID), "Rp •••••••")
        XCTAssertEqual(BudgelyMoneyFormatter.maskedAmount(for: .usd, locale: .enUS), "USD ••••••")

        // VoiceOver labels
        let idHidden = BudgelyMoneyFormatter.voiceOverDescription(
            for: Money(amountMinor: 2_450_000, currency: .idr),
            locale: .idID,
            isHidden: true
        )
        let enHidden = BudgelyMoneyFormatter.voiceOverDescription(
            for: Money(amountMinor: 2_450_000, currency: .idr),
            locale: .enUS,
            isHidden: true
        )
        XCTAssertEqual(idHidden, "Saldo disembunyikan")
        XCTAssertEqual(enHidden, "Balance hidden")

        let idVisible = BudgelyMoneyFormatter.voiceOverDescription(
            for: Money(amountMinor: 2_450_000, currency: .idr),
            locale: .idID,
            isHidden: false
        )
        XCTAssertEqual(idVisible, "2.450.000 rupiah")
        let enUSD = BudgelyMoneyFormatter.voiceOverDescription(
            for: Money(amountMinor: 1_250, currency: .usd),
            locale: .enUS,
            isHidden: false
        )
        XCTAssertEqual(enUSD, "12.50 US dollars")
    }

    func testLocalizableXcstringsTokensAndAssetsManifestAreValidJSON() throws {
        // 1. Resources/Localizable.xcstrings
        let xcURL = repoRootURL.appendingPathComponent("Resources/Localizable.xcstrings")
        let xcData = try Data(contentsOf: xcURL)
        let xcJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: xcData) as? [String: Any])
        XCTAssertEqual(xcJSON["version"] as? String, "1.0")
        XCTAssertEqual(xcJSON["sourceLanguage"] as? String, "id")
        let strings = try XCTUnwrap(xcJSON["strings"] as? [String: [String: Any]])
        XCTAssertGreaterThanOrEqual(strings.count, 50)
        for (key, value) in strings {
            let locs = try XCTUnwrap(value["localizations"] as? [String: Any], "Missing localizations for \(key)")
            XCTAssertNotNil(locs["id"], "Missing id for \(key)")
            XCTAssertNotNil(locs["en"], "Missing en for \(key)")
        }

        // 2. design/figma/tokens/budgely-figma-tokens.json
        let tokensURL = repoRootURL.appendingPathComponent("design/figma/tokens/budgely-figma-tokens.json")
        let tokensData = try Data(contentsOf: tokensURL)
        let tokensJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: tokensData) as? [String: Any])
        let hybrid = try XCTUnwrap(tokensJSON["budgely-production-hybrid"] as? [String: Any])
        let light = try XCTUnwrap(hybrid["light"] as? [String: [String: Any]])
        let dark = try XCTUnwrap(hybrid["dark"] as? [String: [String: Any]])
        XCTAssertEqual(light["brandAccent"]?["$value"] as? String, "#4F46E5")
        XCTAssertEqual(dark["brandAccent"]?["$value"] as? String, "#F59E0B")
        XCTAssertEqual(dark["brandAccentOnPrimary"]?["$value"] as? String, "#111827")
        XCTAssertEqual(dark["mascotFinish"]?["$value"] as? String, "obsidian_gold_metallic_clay")

        // 3. Resources/Assets3D/manifest.json
        let manifestURL = repoRootURL.appendingPathComponent("Resources/Assets3D/manifest.json")
        let manifestData = try Data(contentsOf: manifestURL)
        let manifestJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: manifestData) as? [String: Any])
        XCTAssertEqual(manifestJSON["theme"] as? String, "budgely-production-hybrid")
        let tierA = try XCTUnwrap(manifestJSON["tierAMascotAssets"] as? [[String: Any]])
        XCTAssertFalse(tierA.isEmpty)
    }

    func testParseMinorUnitsExponentAwareAndOverflowSafe() {
        // Exponent 0 (IDR, JPY)
        XCTAssertEqual(BudgelyMoneyFormatter.parseMinorUnits(from: "Rp 125.000", currency: .idr), 125_000)
        XCTAssertEqual(BudgelyMoneyFormatter.parseMinorUnits(from: "125.000,00", currency: .idr), 125_000)
        XCTAssertEqual(BudgelyMoneyFormatter.parseMinorUnits(from: "IDR 2,450,000", currency: .idr), 2_450_000)
        XCTAssertEqual(BudgelyMoneyFormatter.parseMinorUnits(from: "¥1,250", currency: .jpy), 1_250)

        // Exponent 2 (USD, SGD, EUR)
        XCTAssertEqual(BudgelyMoneyFormatter.parseMinorUnits(from: "12.50", currency: .usd), 1_250)
        XCTAssertEqual(BudgelyMoneyFormatter.parseMinorUnits(from: "12,50", currency: .usd), 1_250)
        XCTAssertEqual(BudgelyMoneyFormatter.parseMinorUnits(from: "$1,234.50", currency: .usd), 123_450)
        XCTAssertEqual(BudgelyMoneyFormatter.parseMinorUnits(from: "12.5", currency: .usd), 1_250)
        XCTAssertEqual(BudgelyMoneyFormatter.parseMinorUnits(from: "12", currency: .usd), 1_200)
        XCTAssertEqual(BudgelyMoneyFormatter.parseMinorUnits(from: "S$1,000.25", currency: .sgd), 100_025)

        // Malformed, negative, and overflow inputs rejected
        XCTAssertNil(BudgelyMoneyFormatter.parseMinorUnits(from: "", currency: .idr))
        XCTAssertNil(BudgelyMoneyFormatter.parseMinorUnits(from: "abc", currency: .idr))
        XCTAssertNil(BudgelyMoneyFormatter.parseMinorUnits(from: "-500", currency: .idr))
        XCTAssertNil(BudgelyMoneyFormatter.parseMinorUnits(from: "999999999999999999999999", currency: .usd))
        XCTAssertNil(BudgelyMoneyFormatter.parseMinorUnits(from: "999999999999999999999999", currency: .idr))
    }
}
