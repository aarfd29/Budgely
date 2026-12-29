import Foundation
import CoreContracts
import BudgelyCaptureAI
#if canImport(UIKit) && canImport(UniformTypeIdentifiers)
import UIKit
import UniformTypeIdentifiers
#endif

/// Supported payload types handed off from the iOS Share Extension into Budgely's Staging Queue.
public enum SharedPayloadKind: String, Sendable, Equatable, Hashable, CaseIterable {
    case receiptOCRText
    case csvStatement
    case ofxStatement
    case pdfStatementText
}

/// Pure-`Foundation` coordinator ingesting receipts and statements shared via the iOS Share Sheet.
///
/// Enforces mandatory redaction (`SensitiveTextRedactor`), labels OCR receipts with
/// `channel: .ocrShareExtension`, and stages every draft inside `StagingQueueManager`.
public actor ShareReceiptIngestionCoordinator {
    private let ocrParser: ReceiptOCRParser
    private let statementImporter: StatementImporter
    private let stagingQueue: StagingQueueManager

    public init(
        ocrParser: ReceiptOCRParser = ReceiptOCRParser(),
        statementImporter: StatementImporter = StatementImporter(),
        stagingQueue: StagingQueueManager = StagingQueueManager()
    ) {
        self.ocrParser = ocrParser
        self.statementImporter = statementImporter
        self.stagingQueue = stagingQueue
    }

    /// Ingests raw OCR text from a shared receipt image or digital screenshot.
    public func ingestSharedReceiptText(
        _ rawText: String,
        userID: UUID,
        defaultCurrency: Currency = .idr,
        fallbackOccurredAt: Date = Date(),
        sourceAccountID: UUID? = nil,
        existingEntries: [PostedJournalEntry] = []
    ) async throws -> CapturedTransactionDraft {
        let draft = try ocrParser.parse(
            rawText: rawText,
            userID: userID,
            channel: .ocrShareExtension,
            defaultCurrency: defaultCurrency,
            fallbackOccurredAt: fallbackOccurredAt,
            sourceAccountID: sourceAccountID
        )
        return await stagingQueue.enqueue(draft, existingEntries: existingEntries)
    }

    /// Ingests a shared CSV statement string using the specified `StatementColumnMapping`.
    public func ingestSharedCSV(
        _ csvText: String,
        mapping: StatementColumnMapping,
        userID: UUID,
        accountID: UUID? = nil,
        accountHint: String? = nil,
        existingEntries: [PostedJournalEntry] = []
    ) async throws -> [CapturedTransactionDraft] {
        let drafts = try statementImporter.importCSV(
            csvText,
            mapping: mapping,
            userID: userID,
            accountID: accountID,
            accountHint: accountHint
        )
        var staged: [CapturedTransactionDraft] = []
        staged.reserveCapacity(drafts.count)
        for draft in drafts {
            staged.append(await stagingQueue.enqueue(draft, existingEntries: existingEntries))
        }
        return staged
    }

    /// Ingests a shared OFX statement string (`<STMTTRN>` blocks).
    public func ingestSharedOFX(
        _ ofxText: String,
        userID: UUID,
        defaultCurrency: Currency = .idr,
        accountID: UUID? = nil,
        accountHint: String? = nil,
        existingEntries: [PostedJournalEntry] = []
    ) async throws -> [CapturedTransactionDraft] {
        let drafts = try statementImporter.importOFX(
            ofxText,
            userID: userID,
            defaultCurrency: defaultCurrency,
            accountID: accountID,
            accountHint: accountHint
        )
        var staged: [CapturedTransactionDraft] = []
        staged.reserveCapacity(drafts.count)
        for draft in drafts {
            staged.append(await stagingQueue.enqueue(draft, existingEntries: existingEntries))
        }
        return staged
    }

    /// Ingests extracted text from a shared PDF bank statement.
    public func ingestSharedPDFText(
        _ pdfText: String,
        userID: UUID,
        currency: Currency = .idr,
        timezoneIdentifier: String = "Asia/Jakarta",
        accountID: UUID? = nil,
        accountHint: String? = nil,
        existingEntries: [PostedJournalEntry] = []
    ) async throws -> [CapturedTransactionDraft] {
        let drafts = try statementImporter.importPDFText(
            pdfText,
            userID: userID,
            currency: currency,
            timezoneIdentifier: timezoneIdentifier,
            accountID: accountID,
            accountHint: accountHint
        )
        var staged: [CapturedTransactionDraft] = []
        staged.reserveCapacity(drafts.count)
        for draft in drafts {
            staged.append(await stagingQueue.enqueue(draft, existingEntries: existingEntries))
        }
        return staged
    }

    /// Returns all pending drafts staged by this coordinator.
    public func pendingDrafts() async -> [CapturedTransactionDraft] {
        await stagingQueue.pendingDrafts()
    }
}

#if canImport(UIKit) && canImport(UniformTypeIdentifiers)
/// Minimal `UTType` detection helper mapping iOS Share Sheet attachments to `SharedPayloadKind`.
public enum SharedAttachmentTypeDetector: Sendable {
    public static func detectKind(for utType: UTType) -> SharedPayloadKind? {
        if utType.conforms(to: .commaSeparatedText) {
            return .csvStatement
        }
        if utType.conforms(to: .pdf) {
            return .pdfStatementText
        }
        if utType.identifier.lowercased().hasSuffix("ofx") || utType.preferredFilenameExtension?.lowercased() == "ofx" {
            return .ofxStatement
        }
        if utType.conforms(to: .image) || utType.conforms(to: .plainText) {
            return .receiptOCRText
        }
        return nil
    }
}
#endif
