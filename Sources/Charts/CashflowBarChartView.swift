#if canImport(SwiftUI) && canImport(Charts)
import SwiftUI
import Charts
import CoreContracts
#if canImport(UIKit)
import UIKit
#endif
#if canImport(Accessibility)
import Accessibility
#endif

/// Bottom-up growing monthly cashflow bar chart with `40ms` per-column stagger,
/// interactive `RuleMark` detail popover, Hybrid A Light / C Dark semantic colors,
/// `.accessibilityChartDescriptor`, and Reduce Motion instant fallback.
public struct CashflowBarChartView: View {
    public let points: [MonthlyCashflowPoint]
    public let mode: BudgelyColorSchemeMode

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var barProgress: [String: Double] = [:]
    @State private var selectedPointID: String?

    public init(
        points: [MonthlyCashflowPoint],
        mode: BudgelyColorSchemeMode
    ) {
        self.points = points
        self.mode = mode
    }

    private var palette: BudgelyThemePalette {
        BudgelyThemePalette.palette(for: mode)
    }

    private var projections: [CashflowBarProjection] {
        ChartDataTransformer.cashflowProjections(from: points)
    }

    private var selectedPoint: MonthlyCashflowPoint? {
        guard let selectedPointID else { return nil }
        return points.first(where: { $0.id == selectedPointID })
    }

    private var spansMultipleYears: Bool {
        guard let firstYear = points.first?.year else { return false }
        return points.contains(where: { $0.year != firstYear })
    }

    private var incomeColor: Color {
        color(from: palette.semanticIncome)
    }

    private var expenseColor: Color {
        color(from: palette.semanticExpense)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if points.isEmpty {
                emptyState
            } else {
                chartSection
                legendRow
            }
        }
        .onAppear {
            animateBars()
        }
        .onChange(of: points) { _, _ in
            animateBars()
        }
        .onChange(of: selectedPointID) { _, newValue in
            guard newValue != nil else { return }
            #if canImport(UIKit) && !os(watchOS)
            UISelectionFeedbackGenerator().selectionChanged()
            #endif
        }
    }

    private var chartSection: some View {
        let baseChart = Chart {
            ForEach(projections) { projection in
                let scale = barProgress[projection.id] ?? (reduceMotion ? 1.0 : 0.0)

                BarMark(
                    x: .value("Month", projection.id),
                    y: .value("Amount", projection.incomeValue * scale)
                )
                .position(by: .value("Series", "Income"))
                .foregroundStyle(incomeColor)
                .cornerRadius(4)

                BarMark(
                    x: .value("Month", projection.id),
                    y: .value("Amount", projection.expenseValue * scale)
                )
                .position(by: .value("Series", "Expense"))
                .foregroundStyle(expenseColor)
                .cornerRadius(4)
            }

            if let selected = selectedPoint {
                RuleMark(x: .value("Selected Month", selected.id))
                    .foregroundStyle(color(from: palette.textSecondary).opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                    .annotation(position: .top, overflowResolution: .init(x: .fit, y: .disabled)) {
                        detailPopover(for: selected)
                    }
            }
        }
        .chartXSelection(value: $selectedPointID)
        .chartXAxis {
            AxisMarks(values: .automatic) { value in
                AxisGridLine()
                AxisTick()
                AxisValueLabel {
                    if let pointID = value.as(String.self) {
                        Text(axisLabel(for: pointID))
                    }
                }
            }
        }
        .chartLegend(.hidden)
        .frame(height: 240)

        #if canImport(Accessibility)
        return baseChart
            .accessibilityChartDescriptor(CashflowChartDescriptorRepresentable(points: points))
            .accessibilityValue(ChartDataTransformer.cashflowAccessibilitySummary(points: points))
        #else
        return baseChart
            .accessibilityValue(ChartDataTransformer.cashflowAccessibilitySummary(points: points))
        #endif
    }

    private func axisLabel(for pointID: String) -> String {
        guard let point = points.first(where: { $0.id == pointID }) else {
            return pointID
        }
        if spansMultipleYears {
            let shortYear = abs(point.year) % 100
            let paddedYear = shortYear < 10 ? "0\(shortYear)" : "\(shortYear)"
            return "\(point.label) '\(paddedYear)"
        }
        return point.label
    }

    private func detailPopover(for point: MonthlyCashflowPoint) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(point.label) \(point.year)")
                .font(.caption2.weight(.bold))
                .foregroundStyle(color(from: palette.textPrimary))

            HStack(spacing: 8) {
                Text("In")
                    .font(.caption2)
                    .foregroundStyle(incomeColor)
                Text(Money(amountMinor: point.incomeMinor, currency: point.currency).formattedPlain)
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(color(from: palette.textPrimary))
            }
            HStack(spacing: 8) {
                Text("Out")
                    .font(.caption2)
                    .foregroundStyle(expenseColor)
                Text(Money(amountMinor: point.expenseMinor, currency: point.currency).formattedPlain)
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(color(from: palette.textPrimary))
            }
            HStack(spacing: 8) {
                Text("Net")
                    .font(.caption2)
                    .foregroundStyle(color(from: palette.textSecondary))
                Text(Money(amountMinor: point.netMinor, currency: point.currency).formattedPlain)
                    .font(.caption2.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(point.netMinor >= 0 ? incomeColor : expenseColor)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(color(from: palette.surfaceElevated))
                .shadow(color: Color.black.opacity(mode == .dark ? 0.45 : 0.12), radius: 8, y: 4)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(color(from: palette.borderSubtle), lineWidth: 1)
        )
    }

    private var legendRow: some View {
        HStack(spacing: 16) {
            legendItem(color: incomeColor, title: "Income")
            legendItem(color: expenseColor, title: "Expense")
            Spacer()
        }
    }

    private func legendItem(color: Color, title: String) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(color)
                .frame(width: 12, height: 12)
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(self.color(from: palette.textSecondary))
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "chart.bar")
                .font(.largeTitle)
                .foregroundStyle(color(from: palette.textSecondary))
            Text("No cashflow data")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(color(from: palette.textSecondary))
        }
        .frame(height: 220)
        .frame(maxWidth: .infinity)
    }

    private func animateBars() {
        if reduceMotion {
            var completed: [String: Double] = [:]
            for point in points {
                completed[point.id] = 1.0
            }
            barProgress = completed
            return
        }

        var initial: [String: Double] = [:]
        for point in points {
            initial[point.id] = 0.0
        }
        barProgress = initial

        for (index, point) in points.enumerated() {
            let delaySeconds = Double(index * ChartMotionConstants.barStaggerMilliseconds) / 1000.0
            withAnimation(
                .spring(
                    response: ChartMotionConstants.barSpringResponse,
                    dampingFraction: ChartMotionConstants.barSpringDampingFraction
                )
                .delay(delaySeconds)
            ) {
                barProgress[point.id] = 1.0
            }
        }
    }

    private func color(from hex: BudgelyHexColor) -> Color {
        Color(
            red: Double(hex.red) / 255.0,
            green: Double(hex.green) / 255.0,
            blue: Double(hex.blue) / 255.0
        )
    }
}

#if canImport(Accessibility)
private struct CashflowChartDescriptorRepresentable: AXChartDescriptorRepresentable {
    let points: [MonthlyCashflowPoint]

    func makeChartDescriptor() -> AXChartDescriptor {
        let axisKeys = points.map { "\($0.label) \($0.year)" }
        let projections = ChartDataTransformer.cashflowProjections(from: points)
        let maxValue = projections.flatMap { [$0.incomeValue, $0.expenseValue] }.max() ?? 1.0

        let xAxis = AXCategoricalDataAxisDescriptor(title: "Month", categoryOrder: axisKeys)
        let yAxis = AXNumericDataAxisDescriptor(
            title: "Amount",
            range: 0...max(maxValue, 1.0),
            gridlinePositions: []
        ) { value in
            "\(Int(value))"
        }

        let incomePoints = zip(points, projections).map { point, proj in
            AXDataPoint(
                x: "\(point.label) \(point.year)",
                y: proj.incomeValue,
                label: Money(amountMinor: point.incomeMinor, currency: point.currency).formattedPlain
            )
        }
        let expensePoints = zip(points, projections).map { point, proj in
            AXDataPoint(
                x: "\(point.label) \(point.year)",
                y: proj.expenseValue,
                label: Money(amountMinor: point.expenseMinor, currency: point.currency).formattedPlain
            )
        }

        return AXChartDescriptor(
            title: "Monthly Cashflow",
            summary: ChartDataTransformer.cashflowAccessibilitySummary(points: points),
            xAxis: xAxis,
            yAxis: yAxis,
            additionalAxes: [],
            series: [
                AXDataSeriesDescriptor(name: "Income", isContinuous: false, dataPoints: incomePoints),
                AXDataSeriesDescriptor(name: "Expense", isContinuous: false, dataPoints: expensePoints),
            ]
        )
    }
}
#endif
#endif
