import XCTest
import Foundation
@testable import CoreContracts
@testable import BudgelyLedger
@testable import BudgelyMotion3D
@testable import BudgelyCharts
@testable import BudgelyComponents

final class Motion3DAndChartsTests: XCTestCase {
    private var repoRootURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    func testBudiMascotControllerThresholdsFallbackAndFinish() {
        XCTAssertEqual(
            BudiMascotController.resolveDashboardState(
                savingsRate: Decimal(sign: .plus, exponent: -2, significand: 35),
                maxBudgetUsageRatio: Decimal(sign: .plus, exponent: -2, significand: 85)
            ),
            .cautious
        )
        XCTAssertEqual(
            BudiMascotController.resolveDashboardState(
                savingsRate: Decimal(sign: .plus, exponent: -2, significand: 20),
                maxBudgetUsageRatio: Decimal(sign: .plus, exponent: -2, significand: 50)
            ),
            .thriving
        )
        XCTAssertEqual(
            BudiMascotController.resolveDashboardState(
                savingsRate: Decimal(sign: .plus, exponent: -2, significand: 10),
                maxBudgetUsageRatio: Decimal(sign: .plus, exponent: -2, significand: 60)
            ),
            .neutral
        )

        XCTAssertEqual(
            BudiMascotController.resolveRenderTier(reduceMotion: true, isLowPowerMode: false, hasActiveLease: true),
            .staticFallback3x
        )
        XCTAssertEqual(
            BudiMascotController.resolveRenderTier(reduceMotion: false, isLowPowerMode: true, hasActiveLease: true),
            .staticFallback3x
        )
        XCTAssertEqual(
            BudiMascotController.resolveRenderTier(reduceMotion: false, isLowPowerMode: false, hasActiveLease: false),
            .staticFallback3x
        )
        XCTAssertEqual(
            BudiMascotController.resolveRenderTier(reduceMotion: false, isLowPowerMode: false, hasActiveLease: true),
            .live3D
        )

        XCTAssertEqual(BudiMascotController.mascotFinish(for: .light), .mintEmeraldClay)
        XCTAssertEqual(BudiMascotController.mascotFinish(for: .dark), .obsidianGoldMetallicClay)
    }

    func testBudiViewportLeaseManagerMaxOneAndPauseAll() async {
        let manager = BudiViewportLeaseManager()
        let acquiredA = await manager.acquireLease(for: "dashboard")
        XCTAssertTrue(acquiredA)
        let isA1 = await manager.isActiveOwner("dashboard")
        XCTAssertTrue(isA1)

        // Acquiring B releases A
        let acquiredB = await manager.acquireLease(for: "analytics")
        XCTAssertTrue(acquiredB)
        let isA2 = await manager.isActiveOwner("dashboard")
        let isB2 = await manager.isActiveOwner("analytics")
        XCTAssertFalse(isA2)
        XCTAssertTrue(isB2)

        await manager.pauseAll()
        let activeAfterPause = await manager.activeOwnerID
        XCTAssertNil(activeAfterPause)
    }

    func testBudiAssetBudgetValidatorOnRealManifestAndOverBudgetRejections() throws {
        let manifestURL = repoRootURL.appendingPathComponent("Resources/Assets3D/manifest.json")
        let data = try Data(contentsOf: manifestURL)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let rawAssets = try XCTUnwrap(json["tierAMascotAssets"] as? [[String: Any]])

        let descriptors: [Budi3DAssetDescriptor] = try rawAssets.map { raw in
            let stateRaw = try XCTUnwrap(raw["state"] as? String)
            let finishRaw = try XCTUnwrap(raw["finish"] as? String)
            return Budi3DAssetDescriptor(
                id: try XCTUnwrap(raw["id"] as? String),
                state: try XCTUnwrap(BudiMascotState(rawValue: stateRaw)),
                finish: try XCTUnwrap(BudiMascotFinish(rawValue: finishRaw)),
                usdzSizeBytes: try XCTUnwrap(raw["usdzSizeBytes"] as? Int),
                staticFallbackAssetName: try XCTUnwrap(raw["staticFallbackAssetName"] as? String),
                estimatedPeakMemoryBytes: try XCTUnwrap(raw["estimatedPeakMemoryBytes"] as? Int)
            )
        }

        let result = BudiAssetBudgetValidator.validate(descriptors)
        if case .exceeded(let violations) = result {
            XCTFail("Expected real manifest.json to pass budgets, got: \(violations)")
        }

        // Single .usdz > 1.5 MB rejected
        let oversizedFile = Budi3DAssetDescriptor(
            id: "too_big",
            state: .wave,
            finish: .mintEmeraldClay,
            usdzSizeBytes: BudiAssetBudget.maxUsdzBytes + 1,
            staticFallbackAssetName: "fallback_3x",
            estimatedPeakMemoryBytes: 10_000_000
        )
        if case .valid = BudiAssetBudgetValidator.validate([oversizedFile]) {
            XCTFail("Expected single oversized .usdz to fail validation")
        }

        // Total bundle > 12 MB rejected
        let bundleAssets = (0..<10).map { idx in
            Budi3DAssetDescriptor(
                id: "bundle_\(idx)",
                state: .wave,
                finish: .mintEmeraldClay,
                usdzSizeBytes: 1_400_000,
                staticFallbackAssetName: "fallback_\(idx)_3x",
                estimatedPeakMemoryBytes: 10_000_000
            )
        }
        if case .valid = BudiAssetBudgetValidator.validate(bundleAssets) {
            XCTFail("Expected bundle > 12 MB to fail validation")
        }

        // Peak memory > 60 MB rejected
        let highMem = Budi3DAssetDescriptor(
            id: "high_mem",
            state: .analyst,
            finish: .obsidianGoldMetallicClay,
            usdzSizeBytes: 500_000,
            staticFallbackAssetName: "fallback_3x",
            estimatedPeakMemoryBytes: BudiAssetBudget.maxPeakMemoryBytes + 1
        )
        if case .valid = BudiAssetBudgetValidator.validate([highMem]) {
            XCTFail("Expected peak memory > 60 MB to fail validation")
        }
    }

    func testNumberTickerModelDirectionAndDelta() {
        let up = NumberTickerModel(oldMinor: 100_000, newMinor: 250_000)
        XCTAssertEqual(up.direction, .up)
        XCTAssertFalse(up.countsDown)
        XCTAssertEqual(up.deltaMinorChecked(), 150_000)

        let down = NumberTickerModel(oldMinor: 250_000, newMinor: 100_000)
        XCTAssertEqual(down.direction, .down)
        XCTAssertTrue(down.countsDown)
        XCTAssertEqual(down.deltaMinorChecked(), -150_000)

        let same = NumberTickerModel(oldMinor: 100_000, newMinor: 100_000)
        XCTAssertEqual(same.direction, .unchanged)
        XCTAssertEqual(same.deltaMinorChecked(), 0)

        let overflow = NumberTickerModel(oldMinor: Int64.min, newMinor: 1)
        XCTAssertNil(overflow.deltaMinorChecked())
    }

    func testProgressColorInterpolatorZonesStaggerAndExceedPulse() {
        XCTAssertEqual(ProgressColorInterpolator.zone(for: Decimal(sign: .plus, exponent: -2, significand: 69)), .healthy)
        XCTAssertEqual(ProgressColorInterpolator.zone(for: Decimal(sign: .plus, exponent: -2, significand: 70)), .caution)
        XCTAssertEqual(ProgressColorInterpolator.zone(for: Decimal(sign: .plus, exponent: -2, significand: 89)), .caution)
        XCTAssertEqual(ProgressColorInterpolator.zone(for: Decimal(sign: .plus, exponent: -2, significand: 90)), .danger)

        XCTAssertEqual(ProgressColorInterpolator.staggerDelayMilliseconds(forIndex: 0), 0)
        XCTAssertEqual(ProgressColorInterpolator.staggerDelayMilliseconds(forIndex: 3), 180)

        XCTAssertTrue(
            ProgressColorInterpolator.shouldPulseOnExceed(
                previousRatio: Decimal(sign: .plus, exponent: -2, significand: 95),
                newRatio: Decimal(1)
            )
        )
        XCTAssertFalse(
            ProgressColorInterpolator.shouldPulseOnExceed(
                previousRatio: Decimal(1),
                newRatio: Decimal(sign: .plus, exponent: -2, significand: 120)
            )
        )
    }

    func testChartDataTransformerExcludesTransfersAndNetsReversals() async throws {
        let userID = UUIDv7.generate()
        let engine = LedgerEngine()

        let bca = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "BCA", type: .asset, subtype: .bank, currency: .idr)
        let gopay = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "GoPay", type: .asset, subtype: .ewallet, currency: .idr)
        let salary = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "Gaji", type: .income, subtype: .salary, currency: .idr)
        let food = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "Makan", type: .expense, subtype: .food, currency: .idr)
        let transport = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "Transport", type: .expense, subtype: .transport, currency: .idr)

        for acct in [bca, gopay, salary, food, transport] {
            try await engine.registerAccount(acct)
        }

        let fixedDate = Date(timeIntervalSince1970: 1_765_000_000)

        // Income: 10,000,000
        _ = try await engine.post(try JournalBuilders.income(
            userID: userID,
            occurredAt: fixedDate,
            memo: "Gaji",
            incomeAccountID: salary.id,
            destinationAccountID: bca.id,
            amount: Money(amountMinor: 10_000_000, currency: .idr)
        ))
        // Expense food: 500,000
        _ = try await engine.post(try JournalBuilders.expense(
            userID: userID,
            occurredAt: fixedDate,
            memo: "Makan",
            expenseAccountID: food.id,
            paymentAccountID: bca.id,
            amount: Money(amountMinor: 500_000, currency: .idr)
        ))
        // Expense transport: 200,000 (later reversed -> must net to zero & disappear from slices)
        let transportEntry = try await engine.post(try JournalBuilders.expense(
            userID: userID,
            occurredAt: fixedDate,
            memo: "Ojek salah input",
            expenseAccountID: transport.id,
            paymentAccountID: gopay.id,
            amount: Money(amountMinor: 200_000, currency: .idr)
        ))
        _ = try await engine.reverse(entryID: transportEntry.id, reason: "Duplikat", at: fixedDate)

        // Asset-to-asset transfer: 2,000,000 BCA -> GoPay (MUST NOT count as expense!)
        _ = try await engine.post(try JournalBuilders.transfer(
            userID: userID,
            occurredAt: fixedDate,
            memo: "Top-up GoPay",
            fromAccount: bca,
            toAccount: gopay,
            amount: Money(amountMinor: 2_000_000, currency: .idr)
        ))

        let accounts = await engine.allAccounts()
        let entries = await engine.allEntries()

        let cashflow = ChartDataTransformer.monthlyCashflow(entries: entries, accounts: accounts, currency: .idr)
        XCTAssertEqual(cashflow.count, 1)
        XCTAssertEqual(cashflow[0].incomeMinor, 10_000_000)
        XCTAssertEqual(cashflow[0].expenseMinor, 500_000)
        XCTAssertEqual(cashflow[0].netMinor, 9_500_000)

        let slices = ChartDataTransformer.categorySlices(entries: entries, accounts: accounts, currency: .idr)
        XCTAssertEqual(slices.count, 1)
        XCTAssertEqual(slices[0].categoryAccountID, food.id)
        XCTAssertEqual(slices[0].amountMinor, 500_000)
        XCTAssertEqual(slices[0].shareRatio, Decimal(1))

        XCTAssertTrue(ChartDataTransformer.cashflowAccessibilitySummary(points: cashflow).contains("income"))
        XCTAssertTrue(ChartDataTransformer.donutAccessibilitySummary(slices: slices, selectedID: food.id).contains("Makan"))
    }

    func testVirtualCard3DFlipStateAndGamificationEngine() {
        var flip = VirtualCard3DFlipState(face: .front, isFrozen: true, remainingRevealSeconds: 0, maxRevealSeconds: 30)
        XCTAssertEqual(flip.frostOverlayOpacity, Decimal(sign: .plus, exponent: -2, significand: 55))
        XCTAssertTrue(flip.shouldUseCrossfade(reduceMotion: true))
        XCTAssertFalse(flip.shouldUseCrossfade(reduceMotion: false))

        flip.beginRevealSession()
        XCTAssertEqual(flip.face, .back)
        XCTAssertEqual(flip.remainingRevealSeconds, 30)
        XCTAssertEqual(flip.countdownFraction, Decimal(1))

        flip.tick(seconds: 15)
        XCTAssertEqual(flip.remainingRevealSeconds, 15)
        XCTAssertEqual(flip.countdownFraction, Decimal(sign: .plus, exponent: -1, significand: 5))

        flip.tick(seconds: 20)
        XCTAssertEqual(flip.face, .front)
        XCTAssertEqual(flip.remainingRevealSeconds, 0)

        flip.toggle()
        XCTAssertEqual(flip.face, .back)
        flip.toggle()
        XCTAssertEqual(flip.face, .front)

        let events = GamificationMilestoneEngine.evaluate(
            streakDays: 95,
            emergencyFundRatio: Decimal(1),
            goalCompleted: true
        )
        let kinds = Set(events.map(\.kind))
        XCTAssertEqual(kinds, [.streak7d, .streak30d, .streak90d, .emergency25, .emergency50, .emergency100, .goalCompleted])
        for event in events {
            XCTAssertEqual(event.confettiDurationSeconds, Decimal(sign: .plus, exponent: -1, significand: 22))
        }
        XCTAssertFalse(GamificationMilestoneEngine.shouldPlayConfetti(reduceMotion: true, isLowPowerMode: false))
        XCTAssertFalse(GamificationMilestoneEngine.shouldPlayConfetti(reduceMotion: false, isLowPowerMode: true))
        XCTAssertTrue(GamificationMilestoneEngine.shouldPlayConfetti(reduceMotion: false, isLowPowerMode: false))
    }
}
