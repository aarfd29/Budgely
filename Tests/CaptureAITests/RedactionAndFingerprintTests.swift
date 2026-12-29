import XCTest
import Foundation
@testable import BudgelyCaptureAI

final class RedactionAndFingerprintTests: XCTestCase {
    // MARK: - RFC 6234 SHA-256 Standard Test Vectors

    func testSHA256MatchesRFC6234Vectors() {
        XCTAssertEqual(
            CaptureFingerprintGenerator.sha256Hex(""),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        )
        XCTAssertEqual(
            CaptureFingerprintGenerator.sha256Hex("abc"),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
        XCTAssertEqual(
            CaptureFingerprintGenerator.sha256Hex("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"),
            "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"
        )
        // Multi-block 112-byte vector from FIPS 180-4 / RFC 6234
        XCTAssertEqual(
            CaptureFingerprintGenerator.sha256Hex("abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu"),
            "cf5b16a778af8380036ce59e7b0492370b249b11e8f07a51afac45037afee9d1"
        )
    }

    func testPureSwiftSHA256MatchesPublicSHA256Hex() {
        let samples = ["", "abc", "bca|35000|IDR|1700000100|kopi kenangan", "hello world 123"]
        let hexChars = Array("0123456789abcdef")
        for sample in samples {
            let pureHex = CaptureFingerprintGenerator
                .pureSwiftSHA256Digest(Array(sample.utf8))
                .map { String([hexChars[Int($0 >> 4)], hexChars[Int($0 & 0x0f)]]) }
                .joined()
            XCTAssertEqual(pureHex, CaptureFingerprintGenerator.sha256Hex(sample))
        }
    }

    // MARK: - SensitiveTextRedactor

    func testRedactsCardPANVariantsKeepingLast4Digits() {
        XCTAssertEqual(
            SensitiveTextRedactor.redact("Card 4111111111111234 charged"),
            "Card ****1234 charged"
        )
        XCTAssertEqual(
            SensitiveTextRedactor.redact("Visa 4111 1111 1111 1234 approved"),
            "Visa ****1234 approved"
        )
        XCTAssertEqual(
            SensitiveTextRedactor.redact("MC 5105-1051-0510-5100 declined"),
            "MC ****5100 declined"
        )
        XCTAssertEqual(
            SensitiveTextRedactor.redact("Amex 3782 822463 10005 used"),
            "Amex ****0005 used"
        )
        // 19-digit PAN
        XCTAssertEqual(
            SensitiveTextRedactor.redact("PAN 4111111111111111234"),
            "PAN ****1234"
        )
    }

    func testRedactsLongAccountAndVirtualAccountNumbers() {
        XCTAssertEqual(
            SensitiveTextRedactor.redact("Transfer ke VA 8808123456789012 berhasil"),
            "Transfer ke VA ****9012 berhasil"
        )
        XCTAssertEqual(
            SensitiveTextRedactor.redact("Rekening 1234567890 didebet Rp 125.000,00"),
            "Rekening ****7890 didebet Rp 125.000,00"
        )
        // Exactly 8 digits should NOT be masked (requirement: >8-digit account numbers)
        XCTAssertEqual(
            SensitiveTextRedactor.redact("Ref 12345678 nominal Rp 100.000.000"),
            "Ref 12345678 nominal Rp 100.000.000"
        )
    }

    func testRedactsCVVCVCOTPPINTokens() {
        XCTAssertEqual(
            SensitiveTextRedactor.redact("CVV 123 and CVC: 456"),
            "CVV [REDACTED] and CVC [REDACTED]"
        )
        XCTAssertEqual(
            SensitiveTextRedactor.redact("Jangan bagikan OTP 123456 atau PIN 4321"),
            "Jangan bagikan OTP [REDACTED] atau PIN [REDACTED]"
        )
        XCTAssertEqual(
            SensitiveTextRedactor.redact("kode OTP 654321 untuk login"),
            "kode OTP [REDACTED] untuk login"
        )
        XCTAssertEqual(
            SensitiveTextRedactor.redact("kode verifikasi: 908172"),
            "kode verifikasi [REDACTED]"
        )
        XCTAssertEqual(
            SensitiveTextRedactor.redact("778899 adalah kode OTP anda"),
            "[REDACTED] adalah kode OTP anda"
        )
    }

    func testDoesNotMaskFormattedDatesOrAmounts() {
        let input = "BCA: Debit Rp 2.450.000,00 pada 2026-12-29 10:15:30"
        XCTAssertEqual(SensitiveTextRedactor.redact(input), input)
    }

    func testMaskAccountIdentifier() {
        XCTAssertEqual(SensitiveTextRedactor.maskAccountIdentifier("880812345678"), "****5678")
        XCTAssertEqual(SensitiveTextRedactor.maskAccountIdentifier("1234"), "1234")
    }

    // MARK: - Fingerprint & Deduplication Window

    func testDeterministicFingerprintAndFiveMinuteBucketing() {
        let t1 = Date(timeIntervalSince1970: 1_700_000_100) // exact bucket boundary
        let t2 = Date(timeIntervalSince1970: 1_700_000_399) // 299s later, same bucket
        let t3 = Date(timeIntervalSince1970: 1_700_000_400) // next bucket

        XCTAssertEqual(CaptureFingerprintGenerator.floorTo5Minutes(t1), CaptureFingerprintGenerator.floorTo5Minutes(t2))
        XCTAssertNotEqual(CaptureFingerprintGenerator.floorTo5Minutes(t1), CaptureFingerprintGenerator.floorTo5Minutes(t3))

        let fp1 = CaptureFingerprintGenerator.generate(
            accountID: "GoPay",
            amountMinor: 35_000,
            currencyCode: "idr",
            occurredAt: t1,
            merchant: "Kopi Kenangan!"
        )
        let fp2 = CaptureFingerprintGenerator.generate(
            accountID: " gopay ",
            amountMinor: 35_000,
            currencyCode: "IDR",
            occurredAt: t2,
            merchant: "kopi kenangan"
        )
        XCTAssertEqual(fp1, fp2)
        XCTAssertEqual(fp1.count, 64)
        XCTAssertTrue(CaptureFingerprintGenerator.isWithinDeduplicationWindow(t1, t3))
        XCTAssertFalse(CaptureFingerprintGenerator.isWithinDeduplicationWindow(t1, Date(timeIntervalSince1970: 1_700_000_401)))
    }
}
