import Foundation
import CoreContracts
import BudgelyLedger
import BudgelyBudgets
import BudgelyDesignSystem

#if canImport(CoreGraphics)
import CoreGraphics
#endif

#if canImport(UIKit) && os(iOS)
import UIKit
#endif

/// Platform-independent financial summary report builder and deterministic `%PDF-1.4` vector renderer.
///
/// Strictly uses `Int64` minor units and `Decimal` ratios, excluding inter-account asset-to-asset
/// transfers from income, expense, and category breakdowns while properly netting reversals.
public enum PDFReportGenerator: Sendable {
    // MARK: - Model Construction

    /// Builds a `PDFReportModel` for a monthly or yearly reporting period in `Asia/Jakarta` time.
    public static func buildReportModel(
        accounts: [AccountDTO],
        entries: [PostedJournalEntry],
        budgets: [BudgetRuleDTO],
        currency: Currency,
        period: PDFReportPeriod,
        localeMode: BudgelyLocaleMode = .idID,
        generatedAt: Date = Date()
    ) throws -> PDFReportModel {
        let (periodStart, periodEnd, periodLabel) = try resolveDateWindow(
            for: period,
            localeMode: localeMode
        )

        let accountsByID = Dictionary(
            accounts.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var totalIncomeMinor: Int64 = 0
        var totalExpenseMinor: Int64 = 0
        var categorySpendMinor: [UUID: Int64] = [:]

        for entry in entries {
            guard entry.occurredAt >= periodStart && entry.occurredAt <= periodEnd else {
                continue
            }

            for line in entry.lines {
                guard let account = accountsByID[line.accountID] else {
                    continue
                }
                // Inter-account asset/liability/equity movements never appear in income/expense reports.
                guard account.type == .income || account.type == .expense else {
                    continue
                }
                guard line.fxSnapshot.baseCurrency == currency else {
                    continue
                }

                let baseMinor = line.fxSnapshot.baseAmountMinor
                switch account.type {
                case .income:
                    let updated: Int64
                    let overflow: Bool
                    if line.side == .credit {
                        (updated, overflow) = totalIncomeMinor.addingReportingOverflow(baseMinor)
                    } else {
                        (updated, overflow) = totalIncomeMinor.subtractingReportingOverflow(baseMinor)
                    }
                    guard !overflow else {
                        throw LedgerError.arithmeticOverflow
                    }
                    totalIncomeMinor = updated

                case .expense:
                    let updated: Int64
                    let overflow: Bool
                    if line.side == .debit {
                        (updated, overflow) = totalExpenseMinor.addingReportingOverflow(baseMinor)
                    } else {
                        (updated, overflow) = totalExpenseMinor.subtractingReportingOverflow(baseMinor)
                    }
                    guard !overflow else {
                        throw LedgerError.arithmeticOverflow
                    }
                    totalExpenseMinor = updated

                    // Reversals debit opposite side, naturally netting category totals.
                    let existingCat = categorySpendMinor[account.id] ?? 0
                    let nextCat: Int64
                    let catOverflow: Bool
                    if line.side == .debit {
                        (nextCat, catOverflow) = existingCat.addingReportingOverflow(baseMinor)
                    } else {
                        (nextCat, catOverflow) = existingCat.subtractingReportingOverflow(baseMinor)
                    }
                    guard !catOverflow else {
                        throw LedgerError.arithmeticOverflow
                    }
                    categorySpendMinor[account.id] = nextCat

                default:
                    break
                }
            }
        }

        let clampedIncomeMinor = max(0, totalIncomeMinor)
        let clampedExpenseMinor = max(0, totalExpenseMinor)
        let (netCashflowMinor, netOverflow) = totalIncomeMinor.subtractingReportingOverflow(totalExpenseMinor)
        guard !netOverflow else {
            throw LedgerError.arithmeticOverflow
        }

        let categoryRows: [PDFCategoryRow] = categorySpendMinor
            .compactMap { accountID, rawAmount -> PDFCategoryRow? in
                guard rawAmount > 0 else { return nil }
                let name = accountsByID[accountID]?.name ?? "Kategori"
                let ratio: Decimal = clampedExpenseMinor > 0
                    ? Decimal(rawAmount) / Decimal(clampedExpenseMinor)
                    : Decimal(0)
                return PDFCategoryRow(
                    id: accountID.uuidString,
                    categoryName: name,
                    amountMinor: rawAmount,
                    shareRatio: ratio
                )
            }
            .sorted { lhs, rhs in
                if lhs.amountMinor != rhs.amountMinor {
                    return lhs.amountMinor > rhs.amountMinor
                }
                return lhs.categoryName < rhs.categoryName
            }

        var budgetRows: [PDFBudgetAdherenceRow] = []
        for rule in budgets where rule.limit.currency == currency {
            guard let account = accountsByID[rule.categoryAccountID], account.type == .expense else {
                continue
            }
            let utilization = try BudgetEvaluator.evaluate(
                rule: rule,
                accounts: accounts,
                entries: entries,
                from: periodStart,
                to: periodEnd
            )
            budgetRows.append(
                PDFBudgetAdherenceRow(
                    id: rule.id.uuidString,
                    categoryName: account.name,
                    spentMinor: utilization.spentMinor,
                    limitMinor: utilization.effectiveLimitMinor,
                    usageRatio: utilization.usageRatio,
                    status: utilization.status
                )
            )
        }
        budgetRows.sort { lhs, rhs in
            if lhs.usageRatio != rhs.usageRatio {
                return lhs.usageRatio > rhs.usageRatio
            }
            return lhs.categoryName < rhs.categoryName
        }

        let title = localeMode == .idID ? "Laporan Keuangan Budgely" : "Budgely Financial Report"

        return PDFReportModel(
            title: title,
            periodLabel: periodLabel,
            generatedAt: generatedAt,
            currency: currency,
            totalIncomeMinor: clampedIncomeMinor,
            totalExpenseMinor: clampedExpenseMinor,
            netCashflowMinor: netCashflowMinor,
            categories: categoryRows,
            budgets: budgetRows,
            localeMode: localeMode
        )
    }

    // MARK: - Pure-Foundation `%PDF-1.4` Vector Writer (Linux & Apple)

    /// Renders a deterministic, standards-compliant `%PDF-1.4` document with valid `xref` byte offsets,
    /// `trailer`, `startxref`, and `%%EOF`.
    public static func renderPDFData(for model: PDFReportModel) -> Data {
        let contentLines = buildPDFContentStreams(for: model)
        var objects: [String] = []

        // Object 1: Catalog
        objects.append("<< /Type /Catalog /Pages 2 0 R >>")

        // Reserve Object 2: Pages (populated once page object IDs are known)
        objects.append("")

        // Object 3: Regular Font (Helvetica)
        objects.append("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
        // Object 4: Bold Font (Helvetica-Bold)
        objects.append("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold >>")

        var pageObjectNumbers: [Int] = []
        for streamBody in contentLines {
            let contentObjNumber = objects.count + 1
            let streamDataCount = streamBody.utf8.count
            objects.append("<< /Length \(streamDataCount) >>\nstream\n\(streamBody)\nendstream")

            let pageObjNumber = objects.count + 1
            objects.append(
                "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] "
                + "/Resources << /Font << /F1 3 0 R /F2 4 0 R >> >> "
                + "/Contents \(contentObjNumber) 0 R >>"
            )
            pageObjectNumbers.append(pageObjNumber)
        }

        let kidsRef = pageObjectNumbers.map { "\($0) 0 R" }.joined(separator: " ")
        objects[1] = "<< /Type /Pages /Kids [\(kidsRef)] /Count \(pageObjectNumbers.count) >>"

        var pdf = Data()
        pdf.append(Data("%PDF-1.4\n".utf8))

        var offsets: [Int] = [0]
        offsets.reserveCapacity(objects.count + 1)

        for (index, body) in objects.enumerated() {
            let objNumber = index + 1
            offsets.append(pdf.count)
            let chunk = "\(objNumber) 0 obj\n\(body)\nendobj\n"
            pdf.append(Data(chunk.utf8))
        }

        let xrefOffset = pdf.count
        var xref = "xref\n0 \(objects.count + 1)\n"
        xref += "0000000000 65535 f \n"
        for objIndex in 1...objects.count {
            let offsetStr = String(offsets[objIndex])
            let padded = String(repeating: "0", count: max(0, 10 - offsetStr.count)) + offsetStr
            xref += "\(padded) 00000 n \n"
        }
        pdf.append(Data(xref.utf8))

        let trailer = "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xrefOffset)\n%%EOF\n"
        pdf.append(Data(trailer.utf8))
        return pdf
    }

    // MARK: - iOS Styled Vector PDF Renderer

    #if canImport(UIKit) && os(iOS)
    /// Renders a styled vector PDF on iOS using `UIGraphicsPDFRenderer`.
    public static func renderiOSVectorPDF(for model: PDFReportModel) -> Data {
        let pageRect = CGRect(x: 0, y: 0, width: 612, height: 792)
        let renderer = UIGraphicsPDFRenderer(bounds: pageRect)

        return renderer.pdfData { context in
            context.beginPage()
            var y: CGFloat = 48

            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.boldSystemFont(ofSize: 20),
                .foregroundColor: UIColor.label,
            ]
            let subtitleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 12),
                .foregroundColor: UIColor.secondaryLabel,
            ]
            let sectionAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.boldSystemFont(ofSize: 14),
                .foregroundColor: UIColor.label,
            ]
            let bodyAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
                .foregroundColor: UIColor.label,
            ]

            model.title.draw(at: CGPoint(x: 48, y: y), withAttributes: titleAttrs)
            y += 28
            model.periodLabel.draw(at: CGPoint(x: 48, y: y), withAttributes: subtitleAttrs)
            y += 28

            let incomeText = BudgelyMoneyFormatter.format(
                amountMinor: model.totalIncomeMinor,
                currency: model.currency,
                locale: model.localeMode
            )
            let expenseText = BudgelyMoneyFormatter.format(
                amountMinor: model.totalExpenseMinor,
                currency: model.currency,
                locale: model.localeMode
            )
            let netText = BudgelyMoneyFormatter.format(
                amountMinor: model.netCashflowMinor,
                currency: model.currency,
                locale: model.localeMode,
                showSign: true
            )

            let summaryLabel = model.localeMode == .idID ? "Ringkasan Arus Kas" : "Cashflow Summary"
            summaryLabel.draw(at: CGPoint(x: 48, y: y), withAttributes: sectionAttrs)
            y += 22
            "Income: \(incomeText)".draw(at: CGPoint(x: 48, y: y), withAttributes: bodyAttrs)
            y += 18
            "Expense: \(expenseText)".draw(at: CGPoint(x: 48, y: y), withAttributes: bodyAttrs)
            y += 18
            "Net: \(netText)".draw(at: CGPoint(x: 48, y: y), withAttributes: bodyAttrs)
            y += 28

            let categoryLabel = model.localeMode == .idID ? "Rincian Kategori" : "Category Breakdown"
            categoryLabel.draw(at: CGPoint(x: 48, y: y), withAttributes: sectionAttrs)
            y += 22
            for row in model.categories {
                if y > 720 {
                    context.beginPage()
                    y = 48
                }
                let amt = BudgelyMoneyFormatter.format(
                    amountMinor: row.amountMinor,
                    currency: model.currency,
                    locale: model.localeMode
                )
                let pct = formatPercentWhole(row.shareRatio)
                "\(row.categoryName)  —  \(amt) (\(pct))".draw(at: CGPoint(x: 48, y: y), withAttributes: bodyAttrs)
                y += 18
            }

            y += 16
            let budgetLabel = model.localeMode == .idID ? "Kepatuhan Anggaran" : "Budget Adherence"
            budgetLabel.draw(at: CGPoint(x: 48, y: y), withAttributes: sectionAttrs)
            y += 22
            for row in model.budgets {
                if y > 720 {
                    context.beginPage()
                    y = 48
                }
                let spent = BudgelyMoneyFormatter.format(
                    amountMinor: row.spentMinor,
                    currency: model.currency,
                    locale: model.localeMode
                )
                let limit = BudgelyMoneyFormatter.format(
                    amountMinor: row.limitMinor,
                    currency: model.currency,
                    locale: model.localeMode
                )
                let pct = formatPercentWhole(row.usageRatio)
                "\(row.categoryName): \(spent) / \(limit) (\(pct)) [\(row.status.rawValue)]"
                    .draw(at: CGPoint(x: 48, y: y), withAttributes: bodyAttrs)
                y += 18
            }
        }
    }
    #endif

    // MARK: - Private Pure-Foundation Helpers

    private static func buildPDFContentStreams(for model: PDFReportModel) -> [String] {
        var pages: [String] = []
        var commands: [String] = []
        var y = 744

        func flushPage() {
            pages.append(commands.joined(separator: "\n"))
            commands.removeAll()
            y = 744
        }

        func addText(_ text: String, x: Int = 48, font: String = "F1", size: Int = 11, lineHeight: Int = 16) {
            if y < 60 {
                flushPage()
            }
            let escaped = escapePDFString(text)
            commands.append("BT /\(font) \(size) Tf \(x) \(y) Td (\(escaped)) Tj ET")
            y -= lineHeight
        }

        func addRule(yOffset: Int = 6) {
            let lineY = y + yOffset
            commands.append("0.82 0.85 0.84 RG 0.75 w 48 \(lineY) m 564 \(lineY) l S")
        }

        func addBar(x: Int, yPos: Int, width: Int, height: Int, rgb: (String, String, String)) {
            let clampedWidth = max(0, min(width, 200))
            commands.append("0.92 0.94 0.93 rg 48 \(yPos) 200 \(height) re f")
            if clampedWidth > 0 {
                commands.append("\(rgb.0) \(rgb.1) \(rgb.2) rg \(x) \(yPos) \(clampedWidth) \(height) re f")
            }
            commands.append("0 0 0 rg")
        }

        // Header
        addText(model.title, font: "F2", size: 18, lineHeight: 24)
        addText(model.periodLabel, font: "F1", size: 11, lineHeight: 16)
        addText(
            "\(model.localeMode == .idID ? "Dibuat" : "Generated"): \(formatISO8601DateOnly(model.generatedAt))",
            font: "F1",
            size: 9,
            lineHeight: 14
        )
        addRule(yOffset: 4)
        y -= 10

        // Summary
        let incomeText = BudgelyMoneyFormatter.format(
            amountMinor: model.totalIncomeMinor,
            currency: model.currency,
            locale: model.localeMode
        )
        let expenseText = BudgelyMoneyFormatter.format(
            amountMinor: model.totalExpenseMinor,
            currency: model.currency,
            locale: model.localeMode
        )
        let netText = BudgelyMoneyFormatter.format(
            amountMinor: model.netCashflowMinor,
            currency: model.currency,
            locale: model.localeMode,
            showSign: true
        )

        addText(
            model.localeMode == .idID ? "Ringkasan Arus Kas" : "Cashflow Summary",
            font: "F2",
            size: 13,
            lineHeight: 19
        )
        addText(
            "\(model.localeMode == .idID ? "Total Pemasukan" : "Total Income"): \(incomeText)",
            font: "F1",
            size: 11,
            lineHeight: 16
        )
        addText(
            "\(model.localeMode == .idID ? "Total Pengeluaran" : "Total Expense"): \(expenseText)",
            font: "F1",
            size: 11,
            lineHeight: 16
        )
        addText(
            "\(model.localeMode == .idID ? "Arus Kas Bersih" : "Net Cashflow"): \(netText)",
            font: "F2",
            size: 11,
            lineHeight: 20
        )
        addRule(yOffset: 4)
        y -= 8

        // Category breakdown
        addText(
            model.localeMode == .idID ? "Rincian Kategori Pengeluaran" : "Expense Category Breakdown",
            font: "F2",
            size: 13,
            lineHeight: 19
        )
        if model.categories.isEmpty {
            addText(
                model.localeMode == .idID ? "(Tidak ada pengeluaran pada periode ini)" : "(No expenses in this period)",
                font: "F1",
                size: 10,
                lineHeight: 16
            )
        } else {
            for row in model.categories {
                let amountText = BudgelyMoneyFormatter.format(
                    amountMinor: row.amountMinor,
                    currency: model.currency,
                    locale: model.localeMode
                )
                let pctText = formatPercentWhole(row.shareRatio)
                addText("\(row.categoryName) - \(amountText) (\(pctText))", font: "F1", size: 10, lineHeight: 14)
                if y < 60 { flushPage() }
                let barWidth = barWidthUnits(for: row.shareRatio)
                addBar(x: 48, yPos: y, width: barWidth, height: 6, rgb: ("0.09", "0.62", "0.45"))
                y -= 12
            }
        }

        y -= 8
        addRule(yOffset: 4)
        y -= 8

        // Budget adherence
        addText(
            model.localeMode == .idID ? "Kepatuhan Anggaran" : "Budget Adherence",
            font: "F2",
            size: 13,
            lineHeight: 19
        )
        if model.budgets.isEmpty {
            addText(
                model.localeMode == .idID ? "(Tidak ada aturan anggaran)" : "(No budget rules configured)",
                font: "F1",
                size: 10,
                lineHeight: 16
            )
        } else {
            for row in model.budgets {
                let spentText = BudgelyMoneyFormatter.format(
                    amountMinor: row.spentMinor,
                    currency: model.currency,
                    locale: model.localeMode
                )
                let limitText = BudgelyMoneyFormatter.format(
                    amountMinor: row.limitMinor,
                    currency: model.currency,
                    locale: model.localeMode
                )
                let pctText = formatPercentWhole(row.usageRatio)
                addText(
                    "\(row.categoryName): \(spentText) / \(limitText) (\(pctText)) [\(row.status.rawValue)]",
                    font: "F1",
                    size: 10,
                    lineHeight: 14
                )
                if y < 60 { flushPage() }
                let color: (String, String, String)
                switch row.status {
                case .healthy:
                    color = ("0.09", "0.62", "0.45")
                case .caution:
                    color = ("0.88", "0.58", "0.10")
                case .danger, .exceeded:
                    color = ("0.82", "0.18", "0.22")
                }
                let barWidth = barWidthUnits(for: row.usageRatio)
                addBar(x: 48, yPos: y, width: barWidth, height: 6, rgb: color)
                y -= 12
            }
        }

        if !commands.isEmpty {
            flushPage()
        }
        return pages
    }

    private static func barWidthUnits(for ratio: Decimal) -> Int {
        var scaled = ratio * Decimal(200)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        let str = NSDecimalString(&rounded, Locale(identifier: "en_US_POSIX"))
        let intVal = Int(str) ?? 0
        return max(0, min(200, intVal))
    }

    private static func formatPercentWhole(_ ratio: Decimal) -> String {
        var scaled = ratio * Decimal(100)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        let str = NSDecimalString(&rounded, Locale(identifier: "en_US_POSIX"))
        return "\(str)%"
    }

    /// Escapes `\`, `(`, `)` and sanitizes non-ASCII bytes so Type1 Helvetica renders predictably.
    public static func escapePDFString(_ text: String) -> String {
        var output = ""
        output.reserveCapacity(text.count)
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x5C: // backslash
                output.append("\\\\")
            case 0x28: // '('
                output.append("\\(")
            case 0x29: // ')'
                output.append("\\)")
            case 0x20...0x7E:
                output.append(Character(scalar))
            case 0x2013, 0x2014: // en/em dash
                output.append("-")
            case 0x2022: // bullet
                output.append("*")
            case 0x09:
                output.append(" ")
            default:
                output.append("?")
            }
        }
        return output
    }

    private static func resolveDateWindow(
        for period: PDFReportPeriod,
        localeMode: BudgelyLocaleMode
    ) throws -> (start: Date, end: Date, label: String) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Jakarta") ?? .gmt

        switch period {
        case let .monthly(year, month):
            guard year > 0, (1...12).contains(month) else {
                throw ExportError.invalidDateRange
            }
            var comps = DateComponents()
            comps.year = year
            comps.month = month
            comps.day = 1
            guard let start = calendar.date(from: comps),
                  let nextMonth = calendar.date(byAdding: .month, value: 1, to: start) else {
                throw ExportError.invalidDateRange
            }
            let end = nextMonth.addingTimeInterval(-0.001)
            let monthName = localizedMonthName(month, localeMode: localeMode)
            return (start, end, "\(monthName) \(year)")

        case let .yearly(year):
            guard year > 0 else {
                throw ExportError.invalidDateRange
            }
            var comps = DateComponents()
            comps.year = year
            comps.month = 1
            comps.day = 1
            guard let start = calendar.date(from: comps),
                  let nextYear = calendar.date(byAdding: .year, value: 1, to: start) else {
                throw ExportError.invalidDateRange
            }
            let end = nextYear.addingTimeInterval(-0.001)
            let label = localeMode == .idID ? "Tahun \(year)" : "Year \(year)"
            return (start, end, label)
        }
    }

    private static func localizedMonthName(_ month: Int, localeMode: BudgelyLocaleMode) -> String {
        let idMonths = [
            "Januari", "Februari", "Maret", "April", "Mei", "Juni",
            "Juli", "Agustus", "September", "Oktober", "November", "Desember",
        ]
        let enMonths = [
            "January", "February", "March", "April", "May", "June",
            "July", "August", "September", "October", "November", "December",
        ]
        let idx = max(0, min(11, month - 1))
        return localeMode == .idID ? idMonths[idx] : enMonths[idx]
    }

    private static func formatISO8601DateOnly(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Jakarta") ?? .gmt
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        let y = comps.year ?? 1970
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        let ms = m < 10 ? "0\(m)" : "\(m)"
        let ds = d < 10 ? "0\(d)" : "\(d)"
        return "\(y)-\(ms)-\(ds)"
    }
}
