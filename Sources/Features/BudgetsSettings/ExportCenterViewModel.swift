import Foundation
import CoreContracts
import BudgelyLedger
import BudgelyExports
import BudgelyDesignSystem

/// Pure-`Foundation` ViewModel driving the Export Data & Encrypted Backup Center.
///
/// Security invariants:
/// - Never logs, prints, or stores plaintext passphrases in preview/status/error strings.
/// - Validates passphrase length (`>= 8`) and confirmation match before AES-256-GCM encryption.
/// - Verifies zero-sum ledger invariants through `EncryptedBackupService` on encrypt & restore.
@MainActor
public final class ExportCenterViewModel {
    public var csvMode: CSVExportMode
    public private(set) var lastCSVPreview: String?
    public private(set) var lastCSVByteCount: Int = 0

    public var pdfPeriod: PDFReportPeriod
    public private(set) var lastPDFByteCount: Int = 0
    public private(set) var lastPDFData: Data?

    public var passphrase: String = ""
    public var confirmPassphrase: String = ""
    public private(set) var lastEncryptedEnvelope: EncryptedBackupEnvelope?
    public private(set) var lastRestoredSummary: String?

    public private(set) var errorMessage: String?
    public private(set) var statusMessage: String?
    public private(set) var stateVersion: Int = 0
    public var onStateChanged: (@MainActor () -> Void)?

    public let userID: UUID
    public let currency: Currency
    public let localeMode: BudgelyLocaleMode
    public let kdfIterations: Int

    public init(
        userID: UUID,
        currency: Currency = .idr,
        localeMode: BudgelyLocaleMode = .idID,
        csvMode: CSVExportMode = .humanFriendly,
        pdfPeriod: PDFReportPeriod = .monthly(year: 2026, month: 12),
        kdfIterations: Int = EncryptedBackupService.defaultKDFIterations
    ) {
        self.userID = userID
        self.currency = currency
        self.localeMode = localeMode
        self.csvMode = csvMode
        self.pdfPeriod = pdfPeriod
        self.kdfIterations = max(EncryptedBackupService.minimumKDFIterations, kdfIterations)
    }

    /// Generates RFC-4180 UTF-8 CSV (with BOM and formula-injection neutralization).
    @discardableResult
    public func generateCSV(accounts: [AccountDTO], entries: [PostedJournalEntry]) -> Data {
        errorMessage = nil
        let data = CSVExporter.exportData(
            mode: csvMode,
            accounts: accounts,
            entries: entries,
            localeMode: localeMode
        )
        let csvString = CSVExporter.exportCSVString(
            mode: csvMode,
            accounts: accounts,
            entries: entries,
            localeMode: localeMode
        )
        let previewLines = csvString
            .components(separatedBy: "\r\n")
            .filter { !$0.isEmpty }
            .prefix(6)
        lastCSVPreview = previewLines.joined(separator: "\n")
        lastCSVByteCount = data.count
        statusMessage = localeMode == .idID
            ? "CSV siap diekspor (\(data.count) byte)."
            : "CSV ready to export (\(data.count) bytes)."
        notifyStateChanged()
        return data
    }

    /// Generates a deterministic vector `%PDF-1.4` financial summary report.
    @discardableResult
    public func generatePDF(
        accounts: [AccountDTO],
        entries: [PostedJournalEntry],
        budgets: [BudgetRuleDTO] = [],
        generatedAt: Date = Date()
    ) throws -> Data {
        errorMessage = nil
        do {
            let model = try PDFReportGenerator.buildReportModel(
                accounts: accounts,
                entries: entries,
                budgets: budgets,
                currency: currency,
                period: pdfPeriod,
                localeMode: localeMode,
                generatedAt: generatedAt
            )
            let data = PDFReportGenerator.renderPDFData(for: model)
            lastPDFData = data
            lastPDFByteCount = data.count
            statusMessage = localeMode == .idID
                ? "Laporan PDF siap (\(data.count) byte)."
                : "PDF report ready (\(data.count) bytes)."
            notifyStateChanged()
            return data
        } catch {
            errorMessage = localeMode == .idID
                ? "Gagal membuat laporan PDF. Periksa periode laporan."
                : "Failed to generate PDF report. Check report period."
            notifyStateChanged()
            throw error
        }
    }

    /// Validates passphrase match & minimum length, then encrypts a `BackupPayloadV1` envelope.
    /// Zero plaintext secrets are retained in status/error outputs.
    @discardableResult
    public func encryptBackup(
        accounts: [AccountDTO],
        entries: [PostedJournalEntry],
        budgets: [BudgetRuleDTO] = [],
        virtualCards: [VirtualCardMetadataDTO] = [],
        splitGroups: [SplitBillGroupDTO] = [],
        exportedAt: Date = Date()
    ) throws -> EncryptedBackupEnvelope {
        defer {
            passphrase = ""
            confirmPassphrase = ""
        }
        errorMessage = nil
        statusMessage = nil

        guard passphrase.count >= EncryptedBackupService.minimumPassphraseLength else {
            errorMessage = localeMode == .idID
                ? "Kata sandi minimal \(EncryptedBackupService.minimumPassphraseLength) karakter."
                : "Passphrase must be at least \(EncryptedBackupService.minimumPassphraseLength) characters."
            notifyStateChanged()
            throw ExportError.weakPassphrase(minLength: EncryptedBackupService.minimumPassphraseLength)
        }
        guard passphrase == confirmPassphrase else {
            errorMessage = localeMode == .idID
                ? "Konfirmasi kata sandi tidak cocok."
                : "Passphrase confirmation does not match."
            notifyStateChanged()
            throw ExportError.encryptionFailed("Passphrase confirmation mismatch.")
        }

        let payload = BackupPayloadV1(
            backupVersion: EncryptedBackupService.backupVersion,
            exportedAt: exportedAt,
            userID: userID,
            accounts: accounts,
            entries: entries,
            budgets: budgets,
            virtualCards: virtualCards,
            splitGroups: splitGroups
        )

        do {
            let envelope = try EncryptedBackupService.encrypt(
                payload: payload,
                passphrase: passphrase,
                iterations: kdfIterations,
                createdAt: exportedAt
            )
            lastEncryptedEnvelope = envelope
            statusMessage = localeMode == .idID
                ? "Cadangan terenkripsi AES-256-GCM berhasil dibuat."
                : "AES-256-GCM encrypted backup created."
            notifyStateChanged()
            return envelope
        } catch {
            errorMessage = localeMode == .idID
                ? "Gagal mengenkripsi cadangan. Pastikan buku besar seimbang."
                : "Failed to encrypt backup. Ensure ledger entries are balanced."
            notifyStateChanged()
            throw error
        }
    }

    /// Decrypts and validates an encrypted backup envelope. Surfaces clean localized errors on
    /// wrong passphrase or tampering without leaking any secret material.
    @discardableResult
    public func restoreBackup(
        envelope: EncryptedBackupEnvelope,
        passphrase restorePassphrase: String
    ) throws -> BackupPayloadV1 {
        errorMessage = nil
        statusMessage = nil
        lastRestoredSummary = nil

        do {
            let payload = try EncryptedBackupService.decrypt(
                envelope: envelope,
                passphrase: restorePassphrase
            )
            lastRestoredSummary = localeMode == .idID
                ? "Terverifikasi: \(payload.accounts.count) akun, \(payload.entries.count) jurnal, \(payload.virtualCards.count) kartu (tanpa PAN/CVV)."
                : "Verified: \(payload.accounts.count) accounts, \(payload.entries.count) entries, \(payload.virtualCards.count) cards (masked only)."
            statusMessage = localeMode == .idID
                ? "Integritas cadangan terverifikasi."
                : "Backup integrity verified."
            notifyStateChanged()
            return payload
        } catch ExportError.decryptionAuthenticationFailed {
            errorMessage = localeMode == .idID
                ? "Kata sandi salah atau file cadangan telah diubah."
                : "Wrong passphrase or backup file was tampered with."
            notifyStateChanged()
            throw ExportError.decryptionAuthenticationFailed
        } catch {
            errorMessage = localeMode == .idID
                ? "File cadangan tidak valid atau rusak."
                : "Backup file is invalid or corrupted."
            notifyStateChanged()
            throw error
        }
    }

    private func notifyStateChanged() {
        stateVersion += 1
        onStateChanged?()
    }
}
