import XCTest
import Foundation
import CoreContracts
import BudgelyCaptureAI
import BudgelyCaptureIntents
import BudgelyShareExtension

final class OCRAlertAndStatementTests: XCTestCase {
    private let userID = UUID(uuidString: "11111111-1111-7111-8111-111111111111")!

    // MARK: - BankAlertTemplateParser & JSON Catalog

    func testAll13IndonesianInstitutionsInJSONCatalogMatchSampleAlerts() throws {
        // Locate Resources/ParserTemplates/indonesia_bank_alert_templates.json relative to source file.
        let thisFileURL = URL(fileURLWithPath: #filePath)
        let repoRootURL = thisFileURL
            .deletingLastPathComponent() // CaptureAITests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // Budgely
        let jsonURL = repoRootURL
            .appendingPathComponent("Resources")
            .appendingPathComponent("ParserTemplates")
            .appendingPathComponent("indonesia_bank_alert_templates.json")

        let catalog = try BankAlertTemplateParser.loadCatalog(from: jsonURL)
        XCTAssertEqual(catalog.version, "1.0.0")
        XCTAssertGreaterThanOrEqual(catalog.csvPresets.count, 4)

        let parser = BankAlertTemplateParser(catalog: catalog)
        let errors = parser.validateCatalog()
        XCTAssertTrue(errors.isEmpty, "Catalog validation errors: \(errors)")

        let requiredCodes: Set<String> = [
            "bca", "mandiri", "bri", "bni", "jago", "seabank", "jenius", "permata",
            "gopay", "ovo", "dana", "shopeepay", "linkaja",
        ]
        let foundCodes = Set(catalog.templates.map { $0.institutionCode })
        XCTAssertTrue(requiredCodes.isSubset(of: foundCodes))

        // Verify every template parses into a clean, redacted draft.
        for template in catalog.templates {
            let draft = try parser.parse(template.sampleAlert, userID: userID)
            XCTAssertGreaterThan(draft.amountMinor, 0, "Template \(template.id) extracted 0 amount")
            XCTAssertEqual(draft.channel, .appleShortcut)
            XCTAssertFalse(draft.externalFingerprint.isEmpty)
            XCTAssertFalse(draft.redactedSnippet.contains("123456"), "OTP leaked in \(template.id)")
            XCTAssertFalse(draft.redactedSnippet.contains("1234567890"), "Account number leaked in \(template.id)")
        }

        // Also validate built-in fallback catalog.
        let builtInParser = BankAlertTemplateParser()
        XCTAssertTrue(builtInParser.validateCatalog().isEmpty)
    }

    func testShortcutsWizardCoversAll13InstitutionsAndFallbackHandler() async throws {
        XCTAssertEqual(ShortcutsWizardPreset.allIndonesianPresets.count, 13)
        let handler = ShortcutCaptureHandler()

        // Template match path
        let bca = try await handler.ingest(
            text: "BCA: Transaksi Debit Rp 125.000,00 di KOPI KENANGAN pada 29/12/2026 10:15.",
            userID: userID
        )
        XCTAssertEqual(bca.amountMinor, 125_000)
        XCTAssertEqual(bca.sourceAccountHint, "bca")
        XCTAssertEqual(bca.channel, .appleShortcut)

        // NLP fallback path
        let nlp = try await handler.ingest(text: "kopi 35rb pakai gopay", userID: userID)
        XCTAssertEqual(nlp.amountMinor, 35_000)
        XCTAssertEqual(nlp.sourceAccountHint, "gopay")
        XCTAssertEqual(nlp.channel, .appleShortcut)
    }

    // MARK: - ReceiptOCRParser

    func testNoisyIndonesianReceiptWithPPNServiceAndDiscount() throws {
        let receipt = """
        === STRUK ===
        KOPI KENANGAN SENOPATI
        Jl. Senopati No. 12, Jakarta
        NPWP 01.234.567.8-011.000
        29/12/2026 10:15 WIB
        ----------------------------
        2x Kopi Susu Mantan 44.000
        Croissant Butter 26.000
        Air Mineral 10.000
        ----------------------------
        SUBTOTAL 80.000
        SERVICE CHARGE 5% 4.000
        PPN 11% 9.240
        DISKON PROMO -3.240
        GRAND TOTAL Rp 90.000
        QRIS GOPAY 4111 1111 1111 1234
        OTP 654321
        Terima kasih!
        """

        let parser = ReceiptOCRParser()
        let draft = try parser.parse(rawText: receipt, userID: userID)

        XCTAssertEqual(draft.merchant, "KOPI KENANGAN SENOPATI")
        XCTAssertEqual(draft.lineItems.count, 3)
        XCTAssertEqual(draft.subtotalMinor, 80_000)
        XCTAssertEqual(draft.serviceChargeMinor, 4_000)
        XCTAssertEqual(draft.taxMinor, 9_240)
        XCTAssertEqual(draft.discountMinor, 3_240)
        XCTAssertEqual(draft.amountMinor, 90_000) // GRAND TOTAL, not subtotal!
        XCTAssertEqual(draft.sourceAccountHint, "gopay")
        XCTAssertFalse(draft.isLowConfidence)
        XCTAssertGreaterThanOrEqual(draft.confidenceBps, 9_000)
        XCTAssertTrue(draft.redactedSnippet.contains("****1234"))
        XCTAssertTrue(draft.redactedSnippet.contains("[REDACTED]"))
        XCTAssertFalse(draft.redactedSnippet.contains("654321"))
    }

    func testShareExtensionCoordinatorStagesOCRShareChannel() async throws {
        let coordinator = ShareReceiptIngestionCoordinator()
        let draft = try await coordinator.ingestSharedReceiptText(
            """
            WARUNG NUSANTARA
            29/12/2026 12:00 WIB
            Nasi Goreng 35.000
            TOTAL Rp 35.000
            BCA Debit 4532-0151-1283-0366
            """,
            userID: userID
        )
        XCTAssertEqual(draft.channel, .ocrShareExtension)
        XCTAssertEqual(draft.amountMinor, 35_000)
        XCTAssertTrue(draft.redactedSnippet.contains("****0366"))
    }

    // MARK: - StatementImporter (CSV, OFX, PDF)

    func testRFC4180CSVImportWithIndonesianTimezonesAndRedaction() throws {
        let csv = "\u{FEFF}Tanggal,Keterangan,Jumlah\r\n" +
            "29/12/2026 10:15 WIB,\"Kopi Kenangan, Senopati\"\" HQ\",-35000.00\r\n" +
            "\r\n" +
            "29/12/2026 14:30 WITA,\"Transfer masuk rek 1234567890\",8000000.00\r\n" +
            "29/12/2026 18:00 WIT,\"ShopeePay, Belanja\",-125000.00\r\n"

        let mapping = StatementColumnMapping(
            id: "bca_test",
            institutionName: "BCA",
            dateColumn: "Tanggal",
            descriptionColumn: "Keterangan",
            amountColumn: "Jumlah",
            currencyCode: "IDR",
            dateFormat: "dd/MM/yyyy HH:mm",
            timezoneIdentifier: "Asia/Jakarta",
            decimalSeparator: ".",
            groupingSeparator: ","
        )

        let importer = StatementImporter()
        let drafts = try importer.importCSV(csv, mapping: mapping, userID: userID)
        XCTAssertEqual(drafts.count, 3)

        XCTAssertEqual(drafts[0].merchant, "Kopi Kenangan, Senopati\" HQ")
        XCTAssertEqual(drafts[0].amountMinor, 35_000)
        XCTAssertEqual(drafts[0].intentKind, .expense)
        XCTAssertEqual(drafts[0].channel, .csvImport)

        XCTAssertEqual(drafts[1].amountMinor, 8_000_000)
        XCTAssertEqual(drafts[1].intentKind, .income)
        XCTAssertTrue(drafts[1].merchant.contains("****7890"))
        XCTAssertFalse(drafts[1].redactedSnippet.contains("1234567890"))

        XCTAssertEqual(drafts[2].amountMinor, 125_000)
        XCTAssertEqual(drafts[2].intentKind, .expense)
    }

    func testOFXImportSGMLAndXML() throws {
        let ofxSGML = """
        <CURDEF>IDR
        <BANKTRANLIST>
        <STMTTRN>
        <TRNTYPE>DEBIT
        <DTPOSTED>20261229101500[+7:WIB]
        <TRNAMT>-45000.00
        <FITID>FIT001
        <NAME>FORE COFFEE
        <MEMO>Card 4111111111111234
        </STMTTRN>
        <STMTTRN>
        <TRNTYPE>CREDIT
        <DTPOSTED>20261229120000[+7:WIB]
        <TRNAMT>500000.00
        <FITID>FIT002
        <NAME>FREELANCE PAYOUT
        </STMTTRN>
        </BANKTRANLIST>
        """

        let importer = StatementImporter()
        let drafts = try importer.importOFX(ofxSGML, userID: userID)
        XCTAssertEqual(drafts.count, 2)
        XCTAssertEqual(drafts[0].intentKind, .expense)
        XCTAssertEqual(drafts[0].amountMinor, 45_000)
        XCTAssertEqual(drafts[0].channel, .ofxImport)
        XCTAssertTrue(drafts[0].redactedSnippet.contains("****1234"))

        XCTAssertEqual(drafts[1].intentKind, .income)
        XCTAssertEqual(drafts[1].amountMinor, 500_000)
    }

    func testPDFTextLayerImport() throws {
        let pdfText = """
        MUTASI REKENING BCA
        29/12/2026 KOPI KENANGAN SENOPATI DB 35.000 5.400.000
        29/12/2026 GAJI PT MAJU CR 8.000.000 13.400.000
        """

        let importer = StatementImporter()
        let drafts = try importer.importPDFText(pdfText, userID: userID, currency: .idr)
        XCTAssertEqual(drafts.count, 2)
        XCTAssertEqual(drafts[0].intentKind, .expense)
        XCTAssertEqual(drafts[0].amountMinor, 35_000)
        XCTAssertEqual(drafts[0].channel, .pdfImport)

        XCTAssertEqual(drafts[1].intentKind, .income)
        XCTAssertEqual(drafts[1].amountMinor, 8_000_000)
    }
}
