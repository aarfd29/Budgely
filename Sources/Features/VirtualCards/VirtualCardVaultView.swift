#if canImport(SwiftUI)
import SwiftUI
import CoreContracts
import BudgelyLedger
import BudgelyDesignSystem
import BudgelyMotion3D
import BudgelyComponents

/// Virtual Card Vault (`Kartu Virtual`) SwiftUI view featuring an Apple Wallet–style
/// card stack, 3D flip via `VirtualCard3DView`, fresh Face ID reveal with live 1s countdown loop,
/// external `hideAllRevealed()` reactivity, freeze toggle, real ledger credit utilization bar,
/// and add-card sheet (strictly NO CVV field, filtered `.asset`/`.liability` linked-account Picker).
public struct VirtualCardVaultView: View {
    public let viewModel: VirtualCardVaultViewModel
    public let linkedAccounts: [AccountDTO]
    public let entries: [PostedJournalEntry]
    public let locale: BudgelyLocaleMode

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @State private var isAddSheetPresented: Bool = false
    @State private var selectedLinkedAccountID: UUID?
    @State private var newCardName: String = ""
    @State private var newIssuerName: String = ""
    @State private var newCardholderName: String = ""
    @State private var newLast4: String = ""
    @State private var newExpiryMonth: String = "08"
    @State private var newExpiryYear: String = "2029"
    @State private var newFullNumber: String = ""
    @State private var newVANumber: String = ""
    @State private var addCardErrorMessage: String?
    @State private var refreshRevision: Int = 0

    public init(
        viewModel: VirtualCardVaultViewModel,
        linkedAccounts: [AccountDTO] = [],
        entries: [PostedJournalEntry] = [],
        locale: BudgelyLocaleMode = .idID
    ) {
        self.viewModel = viewModel
        self.linkedAccounts = linkedAccounts
        self.entries = entries
        self.locale = locale
    }

    private var mode: BudgelyColorSchemeMode {
        colorScheme == .dark ? .dark : .light
    }

    private var colors: BudgelyColors {
        BudgelyColors(colorScheme: colorScheme)
    }

    private var eligibleLinkedAccounts: [AccountDTO] {
        linkedAccounts.filter { !$0.isArchived && ($0.type == .asset || $0.type == .liability) }
    }

    public var body: some View {
        let _ = refreshRevision
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.lg)) {
                    securityNoticeBanner

                    if let selected = viewModel.selectedCard {
                        VirtualCard3DView(
                            card: selected,
                            flipState: Binding(
                                get: { viewModel.flipState(for: selected.id) },
                                set: { viewModel.flipStates[selected.id] = $0 }
                            ),
                            mode: mode,
                            revealedFullNumber: viewModel.activeRevealCardID == selected.id ? viewModel.activeRevealText : nil,
                            revealedVirtualAccountNumber: viewModel.activeRevealCardID == selected.id ? viewModel.activeRevealVA : nil,
                            onFlipRequested: {
                                viewModel.toggleFlip(for: selected.id)
                                refreshRevision = viewModel.stateVersion
                            }
                        )

                        cardActionsRow(for: selected)

                        if let utilization = viewModel.creditUtilization(
                            card: selected,
                            currentBalanceMinor: linkedBalanceMinor(for: selected)
                        ) {
                            VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.xs)) {
                                Text(locale == .idID ? "Utilisasi Limit Kredit" : "Credit Utilization")
                                    .font(BudgelyTypography.caption.weight(.semibold))
                                    .foregroundStyle(colors.textSecondary)
                                BudgelyProgressBarView(ratio: utilization, mode: mode, label: "Credit utilization")
                            }
                            .budgelyCardStyle(.standard)
                        }

                        cardStackSelector
                    } else {
                        Text(locale == .idID ? "Belum ada kartu virtual yang ditambahkan." : "No virtual cards added yet.")
                            .font(BudgelyTypography.subheadline)
                            .foregroundStyle(colors.textSecondary)
                            .frame(maxWidth: .infinity)
                            .budgelyCardStyle(.standard)
                    }

                    if let errorMessage = viewModel.lastErrorMessage {
                        Text(errorMessage)
                            .font(BudgelyTypography.caption)
                            .foregroundStyle(colors.semanticExpense)
                    }
                }
                .padding(CGFloat(BudgelySpacing.lg))
            }
            .background(colors.surfaceCanvas.ignoresSafeArea())
            .navigationTitle(locale == .idID ? "Kartu Virtual" : "Virtual Cards")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(locale == .idID ? "Tutup" : "Close") {
                        dismiss()
                    }
                    .budgelyMinTouchTarget()
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        if selectedLinkedAccountID == nil {
                            selectedLinkedAccountID = eligibleLinkedAccounts.first?.id
                        }
                        addCardErrorMessage = nil
                        isAddSheetPresented = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .budgelyMinTouchTarget()
                    .accessibilityLabel(locale == .idID ? "Tambah kartu virtual" : "Add virtual card")
                }
            }
            .sheet(isPresented: $isAddSheetPresented) {
                addCardSheet
            }
            .onAppear {
                viewModel.onRevealStateChanged = {
                    refreshRevision = viewModel.stateVersion
                }
                selectedLinkedAccountID = eligibleLinkedAccounts.first?.id
                refreshRevision = viewModel.stateVersion
            }
            .task {
                await viewModel.loadCards()
                refreshRevision = viewModel.stateVersion
            }
            .task(id: viewModel.activeRevealCardID) {
                guard viewModel.activeRevealCardID != nil else { return }
                while !Task.isCancelled && viewModel.activeRevealCardID != nil {
                    do {
                        try await Task.sleep(for: .seconds(1))
                    } catch {
                        break
                    }
                    guard !Task.isCancelled else { break }
                    await viewModel.tickCountdown()
                    refreshRevision = viewModel.stateVersion
                }
            }
            .onDisappear {
                viewModel.onRevealStateChanged = nil
                Task {
                    await viewModel.hideAllRevealed()
                }
            }
        }
    }

    private func linkedBalanceMinor(for card: VirtualCardMetadataDTO) -> Int64 {
        guard let account = linkedAccounts.first(where: { $0.id == card.linkedAccountID }) else {
            return 0
        }
        let balance = (try? AccountBalanceCalculator.balance(for: account, entries: entries))
        return max(0, balance?.amountMinor ?? 0)
    }

    private var securityNoticeBanner: some View {
        HStack(spacing: CGFloat(BudgelySpacing.sm)) {
            Image(systemName: "lock.shield.fill")
                .foregroundStyle(colors.brandAccent)
            Text(
                locale == .idID
                    ? "Zero PAN penuh & zero CVV di cloud. Data sensitif hanya ada di Keychain lokal dengan auto-hide 30 detik."
                    : "Zero full PAN or CVV in the cloud. Sensitive details stay in device Keychain with a 30s auto-hide."
            )
            .font(BudgelyTypography.caption)
            .foregroundStyle(colors.textSecondary)
        }
        .budgelyCardStyle(.standard, padding: CGFloat(BudgelySpacing.md))
    }

    private func cardActionsRow(for card: VirtualCardMetadataDTO) -> some View {
        HStack(spacing: CGFloat(BudgelySpacing.sm)) {
            Button {
                Task {
                    do {
                        _ = try await viewModel.requestReveal(cardID: card.id)
                        #if canImport(UIKit)
                        BudgelyHaptics.success()
                        #endif
                    } catch {
                        #if canImport(UIKit)
                        BudgelyHaptics.error()
                        #endif
                    }
                    refreshRevision = viewModel.stateVersion
                }
            } label: {
                Text(locale == .idID ? "Reveal (Face ID)" : "Reveal (Face ID)")
                    .font(BudgelyTypography.caption.weight(.bold))
                    .foregroundStyle(colors.brandAccentOnPrimary)
                    .frame(maxWidth: .infinity, minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
                    .background(
                        colors.brandAccent,
                        in: RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill), style: .continuous)
                    )
            }
            .buttonStyle(.plain)

            Button {
                Task {
                    try? await viewModel.toggleFreeze(cardID: card.id)
                    refreshRevision = viewModel.stateVersion
                }
            } label: {
                Text(
                    card.isFrozen
                        ? (locale == .idID ? "Aktifkan" : "Unfreeze")
                        : (locale == .idID ? "Bekukan" : "Freeze")
                )
                .font(BudgelyTypography.caption.weight(.semibold))
                .foregroundStyle(colors.textPrimary)
                .frame(maxWidth: .infinity, minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
                .background(
                    colors.surfaceCard,
                    in: RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill), style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill), style: .continuous)
                        .strokeBorder(colors.borderSubtle, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
        }
    }

    private var cardStackSelector: some View {
        VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.sm)) {
            ForEach(viewModel.cards) { card in
                let isSelected = viewModel.selectedCard?.id == card.id
                Button {
                    viewModel.selectCard(card.id)
                    refreshRevision = viewModel.stateVersion
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(card.displayName)
                                .font(BudgelyTypography.subheadline.weight(.semibold))
                                .foregroundStyle(colors.textPrimary)
                            Text("\(card.issuerName) • \(card.maskedNumber)")
                                .font(BudgelyTypography.caption)
                                .foregroundStyle(colors.textSecondary)
                        }
                        Spacer()
                        if card.isFrozen {
                            Text(locale == .idID ? "BEKU" : "FROZEN")
                                .font(BudgelyTypography.caption.weight(.bold))
                                .foregroundStyle(colors.semanticTransfer)
                        }
                    }
                    .frame(minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
                    .budgelyCardStyle(isSelected ? .elevated : .standard, padding: CGFloat(BudgelySpacing.md))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var addCardSheet: some View {
        NavigationStack {
            Form {
                Section(locale == .idID ? "Akun Terhubung" : "Linked Account") {
                    if eligibleLinkedAccounts.isEmpty {
                        Text(
                            locale == .idID
                                ? "Tambahkan akun aset atau liabilitas terlebih dahulu."
                                : "Add an asset or liability account first."
                        )
                        .font(BudgelyTypography.caption)
                        .foregroundStyle(colors.textSecondary)
                    } else {
                        Picker(
                            locale == .idID ? "Akun" : "Account",
                            selection: $selectedLinkedAccountID
                        ) {
                            Text(locale == .idID ? "Pilih akun..." : "Select account...")
                                .tag(Optional<UUID>.none)
                            ForEach(eligibleLinkedAccounts) { account in
                                Text("\(account.name) (\(account.type.rawValue.capitalized))")
                                    .tag(Optional(account.id))
                            }
                        }
                    }
                }

                Section(locale == .idID ? "Metadata Aman" : "Masked Metadata") {
                    TextField(locale == .idID ? "Nama kartu" : "Card name", text: $newCardName)
                    TextField(locale == .idID ? "Penerbit / Bank" : "Issuer / Bank", text: $newIssuerName)
                    TextField(locale == .idID ? "Nama pemegang kartu" : "Cardholder name", text: $newCardholderName)
                    TextField(locale == .idID ? "4 digit terakhir" : "Last 4 digits", text: $newLast4)
                        .autocorrectionDisabled()
                    HStack {
                        TextField("MM", text: $newExpiryMonth)
                        TextField("YYYY", text: $newExpiryYear)
                    }
                }

                Section(locale == .idID ? "Keychain Lokal (Opsional, Tanpa CVV)" : "Device Keychain (Optional, No CVV)") {
                    sensitiveField(
                        placeholder: locale == .idID ? "Nomor kartu penuh (opsional)" : "Full number (optional)",
                        text: $newFullNumber
                    )
                    sensitiveField(
                        placeholder: locale == .idID ? "Nomor Virtual Account (opsional)" : "Virtual Account number (optional)",
                        text: $newVANumber
                    )
                }

                if let addCardErrorMessage {
                    Section {
                        Text(addCardErrorMessage)
                            .font(BudgelyTypography.caption)
                            .foregroundStyle(colors.semanticExpense)
                    }
                }
            }
            .navigationTitle(locale == .idID ? "Tambah Kartu" : "Add Card")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(locale == .idID ? "Batal" : "Cancel") {
                        isAddSheetPresented = false
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(locale == .idID ? "Simpan" : "Save") {
                        saveNewCard()
                    }
                    .disabled(selectedLinkedAccountID == nil)
                }
            }
        }
    }

    @ViewBuilder
    private func sensitiveField(placeholder: String, text: Binding<String>) -> some View {
        #if os(iOS)
        TextField(placeholder, text: text)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
        #else
        TextField(placeholder, text: text)
            .autocorrectionDisabled()
        #endif
    }

    private func saveNewCard() {
        guard let linkedID = selectedLinkedAccountID else {
            addCardErrorMessage = locale == .idID
                ? "Pilih akun aset atau liabilitas terlebih dahulu."
                : "Please select an asset or liability account."
            return
        }
        let month = Int(newExpiryMonth) ?? 0
        let year = Int(newExpiryYear) ?? 0
        addCardErrorMessage = nil

        Task {
            do {
                _ = try await viewModel.addCard(
                    linkedAccountID: linkedID,
                    displayName: newCardName,
                    issuerName: newIssuerName,
                    cardholderName: newCardholderName.isEmpty ? "Budgely User" : newCardholderName,
                    cardKind: .virtual,
                    network: .visa,
                    last4: newLast4,
                    expiryMonth: month,
                    expiryYear: year,
                    fullNumberDigits: newFullNumber.isEmpty ? nil : newFullNumber,
                    virtualAccountNumber: newVANumber.isEmpty ? nil : newVANumber
                )
                isAddSheetPresented = false
                newCardName = ""
                newIssuerName = ""
                newCardholderName = ""
                newLast4 = ""
                newFullNumber = ""
                newVANumber = ""
                refreshRevision = viewModel.stateVersion
            } catch {
                addCardErrorMessage = viewModel.lastErrorMessage
                refreshRevision = viewModel.stateVersion
            }
        }
    }
}
#endif
