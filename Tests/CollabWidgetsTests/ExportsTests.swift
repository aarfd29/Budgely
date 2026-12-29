import XCTest
import Foundation
import CoreContracts
import BudgelyLedger
import BudgelyExports

final class ExportsTests: XCTestCase {
    private let userID = UUIDv7.generate()
    private let t0 = Date(timeIntervalSince1970: 1_735_200_000) // 2024-12-26T08:00:00Z (15:00 WIB)

    private func makeAccount(
        name: String,
        type: AccountType,
        subtype: AccountSubtype,
        currency: Currency = .idr
    ) -> AccountDTO {
        AccountDTO(
            id: UUIDv7.generate(),
            userID: userID,
            name: name,
            type: type,
            subtype: subtype,
            currency: currency,
            createdAt: t0,
            updatedAt: t0
        )
    }

    private func hexToData(_ hex: String) -> Data {
        var data = Data()
        let chars = Array(hex)
        data.reserveCapacity(chars.count / 2)
        var i = 0
        while i + 1 < chars.count {
            let pair = String(chars[i...i + 1])
            data.append(UInt8(pair, radix: 16)!)
            i += 2
        }
        return data
    }

    private func dataToHex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - CSV Export & Formula Injection Defense

    func testCSVFormulaInjectionSanitizationAndRFC4180BOM() async throws {
        // Direct formula-injection unit checks
        XCTAssertEqual(CSVExporter.sanitizeFormulaInjection("=SUM(A1)"), "'=SUM(A1)")
        XCTAssertEqual(CSVExporter.sanitizeFormulaInjection("+cmd|' /C calc'!A0"), "'+cmd|' /C calc'!A0")
        XCTAssertEqual(CSVExporter.sanitizeFormulaInjection("-2+3"), "'-2+3")
        XCTAssertEqual(CSVExporter.sanitizeFormulaInjection("@SUM(1+1)"), "'@SUM(1+1)")
        XCTAssertEqual(CSVExporter.sanitizeFormulaInjection("\t=1+1"), "'\t=1+1")
        XCTAssertEqual(CSVExporter.sanitizeFormulaInjection("\r=1+1"), "'\r=1+1")
        XCTAssertEqual(CSVExporter.sanitizeFormulaInjection("   =1+1"), "'   =1+1")
        XCTAssertEqual(CSVExporter.sanitizeFormulaInjection("Kopi Susu"), "Kopi Susu")
        XCTAssertEqual(CSVExporter.sanitizeFormulaInjection(""), "")

        let engine = LedgerEngine()
        let bca = makeAccount(name: "BCA", type: .asset, subtype: .bank)
        let food = makeAccount(name: "Makan, Minum", type: .expense, subtype: .food)
        let gopay = makeAccount(name: "GoPay", type: .asset, subtype: .ewallet)

        for account in [bca, food, gopay] {
            try await engine.registerAccount(account)
        }

        let maliciousDraft = try JournalBuilders.expense(
            userID: userID,
            occurredAt: t0,
            memo: "=SUM(A1), \"quoted\"",
            expenseAccountID: food.id,
            paymentAccountID: bca.id,
            amount: Money(amountMinor: 35_000, currency: .idr)
        )
        let transferDraft = try JournalBuilders.transfer(
            userID: userID,
            occurredAt: t0.addingTimeInterval(60),
            memo: "Topup GoPay",
            fromAccount: bca,
            toAccount: gopay,
            amount: Money(amountMinor: 500_000, currency: .idr)
        )
        _ = try await engine.post(maliciousDraft)
        _ = try await engine.post(transferDraft)

        let accounts = await engine.allAccounts()
        let entries = await engine.allEntries()

        // Human-friendly mode with UTF-8 BOM + CRLF
        let humanData = CSVExporter.exportData(mode: .humanFriendly, accounts: accounts, entries: entries)
        XCTAssertTrue(humanData.starts(with: [0xEF, 0xBB, 0xBF]), "CSV must start with UTF-8 BOM")
        let humanText = try XCTUnwrap(String(data: humanData, encoding: .utf8))
        XCTAssertTrue(humanText.contains("\r\n"))
        XCTAssertTrue(humanText.contains("\"'=SUM(A1), \"\"quoted\"\"\""))
        XCTAssertTrue(humanText.contains("Rp 35.000"))
        XCTAssertTrue(humanText.contains("transfer"))

        // Double-entry accountant mode (2 lines per entry = 4 data rows + 1 header)
        let acctData = CSVExporter.exportData(mode: .doubleEntryAccountant, accounts: accounts, entries: entries)
        XCTAssertTrue(acctData.starts(with: [0xEF, 0xBB, 0xBF]))
        let acctText = String(data: acctData.dropFirst(3), encoding: .utf8)!
        let rows = acctText.components(separatedBy: "\r\n").filter { !$0.isEmpty }
        XCTAssertEqual(rows.count, 5)
        XCTAssertTrue(rows[0].contains("entry_id"))
        XCTAssertTrue(rows[0].contains("base_amount_minor"))
        XCTAssertTrue(rows[0].contains("fx_rate"))
    }

    // MARK: - PDF Report Generation

    func testPDFReportExcludesTransfersAndEmitsValidPDF14() async throws {
        let engine = LedgerEngine()
        let bca = makeAccount(name: "BCA", type: .asset, subtype: .bank)
        let gopay = makeAccount(name: "GoPay", type: .asset, subtype: .ewallet)
        let salary = makeAccount(name: "Gaji", type: .income, subtype: .salary)
        let food = makeAccount(name: "Makan (Harian)", type: .expense, subtype: .food)
        let transport = makeAccount(name: "Transportasi", type: .expense, subtype: .transport)

        for account in [bca, gopay, salary, food, transport] {
            try await storeRegister(account, in: engine)
        }

        // Dec 2024 income, expenses, and a large asset-to-asset transfer (MUST be excluded!)
        let inc = try JournalBuilders.income(
            userID: userID,
            occurredAt: t0,
            memo: "Gaji Des",
            incomeAccountID: salary.id,
            destinationAccountID: bca.id,
            amount: Money(amountMinor: 10_000_000, currency: .idr)
        )
        let exp1 = try JournalBuilders.expense(
            userID: userID,
            occurredAt: t0.addingTimeInterval(100),
            memo: "Makan",
            expenseAccountID: food.id,
            paymentAccountID: bca.id,
            amount: Money(amountMinor: 1_500_000, currency: .idr)
        )
        let exp2 = try JournalBuilders.expense(
            userID: userID,
            occurredAt: t0.addingTimeInterval(200),
            memo: "Ojol",
            expenseAccountID: transport.id,
            paymentAccountID: gopay.id,
            amount: Money(amountMinor: 500_000, currency: .idr)
        )
        let xfer = try JournalBuilders.transfer(
            userID: userID,
            occurredAt: t0.addingTimeInterval(300),
            memo: "Topup GoPay",
            fromAccount: bca,
            toAccount: gopay,
            amount: Money(amountMinor: 3_000_000, currency: .idr)
        )
        _ = try await engine.post(inc)
        _ = try await engine.post(exp1)
        _ = try await engine.post(exp2)
        _ = try await engine.post(xfer)

        let foodBudget = BudgetRuleDTO(
            id: UUIDv7.generate(),
            userID: userID,
            categoryAccountID: food.id,
            period: .monthly,
            limit: Money(amountMinor: 2_000_000, currency: .idr)
        )

        let model = try PDFReportGenerator.buildReportModel(
            accounts: await engine.allAccounts(),
            entries: await engine.allEntries(),
            budgets: [foodBudget],
            currency: .idr,
            period: .monthly(year: 2024, month: 12),
            localeMode: .idID,
            generatedAt: t0
        )

        // Transfers strictly excluded from income, expense, and category rows
        XCTAssertEqual(model.totalIncomeMinor, 10_000_000)
        XCTAssertEqual(model.totalExpenseMinor, 2_000_000)
        XCTAssertEqual(model.netCashflowMinor, 8_000_000)
        XCTAssertEqual(model.categories.count, 2)
        XCTAssertEqual(model.categories[0].amountMinor, 1_500_000)
        XCTAssertEqual(model.budgets.count, 1)
        XCTAssertEqual(model.budgets[0].status, .caution) // 1.5M / 2M = 75%

        let pdfData = PDFReportGenerator.renderPDFData(for: model)
        let pdfString = try XCTUnwrap(String(data: pdfData, encoding: .utf8))
        XCTAssertTrue(pdfString.hasPrefix("%PDF-1.4\n"))
        XCTAssertTrue(pdfString.contains("xref\n"))
        XCTAssertTrue(pdfString.contains("trailer\n"))
        XCTAssertTrue(pdfString.contains("startxref\n"))
        XCTAssertTrue(pdfString.hasSuffix("%%EOF\n"))
        // Parentheses properly escaped inside Type1 stream
        XCTAssertTrue(pdfString.contains("Makan \\(Harian\\)"))
        XCTAssertTrue(pdfString.contains("Rp 10.000.000"))
        XCTAssertTrue(pdfString.contains("Rp 2.000.000"))
        XCTAssertTrue(pdfString.contains("+Rp 8.000.000"))
    }

    private func storeRegister(_ account: AccountDTO, in engine: LedgerEngine) async throws {
        try await engine.registerAccount(account)
    }

    // MARK: - Cryptographic Known-Answer Test Vectors (RFC 6070 / NIST SP 800-38D)

    func testPBKDF2HMACSHA256KnownAnswerVectors() throws {
        let password = Data("password".utf8)
        let salt = Data("salt".utf8)

        let dk1 = try EncryptedBackupService.pbkdf2HMACSHA256(
            password: password,
            salt: salt,
            iterations: 1,
            keyByteCount: 32
        )
        XCTAssertEqual(
            dataToHex(dk1),
            "120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b"
        )

        let dk2 = try EncryptedBackupService.pbkdf2HMACSHA256(
            password: password,
            salt: salt,
            iterations: 2,
            keyByteCount: 32
        )
        XCTAssertEqual(
            dataToHex(dk2),
            "ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43"
        )

        let dk4096 = try EncryptedBackupService.pbkdf2HMACSHA256(
            password: password,
            salt: salt,
            iterations: 4_096,
            keyByteCount: 32
        )
        XCTAssertEqual(
            dataToHex(dk4096),
            "c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a"
        )
    }

    func testAES256GCMNISTSP80038DTestCase16() throws {
        let key = hexToData("feffe9928665731c6d6a8f9467308308feffe9928665731c6d6a8f9467308308")
        let nonce = hexToData("cafebabefacedbaddecaf888")
        let plaintext = hexToData(
            "d9313225f88406e5a55909c5aff5269a86a7a9531534f7da2e4c303d8a318a72"
            + "1c3c0c95956809532fcf0e2449a6b525b16aedf5aa0de657ba637b39"
        )
        let aad = hexToData("feedfacedeadbeeffeedfacedeadbeefabaddad2")

        let expectedCiphertext = "522dc1f099567d07f47f37a32a84427d643a8cdcbfe5c0c97598a2bd2555d1aa"
            + "8cb08e48590dbb3da7b08b1056828838c5f61e6393ba7a0abcc9f662"
        let expectedTag = "76fc6ece0f4e1768cddf8853bb2d551b"

        let (ct, tag) = try EncryptedBackupService.aes256GCMEncrypt(
            key: key,
            nonce: nonce,
            plaintext: plaintext,
            aad: aad
        )
        XCTAssertEqual(dataToHex(ct), expectedCiphertext)
        XCTAssertEqual(dataToHex(tag), expectedTag)

        let decrypted = try EncryptedBackupService.aes256GCMDecrypt(
            key: key,
            nonce: nonce,
            ciphertext: ct,
            tag: tag,
            aad: aad
        )
        XCTAssertEqual(decrypted, plaintext)
    }

    // MARK: - Encrypted Backup Envelope Round-Trip & Tamper Resistance

    func testEncryptedBackupRoundTripAndRejectsWrongPassphraseOrTampering() async throws {
        let engine = LedgerEngine()
        let bca = makeAccount(name: "BCA", type: .asset, subtype: .bank)
        let food = makeAccount(name: "Makan", type: .expense, subtype: .food)
        try await engine.registerAccount(bca)
        try await engine.registerAccount(food)

        let draft = try JournalBuilders.expense(
            userID: userID,
            occurredAt: t0,
            memo: "Nasi Padang",
            expenseAccountID: food.id,
            paymentAccountID: bca.id,
            amount: Money(amountMinor: 42_000, currency: .idr)
        )
        let entry = try await engine.post(draft)

        let cardMeta = VirtualCardMetadataDTO(
            id: UUIDv7.generate(),
            userID: userID,
            linkedAccountID: bca.id,
            displayName: "BCA Debit",
            issuerName: "BCA",
            cardholderName: "BUDI SANTOSO",
            cardKind: .debit,
            network: .gpn,
            last4: "4242",
            expiryMonth: 8,
            expiryYear: 2029,
            themeStyle: .oceanBlue,
            createdAt: t0,
            updatedAt: t0
        )
        let budget = BudgetRuleDTO(
            id: UUIDv7.generate(),
            userID: userID,
            categoryAccountID: food.id,
            period: .monthly,
            limit: Money(amountMinor: 2_000_000, currency: .idr)
        )
        let splitGroup = SplitBillGroupDTO(
            userID: userID,
            title: "Makan Siang",
            currency: .idr,
            mode: .equal,
            totalMinor: 42_000,
            paidByCurrentUser: true,
            payerDisplayName: "Saya",
            linkedJournalEntryID: entry.id,
            occurredAt: t0,
            participants: [
                SplitParticipantDTO(displayName: "Saya", linkedAccountID: food.id, owedMinor: 42_000, settledMinor: 42_000, isCurrentUser: true)
            ]
        )

        let payload = BackupPayloadV1(
            backupVersion: 1,
            exportedAt: t0,
            userID: userID,
            accounts: await engine.allAccounts(),
            entries: await engine.allEntries(),
            budgets: [budget],
            virtualCards: [cardMeta],
            splitGroups: [splitGroup]
        )

        // Weak passphrase rejected
        XCTAssertThrowsError(
            try EncryptedBackupService.encrypt(payload: payload, passphrase: "short", iterations: 10_000)
        ) { error in
            XCTAssertEqual(error as? ExportError, .weakPassphrase(minLength: 8))
        }

        // Valid round-trip (using minimum allowed 10_000 iterations for crisp test runtime)
        let envelope = try EncryptedBackupService.encrypt(
            payload: payload,
            passphrase: "Budgely!VaultPass2026",
            iterations: 10_000,
            createdAt: t0
        )
        XCTAssertEqual(envelope.backupVersion, 1)
        XCTAssertEqual(envelope.kdf, "PBKDF2-HMAC-SHA256")
        XCTAssertEqual(envelope.cipher, "AES-256-GCM")

        let restored = try EncryptedBackupService.decrypt(
            envelope: envelope,
            passphrase: "Budgely!VaultPass2026"
        )
        XCTAssertEqual(restored.accounts, payload.accounts)
        XCTAssertEqual(restored.entries.count, payload.entries.count)
        for (actual, expected) in zip(restored.entries, payload.entries) {
            XCTAssertEqual(actual.id, expected.id)
            XCTAssertEqual(actual.userID, expected.userID)
            XCTAssertEqual(actual.idempotencyKey, expected.idempotencyKey)
            XCTAssertEqual(actual.occurredAt, expected.occurredAt)
            XCTAssertLessThan(abs(actual.postedAt.timeIntervalSince(expected.postedAt)), 0.001)
            XCTAssertEqual(actual.memo, expected.memo)
            XCTAssertEqual(actual.source, expected.source)
            XCTAssertEqual(actual.status, expected.status)
            XCTAssertEqual(actual.reversalOfID, expected.reversalOfID)
            XCTAssertEqual(actual.externalFingerprint, expected.externalFingerprint)
            XCTAssertEqual(actual.lines, expected.lines)
        }
        XCTAssertEqual(restored.budgets, payload.budgets)
        XCTAssertEqual(restored.virtualCards, payload.virtualCards)
        XCTAssertEqual(restored.splitGroups, payload.splitGroups)
        try AccountBalanceCalculator.verifyZeroSumTrialBalance(entries: restored.entries)

        // Wrong passphrase rejected
        XCTAssertThrowsError(
            try EncryptedBackupService.decrypt(envelope: envelope, passphrase: "WrongPassword999")
        ) { error in
            XCTAssertEqual(error as? ExportError, .decryptionAuthenticationFailed)
        }

        // Tampered ciphertext rejected
        var ctBytes = Array(Data(base64Encoded: envelope.ciphertextBase64)!)
        ctBytes[0] ^= 0xFF
        let tamperedCTEnvelope = EncryptedBackupEnvelope(
            backupVersion: envelope.backupVersion,
            kdf: envelope.kdf,
            kdfIterations: envelope.kdfIterations,
            cipher: envelope.cipher,
            saltBase64: envelope.saltBase64,
            nonceBase64: envelope.nonceBase64,
            ciphertextBase64: Data(ctBytes).base64EncodedString(),
            tagBase64: envelope.tagBase64,
            createdAt: envelope.createdAt
        )
        XCTAssertThrowsError(
            try EncryptedBackupService.decrypt(envelope: tamperedCTEnvelope, passphrase: "Budgely!VaultPass2026")
        ) { error in
            XCTAssertEqual(error as? ExportError, .decryptionAuthenticationFailed)
        }

        // Tampered authentication tag rejected
        var tagBytes = Array(Data(base64Encoded: envelope.tagBase64)!)
        tagBytes[15] ^= 0x01
        let tamperedTagEnvelope = EncryptedBackupEnvelope(
            backupVersion: envelope.backupVersion,
            kdf: envelope.kdf,
            kdfIterations: envelope.kdfIterations,
            cipher: envelope.cipher,
            saltBase64: envelope.saltBase64,
            nonceBase64: envelope.nonceBase64,
            ciphertextBase64: envelope.ciphertextBase64,
            tagBase64: Data(tagBytes).base64EncodedString(),
            createdAt: envelope.createdAt
        )
        XCTAssertThrowsError(
            try EncryptedBackupService.decrypt(envelope: tamperedTagEnvelope, passphrase: "Budgely!VaultPass2026")
        ) { error in
            XCTAssertEqual(error as? ExportError, .decryptionAuthenticationFailed)
        }
    }
}
