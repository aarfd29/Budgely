#if canImport(SwiftUI)
import SwiftUI
import CoreContracts
import BudgelyExports
import BudgelyDesignSystem

/// Export Data & Encrypted Backup Center following Apple HIG `.insetGrouped` layout.
///
/// Sections:
/// - **CSV Export**: Human-Friendly vs Double-Entry Accountant (formula-injection protected)
/// - **PDF Report**: Monthly / Yearly vector `%PDF-1.4` summary
/// - **Encrypted JSON Backup & Restore**: AES-256-GCM + PBKDF2 with `SecureField` passphrase inputs
public struct ExportCenterHubView: View {
    public let viewModel: ExportCenterViewModel
    public let accounts: [AccountDTO]
    public let entries: [PostedJournalEntry]
    public let budgets: [BudgetRuleDTO]
    public let virtualCards: [VirtualCardMetadataDTO]
    public let splitGroups: [SplitBillGroupDTO]

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @State private var csvModeSelection: CSVExportMode = .humanFriendly
    @State private var isYearlyPDF: Bool = false
    @State private var reportYear: Int = 2026
    @State private var reportMonth: Int = 12
    @State private var passphraseInput: String = ""
    @State private var confirmPassphraseInput: String = ""
    @State private var restorePassphraseInput: String = ""
    @State private var refreshRevision: Int = 0

    public init(
        viewModel: ExportCenterViewModel,
        accounts: [AccountDTO] = [],
        entries: [PostedJournalEntry] = [],
        budgets: [BudgetRuleDTO] = [],
        virtualCards: [VirtualCardMetadataDTO] = [],
        splitGroups: [SplitBillGroupDTO] = []
    ) {
        self.viewModel = viewModel
        self.accounts = accounts
        self.entries = entries
        self.budgets = budgets
        self.virtualCards = virtualCards
        self.splitGroups = splitGroups
    }

    private var colors: BudgelyColors {
        BudgelyColors(colorScheme: colorScheme)
    }

    private var locale: BudgelyLocaleMode {
        viewModel.localeMode
    }

    public var body: some View {
        let _ = refreshRevision
        NavigationStack {
            List {
                if let statusMessage = viewModel.statusMessage {
                    Section {
                        Text(statusMessage)
                            .font(BudgelyTypography.caption.weight(.semibold))
                            .foregroundStyle(colors.semanticIncome)
                    }
                }
                if let errorMessage = viewModel.errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(BudgelyTypography.caption.weight(.semibold))
                            .foregroundStyle(colors.semanticExpense)
                    }
                }

                csvSection
                pdfSection
                encryptedBackupSection
            }
            .budgelyInsetGroupedListStyle()
            .scrollContentBackground(.hidden)
            .background(colors.surfaceCanvas.ignoresSafeArea())
            .navigationTitle(locale == .idID ? "Ekspor & Cadangan" : "Export & Backup")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(locale == .idID ? "Tutup" : "Close") {
                        dismiss()
                    }
                    .budgelyMinTouchTarget()
                }
            }
            .onAppear {
                csvModeSelection = viewModel.csvMode
                switch viewModel.pdfPeriod {
                case let .monthly(year, month):
                    isYearlyPDF = false
                    reportYear = year
                    reportMonth = month
                case let .yearly(year):
                    isYearlyPDF = true
                    reportYear = year
                }
                viewModel.onStateChanged = {
                    refreshRevision = viewModel.stateVersion
                }
            }
            .onDisappear {
                viewModel.onStateChanged = nil
                passphraseInput = ""
                confirmPassphraseInput = ""
                restorePassphraseInput = ""
            }
        }
    }

    private var csvSection: some View {
        Section("CSV (RFC-4180 • Anti Formula Injection)") {
            Picker(locale == .idID ? "Mode CSV" : "CSV Mode", selection: $csvModeSelection) {
                Text(locale == .idID ? "Ramah Pengguna" : "Human-Friendly")
                    .tag(CSVExportMode.humanFriendly)
                Text(locale == .idID ? "Akuntan Double-Entry" : "Double-Entry Accountant")
                    .tag(CSVExportMode.doubleEntryAccountant)
            }
            .onChange(of: csvModeSelection) { _, newValue in
                viewModel.csvMode = newValue
            }

            Button {
                viewModel.csvMode = csvModeSelection
                _ = viewModel.generateCSV(accounts: accounts, entries: entries)
                refreshRevision = viewModel.stateVersion
            } label: {
                Text(locale == .idID ? "Buat File CSV" : "Generate CSV")
                    .font(BudgelyTypography.subheadline.weight(.bold))
                    .foregroundStyle(colors.brandAccentOnPrimary)
                    .frame(maxWidth: .infinity, minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
                    .background(
                        colors.brandAccent,
                        in: RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill), style: .continuous)
                    )
            }
            .buttonStyle(.plain)

            if let preview = viewModel.lastCSVPreview {
                VStack(alignment: .leading, spacing: 4) {
                    Text(locale == .idID ? "Pratinjau (\(viewModel.lastCSVByteCount) byte)" : "Preview (\(viewModel.lastCSVByteCount) bytes)")
                        .font(BudgelyTypography.caption.weight(.semibold))
                        .foregroundStyle(colors.textSecondary)
                    Text(preview)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(colors.textPrimary)
                        .lineLimit(6)
                }
            }
        }
    }

    private var pdfSection: some View {
        Section(locale == .idID ? "Laporan PDF (%PDF-1.4)" : "PDF Report (%PDF-1.4)") {
            Picker(locale == .idID ? "Periode" : "Period", selection: $isYearlyPDF) {
                Text(locale == .idID ? "Bulanan" : "Monthly").tag(false)
                Text(locale == .idID ? "Tahunan" : "Yearly").tag(true)
            }
            .pickerStyle(.segmented)

            HStack {
                Stepper(
                    locale == .idID ? "Tahun: \(reportYear)" : "Year: \(reportYear)",
                    value: $reportYear,
                    in: 2020...2099
                )
            }
            if !isYearlyPDF {
                Stepper(
                    locale == .idID ? "Bulan: \(reportMonth)" : "Month: \(reportMonth)",
                    value: $reportMonth,
                    in: 1...12
                )
            }

            Button {
                viewModel.pdfPeriod = isYearlyPDF
                    ? .yearly(year: reportYear)
                    : .monthly(year: reportYear, month: reportMonth)
                _ = try? viewModel.generatePDF(accounts: accounts, entries: entries, budgets: budgets)
                refreshRevision = viewModel.stateVersion
            } label: {
                Text(locale == .idID ? "Buat Laporan PDF" : "Generate PDF Report")
                    .font(BudgelyTypography.subheadline.weight(.semibold))
                    .foregroundStyle(colors.textPrimary)
                    .frame(maxWidth: .infinity, minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
                    .background(
                        colors.surfaceElevated,
                        in: RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill), style: .continuous)
                    )
            }
            .buttonStyle(.plain)

            if viewModel.lastPDFByteCount > 0 {
                Text(
                    locale == .idID
                        ? "PDF vektor siap (\(viewModel.lastPDFByteCount) byte)."
                        : "Vector PDF ready (\(viewModel.lastPDFByteCount) bytes)."
                )
                .font(BudgelyTypography.caption)
                .foregroundStyle(colors.textSecondary)
            }
        }
    }

    private var encryptedBackupSection: some View {
        Section(locale == .idID ? "Cadangan JSON Terenkripsi (AES-256-GCM)" : "Encrypted JSON Backup (AES-256-GCM)") {
            SecureField(
                locale == .idID ? "Kata sandi (min. 8 karakter)" : "Passphrase (min. 8 chars)",
                text: $passphraseInput
            )
            SecureField(
                locale == .idID ? "Konfirmasi kata sandi" : "Confirm passphrase",
                text: $confirmPassphraseInput
            )

            Button {
                viewModel.passphrase = passphraseInput
                viewModel.confirmPassphrase = confirmPassphraseInput
                if (try? viewModel.encryptBackup(
                    accounts: accounts,
                    entries: entries,
                    budgets: budgets,
                    virtualCards: virtualCards,
                    splitGroups: splitGroups
                )) != nil {
                    passphraseInput = ""
                    confirmPassphraseInput = ""
                    #if canImport(UIKit)
                    BudgelyHaptics.success()
                    #endif
                }
                refreshRevision = viewModel.stateVersion
            } label: {
                Label(
                    locale == .idID ? "Enkripsi & Buat Cadangan" : "Encrypt & Create Backup",
                    systemImage: "lock.fill"
                )
                .font(BudgelyTypography.subheadline.weight(.bold))
                .foregroundStyle(colors.brandAccentOnPrimary)
                .frame(maxWidth: .infinity, minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
                .background(
                    colors.brandAccent,
                    in: RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill), style: .continuous)
                )
            }
            .buttonStyle(.plain)

            if let envelope = viewModel.lastEncryptedEnvelope {
                Text(
                    locale == .idID
                        ? "Tersedia: \(envelope.cipher) • \(envelope.kdf) (\(envelope.kdfIterations)x)"
                        : "Ready: \(envelope.cipher) • \(envelope.kdf) (\(envelope.kdfIterations)x)"
                )
                .font(BudgelyTypography.caption)
                .foregroundStyle(colors.textSecondary)

                SecureField(
                    locale == .idID ? "Kata sandi untuk verifikasi pulih" : "Passphrase to verify restore",
                    text: $restorePassphraseInput
                )

                Button {
                    _ = try? viewModel.restoreBackup(envelope: envelope, passphrase: restorePassphraseInput)
                    restorePassphraseInput = ""
                    refreshRevision = viewModel.stateVersion
                } label: {
                    Text(locale == .idID ? "Verifikasi & Uji Pulihkan" : "Verify & Test Restore")
                        .font(BudgelyTypography.caption.weight(.semibold))
                        .foregroundStyle(colors.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
                        .background(
                            colors.surfaceElevated,
                            in: RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill), style: .continuous)
                        )
                }
                .buttonStyle(.plain)
            }

            if let summary = viewModel.lastRestoredSummary {
                Text(summary)
                    .font(BudgelyTypography.caption.weight(.medium))
                    .foregroundStyle(colors.semanticIncome)
            }
        }
    }
}
#endif
