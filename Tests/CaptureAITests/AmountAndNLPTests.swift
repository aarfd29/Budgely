import XCTest
import Foundation
import CoreContracts
import BudgelyCaptureAI

final class AmountAndNLPTests: XCTestCase {
    private let userID = UUID(uuidString: "11111111-1111-7111-8111-111111111111")!

    // MARK: - IndonesianAmountParser

    func testIndonesianShorthandAndFormattedAmounts() throws {
        XCTAssertEqual(try IndonesianAmountParser.parse("35rb").amountMinor, 35_000)
        XCTAssertEqual(try IndonesianAmountParser.parse("35k").amountMinor, 35_000)
        XCTAssertEqual(try IndonesianAmountParser.parse("250 ribu").amountMinor, 250_000)
        XCTAssertEqual(try IndonesianAmountParser.parse("1,5jt").amountMinor, 1_500_000)
        XCTAssertEqual(try IndonesianAmountParser.parse("1.5 juta").amountMinor, 1_500_000)
        XCTAssertEqual(try IndonesianAmountParser.parse("8jt").amountMinor, 8_000_000)
        XCTAssertEqual(try IndonesianAmountParser.parse("Rp 125.000,00").amountMinor, 125_000)
        XCTAssertEqual(try IndonesianAmountParser.parse("Rp125.000").amountMinor, 125_000)
        XCTAssertEqual(try IndonesianAmountParser.parse("IDR 2.450.000").amountMinor, 2_450_000)
        XCTAssertEqual(try IndonesianAmountParser.parse("Rp 125.000,00").currency, .idr)
    }

    func testForeignCurrencyMinorUnits() throws {
        let usd1 = try IndonesianAmountParser.parse("USD 12.50")
        XCTAssertEqual(usd1.currency, .usd)
        XCTAssertEqual(usd1.amountMinor, 1_250)

        let usd2 = try IndonesianAmountParser.parse("$12.50")
        XCTAssertEqual(usd2.currency, .usd)
        XCTAssertEqual(usd2.amountMinor, 1_250)

        let sgd = try IndonesianAmountParser.parse("S$25.75")
        XCTAssertEqual(sgd.currency, .sgd)
        XCTAssertEqual(sgd.amountMinor, 2_575)
    }

    func testAmountOverflowAndInvalidInputsThrow() {
        XCTAssertThrowsError(try IndonesianAmountParser.parse("99999999999999999999rb")) { error in
            XCTAssertEqual(error as? CaptureError, .arithmeticOverflow)
        }
        XCTAssertThrowsError(try IndonesianAmountParser.parse("9999999999999999jt")) { error in
            XCTAssertEqual(error as? CaptureError, .arithmeticOverflow)
        }
        XCTAssertThrowsError(try IndonesianAmountParser.parse("   ")) { error in
            XCTAssertEqual(error as? CaptureError, .emptyInput)
        }
        XCTAssertThrowsError(try IndonesianAmountParser.parse("tidak ada angka")) { error in
            XCTAssertEqual(error as? CaptureError, .unparseableAmount)
        }
    }

    // MARK: - VoiceChatNLPParser

    func testIndonesianConversationalSlang() throws {
        let parser = VoiceChatNLPParser()
        let now = Date(timeIntervalSince1970: 1_700_000_100)

        let coffee = try parser.parse("kopi 35rb pakai gopay", userID: userID, channel: .voiceNLP, occurredAt: now)
        XCTAssertEqual(coffee.intentKind, .expense)
        XCTAssertEqual(coffee.amountMinor, 35_000)
        XCTAssertEqual(coffee.currency, .idr)
        XCTAssertEqual(coffee.sourceAccountHint, "gopay")
        XCTAssertEqual(coffee.categoryHint, "coffee")
        XCTAssertTrue(coffee.merchant.lowercased().contains("kopi"))
        XCTAssertEqual(coffee.channel, .voiceNLP)

        let tf1 = try parser.parse("tf 500k bca ke ovo", userID: userID, occurredAt: now)
        XCTAssertEqual(tf1.intentKind, .transfer)
        XCTAssertEqual(tf1.amountMinor, 500_000)
        XCTAssertEqual(tf1.sourceAccountHint, "bca")
        XCTAssertEqual(tf1.destinationAccountHint, "ovo")

        let tf2 = try parser.parse("transfer 500rb dari bca ke gopay", userID: userID, occurredAt: now)
        XCTAssertEqual(tf2.intentKind, .transfer)
        XCTAssertEqual(tf2.amountMinor, 500_000)
        XCTAssertEqual(tf2.sourceAccountHint, "bca")
        XCTAssertEqual(tf2.destinationAccountHint, "gopay")

        let salary = try parser.parse("gaji 8jt masuk mandiri", userID: userID, occurredAt: now)
        XCTAssertEqual(salary.intentKind, .income)
        XCTAssertEqual(salary.amountMinor, 8_000_000)
        XCTAssertEqual(salary.destinationAccountHint, "mandiri")
        XCTAssertEqual(salary.categoryHint, "salary")

        let refund = try parser.parse("refund 150k ke dana", userID: userID, occurredAt: now)
        XCTAssertEqual(refund.intentKind, .income)
        XCTAssertEqual(refund.amountMinor, 150_000)
        XCTAssertEqual(refund.destinationAccountHint, "dana")
        XCTAssertEqual(refund.categoryHint, "refund")
    }

    func testEnglishEquivalentsAndAllInstitutionsRecognized() throws {
        let parser = VoiceChatNLPParser()

        let usdCoffee = try parser.parse("coffee $4.50 with bca", userID: userID)
        XCTAssertEqual(usdCoffee.intentKind, .expense)
        XCTAssertEqual(usdCoffee.amountMinor, 450)
        XCTAssertEqual(usdCoffee.currency, .usd)
        XCTAssertEqual(usdCoffee.sourceAccountHint, "bca")
        XCTAssertEqual(usdCoffee.categoryHint, "coffee")

        let expectedInstitutions: [(phrase: String, expectedHint: String)] = [
            ("makan 30rb pakai bca", "bca"),
            ("makan 30rb pakai livin", "mandiri"),
            ("makan 30rb pakai brimo", "bri"),
            ("makan 30rb pakai wondr", "bni"),
            ("makan 30rb pakai jago", "jago"),
            ("makan 30rb pakai seabank", "seabank"),
            ("makan 30rb pakai jenius", "jenius"),
            ("makan 30rb pakai permata", "permata"),
            ("makan 30rb pakai gopay", "gopay"),
            ("makan 30rb pakai ovo", "ovo"),
            ("makan 30rb pakai dana", "dana"),
            ("makan 30rb pakai shopeepay", "shopeepay"),
            ("makan 30rb pakai linkaja", "linkaja"),
            ("makan 30rb pakai tunai", "cash"),
        ]

        for item in expectedInstitutions {
            let draft = try parser.parse(item.phrase, userID: userID)
            XCTAssertEqual(draft.sourceAccountHint, item.expectedHint, "Failed for '\(item.phrase)'")
        }
    }

    func testRedactsPINAndOTPBeforeAmountParsing() throws {
        let parser = VoiceChatNLPParser()

        let pinDraft = try parser.parse("PIN 1234 beli kopi 35rb pakai gopay", userID: userID)
        XCTAssertEqual(pinDraft.amountMinor, 35_000)
        XCTAssertEqual(pinDraft.sourceAccountHint, "gopay")
        XCTAssertEqual(pinDraft.categoryHint, "coffee")
        XCTAssertFalse(pinDraft.redactedSnippet.contains("1234"))
        XCTAssertFalse(pinDraft.merchant.contains("1234"))
        XCTAssertFalse(pinDraft.isLowConfidence)

        let otpDraft = try parser.parse("OTP 482910 bayar 50rb gopay", userID: userID)
        XCTAssertEqual(otpDraft.amountMinor, 50_000)
        XCTAssertEqual(otpDraft.sourceAccountHint, "gopay")
        XCTAssertFalse(otpDraft.redactedSnippet.contains("482910"))
        XCTAssertFalse(otpDraft.merchant.contains("482910"))
        XCTAssertFalse(otpDraft.isLowConfidence)
    }
}
