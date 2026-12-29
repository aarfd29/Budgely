import Foundation
import CoreContracts
import BudgelyLedger
import BudgelyDesignSystem

/// RFC-4180 UTF-8 (with BOM) CSV exporter featuring spreadsheet formula-injection neutralization
/// and zero floating-point monetary arithmetic.
public enum CSVExporter: Sendable {
    /// UTF-8 Byte Order Mark ensuring Excel and Google Sheets decode Indonesian/Unicode text cleanly.
    public static let utf8BOM = "\u{FEFF}"

    private static let dangerousLeadingCharacters: Set<Character> = ["=", "+", "-", "@", "\t", "\r"]

    /// Neutralizes spreadsheet formula injection (CWE-1236) by prefixing `'` to any cell whose
    /// raw OR leading-whitespace-trimmed first character is `=`, `+`, `-`, `@`, `\t`, or `\r`.
    public static func sanitizeFormulaInjection(_ value: String) -> String {
        guard let rawFirst = value.first else {
            return value
        }
        if dangerousLeadingCharacters.contains(rawFirst) {
            return "'\(value)"
        }
        let trimmed = value.drop { $0 == " " || $0 == "\t" || $0 == "\r" || $0 == "\n" }
        if let trimmedFirst = trimmed.first, dangerousLeadingCharacters.contains(trimmedFirst) {
            return "'\(value)"
        }
        return value
    }

    /// Escapes a single cell for RFC-4180 compliance after applying formula-injection neutralization.
    public static func escapeField(_ value: String) -> String {
        let neutralized = sanitizeFormulaInjection(value)
        if neutralized.contains(",")
            || neutralized.contains("\"")
            || neutralized.contains("\r")
            || neutralized.contains("\n")
        {
            let doubledQuotes = neutralized.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"\(doubledQuotes)\""
        }
        return neutralized
    }

    /// Encodes headers and rows into an RFC-4180 CRLF-terminated CSV string (without BOM).
    public static func encodeCSV(headers: [String], rows: [[String]]) -> String {
        var lines: [String] = []
        lines.reserveCapacity(rows.count + 1)
        lines.append(headers.map(escapeField).joined(separator: ","))
        for row in rows {
            lines.append(row.map(escapeField).joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    /// Exports ledger accounts and immutable posted entries as UTF-8 CSV data with BOM.
    public static func exportData(
        mode: CSVExportMode,
        accounts: [AccountDTO],
        entries: [PostedJournalEntry],
        localeMode: BudgelyLocaleMode = .idID
    ) -> Data {
        let content = utf8BOM + exportCSVString(
            mode: mode,
            accounts: accounts,
            entries: entries,
            localeMode: localeMode
        )
        return Data(content.utf8)
    }

    /// Exports ledger accounts and immutable posted entries as an RFC-4180 CSV string (without BOM).
    public static func exportCSVString(
        mode: CSVExportMode,
        accounts: [AccountDTO],
        entries: [PostedJournalEntry],
        localeMode: BudgelyLocaleMode = .idID
    ) -> String {
        let accountsByID = Dictionary(
            accounts.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        let sortedEntries = entries.sorted { lhs, rhs in
            if lhs.occurredAt != rhs.occurredAt {
                return lhs.occurredAt < rhs.occurredAt
            }
            return lhs.id.uuidString < rhs.id.uuidString
        }

        switch mode {
        case .humanFriendly:
            let headers = [
                "date",
                "memo",
                "type",
                "formatted_amount",
                "currency",
                "primary_account",
                "category",
                "source",
                "status",
            ]
            let rows = sortedEntries.map { entry in
                buildHumanFriendlyRow(
                    entry: entry,
                    accountsByID: accountsByID,
                    localeMode: localeMode
                )
            }
            return encodeCSV(headers: headers, rows: rows)

        case .doubleEntryAccountant:
            let headers = [
                "entry_id",
                "occurred_at",
                "posted_at",
                "memo",
                "source",
                "status",
                "reversal_of_id",
                "line_id",
                "account_id",
                "account_name",
                "account_type",
                "side",
                "amount_minor",
                "currency",
                "base_currency",
                "base_amount_minor",
                "fx_rate",
            ]
            var rows: [[String]] = []
            for entry in sortedEntries {
                let occurredAtText = formatISO8601(entry.occurredAt)
                let postedAtText = formatISO8601(entry.postedAt)
                let reversalIDText = entry.reversalOfID?.uuidString ?? ""

                for line in entry.lines {
                    let account = accountsByID[line.accountID]
                    let accountName = account?.name ?? "Unknown Account"
                    let accountType = account?.type.rawValue ?? "unknown"
                    let fxRateString = formatDecimalExact(line.fxSnapshot.fxRate)

                    rows.append([
                        entry.id.uuidString,
                        occurredAtText,
                        postedAtText,
                        entry.memo,
                        entry.source.rawValue,
                        entry.status.rawValue,
                        reversalIDText,
                        line.id.uuidString,
                        line.accountID.uuidString,
                        accountName,
                        accountType,
                        line.side.rawValue,
                        String(line.amount.amountMinor),
                        line.amount.currency.code,
                        line.fxSnapshot.baseCurrency.code,
                        String(line.fxSnapshot.baseAmountMinor),
                        fxRateString,
                    ])
                }
            }
            return encodeCSV(headers: headers, rows: rows)
        }
    }

    // MARK: - Private Helpers

    private static func buildHumanFriendlyRow(
        entry: PostedJournalEntry,
        accountsByID: [UUID: AccountDTO],
        localeMode: BudgelyLocaleMode
    ) -> [String] {
        let expenseLines = entry.lines.filter { accountsByID[$0.accountID]?.type == .expense }
        let incomeLines = entry.lines.filter { accountsByID[$0.accountID]?.type == .income }
        let assetLines = entry.lines.filter { accountsByID[$0.accountID]?.type == .asset }
        let liabilityLines = entry.lines.filter { accountsByID[$0.accountID]?.type == .liability }

        let typeLabel: String
        let primaryAccountName: String
        let categoryName: String
        let displayMoney: Money

        if entry.source == .reversal {
            typeLabel = "reversal"
            let firstLine = entry.lines.first
            primaryAccountName = firstLine.flatMap { accountsByID[$0.accountID]?.name } ?? ""
            categoryName = expenseLines.first.flatMap { accountsByID[$0.accountID]?.name }
                ?? incomeLines.first.flatMap { accountsByID[$0.accountID]?.name }
                ?? ""
            displayMoney = firstLine?.amount ?? .zero(.idr)
        } else if !expenseLines.isEmpty {
            typeLabel = "expense"
            let primaryLine = assetLines.first(where: { $0.side == .credit })
                ?? liabilityLines.first(where: { $0.side == .credit })
                ?? entry.lines.first(where: { $0.side == .credit })
            primaryAccountName = primaryLine.flatMap { accountsByID[$0.accountID]?.name } ?? ""
            categoryName = expenseLines
                .compactMap { accountsByID[$0.accountID]?.name }
                .joined(separator: " / ")
            let totalMinor = expenseLines.reduce(Int64(0)) { sum, line in
                line.side == .debit ? (sum &+ line.amount.amountMinor) : (sum &- line.amount.amountMinor)
            }
            let currency = expenseLines.first?.amount.currency ?? primaryLine?.amount.currency ?? .idr
            displayMoney = Money(amountMinor: totalMinor, currency: currency)
        } else if !incomeLines.isEmpty {
            typeLabel = "income"
            let primaryLine = assetLines.first(where: { $0.side == .debit })
                ?? entry.lines.first(where: { $0.side == .debit })
            primaryAccountName = primaryLine.flatMap { accountsByID[$0.accountID]?.name } ?? ""
            categoryName = incomeLines
                .compactMap { accountsByID[$0.accountID]?.name }
                .joined(separator: " / ")
            let totalMinor = incomeLines.reduce(Int64(0)) { sum, line in
                line.side == .credit ? (sum &+ line.amount.amountMinor) : (sum &- line.amount.amountMinor)
            }
            let currency = incomeLines.first?.amount.currency ?? primaryLine?.amount.currency ?? .idr
            displayMoney = Money(amountMinor: totalMinor, currency: currency)
        } else {
            // Inter-account asset-to-asset transfer or receivable/payable settlement
            typeLabel = "transfer"
            let fromLine = entry.lines.first(where: { $0.side == .credit })
            let toLine = entry.lines.first(where: { $0.side == .debit })
            primaryAccountName = fromLine.flatMap { accountsByID[$0.accountID]?.name } ?? ""
            categoryName = toLine.flatMap { accountsByID[$0.accountID]?.name } ?? ""
            displayMoney = toLine?.amount ?? fromLine?.amount ?? .zero(.idr)
        }

        let formattedAmount = BudgelyMoneyFormatter.format(displayMoney, locale: localeMode)

        return [
            formatISO8601(entry.occurredAt),
            entry.memo,
            typeLabel,
            formattedAmount,
            displayMoney.currency.code,
            primaryAccountName,
            categoryName,
            entry.source.rawValue,
            entry.status.rawValue,
        ]
    }

    private static func formatISO8601(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    private static func formatDecimalExact(_ value: Decimal) -> String {
        var copy = value
        return NSDecimalString(&copy, Locale(identifier: "en_US_POSIX"))
    }
}
