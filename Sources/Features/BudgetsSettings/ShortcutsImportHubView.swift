#if canImport(SwiftUI)
import SwiftUI
import CoreContracts
import BudgelyLedger
import BudgelyPersistence
import BudgelyCaptureAI
import BudgelyCaptureIntents
import BudgelyDesignSystem

/// Guided iOS Shortcuts Setup Wizard (13 Indonesian banks & e-wallets) plus CSV/OFX/PDF
/// statement import hub normalizing timestamps to `Asia/Jakarta` (WIB).
///
/// 100% Apple Sandbox compliant — zero cross-app notification scraping.
public struct ShortcutsImportHubView: View {
    public let stagingViewModel: StagingQueueViewModel
    public let accounts: [AccountDTO]
    public let existingEntries: [PostedJournalEntry]
    public let locale: BudgelyLocaleMode

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @State private var selectedCSVText: String = ""
    @State private var selectedOFXText: String = ""
    @State private var selectedPDFText: String = ""
    @State private var statusBanner: String?
    @State private var selectedPresetID: String?
    @State private var refreshRevision: Int = 0

    public init(
        stagingViewModel: StagingQueueViewModel,
        accounts: [AccountDTO] = [],
        existingEntries: [PostedJournalEntry] = [],
        locale: BudgelyLocaleMode = .idID
    ) {
        self.stagingViewModel = stagingViewModel
        self.accounts = accounts
        self.existingEntries = existingEntries
        self.locale = locale
    }

    private var colors: BudgelyColors {
        BudgelyColors(colorScheme: colorScheme)
    }

    private var presets: [ShortcutsWizardPreset] {
        ShortcutsWizardPreset.allIndonesianPresets
    }

    public var body: some View {
        let _ = refreshRevision
        NavigationStack {
            List {
                sandboxReassuranceSection

                if let statusBanner {
                    Section {
                        Text(statusBanner)
                            .font(BudgelyTypography.caption.weight(.semibold))
                            .foregroundStyle(colors.semanticIncome)
                    }
                }

                Section(
                    locale == .idID
                        ? "Wizard Pintasan Apple (13 Bank & E-Wallet)"
                        : "Apple Shortcuts Wizard (13 Banks & E-Wallets)"
                ) {
                    ForEach(presets) { preset in
                        presetRow(preset)
                    }
                }

                Section(
                    locale == .idID
                        ? "Impor Rekening Koran (CSV / OFX / PDF)"
                        : "Statement Import (CSV / OFX / PDF)"
                ) {
                    csvImportCard
                    ofxImportCard
                    pdfImportCard
                }
            }
            .budgelyInsetGroupedListStyle()
            .scrollContentBackground(.hidden)
            .background(colors.surfaceCanvas.ignoresSafeArea())
            .navigationTitle(locale == .idID ? "Pintasan & Impor" : "Shortcuts & Import")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(locale == .idID ? "Tutup" : "Close") {
                        dismiss()
                    }
                    .budgelyMinTouchTarget()
                }
            }
        }
    }

    private var sandboxReassuranceSection: some View {
        Section {
            HStack(spacing: CGFloat(BudgelySpacing.sm)) {
                Image(systemName: "checkmark.shield.fill")
                    .foregroundStyle(colors.semanticIncome)
                    .font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(
                        locale == .idID
                            ? "100% Patuh Sandbox iOS"
                            : "100% iOS Sandbox Compliant"
                    )
                    .font(BudgelyTypography.subheadline.weight(.semibold))
                    .foregroundStyle(colors.textPrimary)
                    Text(
                        locale == .idID
                            ? "Budgely tidak pernah membaca notifikasi aplikasi lain. Semua alert masuk melalui Apple Shortcuts, VisionKit OCR, atau impor file."
                            : "Budgely never scrapes other apps' notifications. All alerts enter via Apple Shortcuts, VisionKit OCR, or file import."
                    )
                    .font(BudgelyTypography.caption)
                    .foregroundStyle(colors.textSecondary)
                }
            }
        }
    }

    private func presetRow(_ preset: ShortcutsWizardPreset) -> some View {
        let isExpanded = selectedPresetID == preset.id
        return VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.sm)) {
            Button {
                selectedPresetID = isExpanded ? nil : preset.id
                refreshRevision += 1
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(preset.institutionName)
                            .font(BudgelyTypography.headline)
                            .foregroundStyle(colors.textPrimary)
                        Text(preset.channelType.uppercased())
                            .font(BudgelyTypography.caption)
                            .foregroundStyle(colors.textSecondary)
                    }
                    Spacer()
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .foregroundStyle(colors.textSecondary)
                }
                .frame(minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
            }
            .buttonStyle(.plain)

            if isExpanded {
                Text(preset.triggerGuidance)
                    .font(BudgelyTypography.caption)
                    .foregroundStyle(colors.textSecondary)

                ForEach(Array(preset.shortcutSteps.enumerated()), id: \.offset) { idx, step in
                    Text("\(idx + 1). \(step)")
                        .font(BudgelyTypography.caption)
                        .foregroundStyle(colors.textPrimary)
                }

                Button {
                    simulateShortcut(preset)
                } label: {
                    Text(
                        locale == .idID
                            ? "Simulasikan Alert \(preset.institutionName)"
                            : "Simulate \(preset.institutionName) Alert"
                    )
                    .font(BudgelyTypography.caption.weight(.bold))
                    .foregroundStyle(colors.brandAccentOnPrimary)
                    .frame(maxWidth: .infinity, minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
                    .background(
                        colors.brandAccent,
                        in: RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill), style: .continuous)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var csvImportCard: some View {
        VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.sm)) {
            Text("CSV (RFC-4180 • WIB Asia/Jakarta)")
                .font(BudgelyTypography.subheadline.weight(.semibold))
            TextEditor(text: $selectedCSVText)
                .frame(minHeight: 68)
                .overlay(
                    RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill), style: .continuous)
                        .strokeBorder(colors.borderSubtle, lineWidth: 1)
                )
            Button {
                importSampleCSV()
            } label: {
                Text(locale == .idID ? "Impor CSV ke Antrean" : "Import CSV to Queue")
                    .font(BudgelyTypography.caption.weight(.bold))
                    .foregroundStyle(colors.brandAccentOnPrimary)
                    .frame(maxWidth: .infinity, minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
                    .background(
                        colors.brandAccent,
                        in: RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill), style: .continuous)
                    )
            }
            .buttonStyle(.plain)
        }
    }

    private var ofxImportCard: some View {
        VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.sm)) {
            Text("OFX (<STMTTRN>)")
                .font(BudgelyTypography.subheadline.weight(.semibold))
            TextEditor(text: $selectedOFXText)
                .frame(minHeight: 60)
                .overlay(
                    RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill), style: .continuous)
                        .strokeBorder(colors.borderSubtle, lineWidth: 1)
                )
            Button {
                importOFX()
            } label: {
                Text(locale == .idID ? "Impor OFX ke Antrean" : "Import OFX to Queue")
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
    }

    private var pdfImportCard: some View {
        VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.sm)) {
            Text(locale == .idID ? "Teks Rekening Koran PDF (WIB)" : "PDF Statement Text (WIB)")
                .font(BudgelyTypography.subheadline.weight(.semibold))
            TextEditor(text: $selectedPDFText)
                .frame(minHeight: 60)
                .overlay(
                    RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill), style: .continuous)
                        .strokeBorder(colors.borderSubtle, lineWidth: 1)
                )
            Button {
                importPDFText()
            } label: {
                Text(locale == .idID ? "Impor Teks PDF ke Antrean" : "Import PDF Text to Queue")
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
    }

    private func simulateShortcut(_ preset: ShortcutsWizardPreset) {
        let handler = ShortcutCaptureHandler(stagingQueue: stagingViewModel.queueManager)
        let matchedAccount = accounts.first(where: { $0.institutionCode?.lowercased() == preset.institutionCode })
        Task {
            do {
                let staged = try await handler.ingest(
                    text: preset.sampleAlert,
                    userID: stagingViewModel.userID,
                    sourceAccountID: matchedAccount?.id,
                    existingEntries: existingEntries
                )
                await stagingViewModel.refresh()
                let status = staged.status == .possibleDuplicate
                    ? (locale == .idID ? " (duplikat terdeteksi)" : " (duplicate flagged)")
                    : ""
                statusBanner = (locale == .idID ? "Masuk Antrean Review: " : "Staged: ") + staged.merchant + status
                #if canImport(UIKit)
                BudgelyHaptics.success()
                #endif
            } catch {
                statusBanner = locale == .idID ? "Simulasi alert gagal." : "Alert simulation failed."
            }
            refreshRevision += 1
        }
    }

    private func importSampleCSV() {
        let payload = selectedCSVText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Tanggal,Keterangan,Jumlah\n29/12/2026,KOPI KENANGAN,-35000"
            : selectedCSVText
        let mapping = BankAlertTemplateParser.builtInCatalog.csvPresets.first ?? StatementColumnMapping(
            id: "bca_csv",
            institutionName: "BCA",
            dateColumn: "Tanggal",
            descriptionColumn: "Keterangan",
            amountColumn: "Jumlah",
            currencyCode: "IDR",
            dateFormat: "dd/MM/yyyy",
            timezoneIdentifier: "Asia/Jakarta",
            decimalSeparator: ".",
            groupingSeparator: ","
        )
        Task {
            do {
                let staged = try await stagingViewModel.enqueueImportedCSV(
                    payload,
                    mapping: mapping,
                    accountID: accounts.first(where: { $0.type == .asset })?.id,
                    existingEntries: existingEntries
                )
                statusBanner = locale == .idID
                    ? "\(staged.count) baris CSV masuk Antrean Review."
                    : "\(staged.count) CSV rows staged for review."
            } catch {
                statusBanner = stagingViewModel.lastErrorMessage
            }
            refreshRevision += 1
        }
    }

    private func importOFX() {
        let payload = selectedOFXText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !payload.isEmpty else {
            statusBanner = locale == .idID ? "Tempel teks OFX terlebih dahulu." : "Paste OFX text first."
            refreshRevision += 1
            return
        }
        Task {
            do {
                let staged = try await stagingViewModel.enqueueImportedOFX(
                    payload,
                    accountID: accounts.first(where: { $0.type == .asset })?.id,
                    existingEntries: existingEntries
                )
                statusBanner = locale == .idID
                    ? "\(staged.count) transaksi OFX masuk Antrean Review."
                    : "\(staged.count) OFX items staged for review."
            } catch {
                statusBanner = stagingViewModel.lastErrorMessage
            }
            refreshRevision += 1
        }
    }

    private func importPDFText() {
        let payload = selectedPDFText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !payload.isEmpty else {
            statusBanner = locale == .idID ? "Tempel teks PDF terlebih dahulu." : "Paste PDF text first."
            refreshRevision += 1
            return
        }
        Task {
            do {
                let staged = try await stagingViewModel.enqueueImportedPDFText(
                    payload,
                    accountID: accounts.first(where: { $0.type == .asset })?.id,
                    existingEntries: existingEntries
                )
                statusBanner = locale == .idID
                    ? "\(staged.count) baris PDF masuk Antrean Review."
                    : "\(staged.count) PDF rows staged for review."
            } catch {
                statusBanner = stagingViewModel.lastErrorMessage
            }
            refreshRevision += 1
        }
    }
}
#endif
