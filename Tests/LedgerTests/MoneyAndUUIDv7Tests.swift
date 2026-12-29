import XCTest
import Foundation
import CoreContracts

final class MoneyAndUUIDv7Tests: XCTestCase {
    func testCurrencyValidation() throws {
        let gbp = try Currency(code: "GBP", exponent: 2, symbol: "£")
        XCTAssertEqual(gbp.code, "GBP")
        XCTAssertEqual(gbp.exponent, 2)
        XCTAssertEqual(gbp.symbol, "£")

        XCTAssertThrowsError(try Currency(code: "idr", exponent: 0, symbol: "Rp")) { error in
            guard case LedgerError.invalidCurrency = error else {
                return XCTFail("Expected invalidCurrency, got \(error)")
            }
        }
        XCTAssertThrowsError(try Currency(code: "US", exponent: 2, symbol: "$"))
        XCTAssertThrowsError(try Currency(code: "USD", exponent: 5, symbol: "$"))
        XCTAssertThrowsError(try Currency(code: "USD", exponent: 2, symbol: "   "))
    }

    func testMoneyDecimalConversionAndFormatting() throws {
        let idr = Money(amountMinor: 35_000, currency: .idr)
        XCTAssertEqual(idr.decimalValue, Decimal(35_000))
        XCTAssertEqual(idr.formattedPlain, "Rp 35.000")

        let usd = try Money(decimal: Decimal(sign: .plus, exponent: -2, significand: 1250), currency: .usd)
        XCTAssertEqual(usd.amountMinor, 1_250)
        XCTAssertEqual(usd.formattedPlain, "$12.50")

        let negativeIDR = Money(amountMinor: -1_250_000, currency: .idr)
        XCTAssertEqual(negativeIDR.formattedPlain, "-Rp 1.250.000")

        let negUsd = Money(amountMinor: -505, currency: .usd)
        XCTAssertEqual(negUsd.formattedPlain, "-$5.05")
    }

    func testMoneyArithmeticAndOverflowChecks() throws {
        let a = Money(amountMinor: 50_000, currency: .idr)
        let b = Money(amountMinor: 25_000, currency: .idr)
        XCTAssertEqual(try a.adding(b).amountMinor, 75_000)
        XCTAssertEqual(try a.subtracting(b).amountMinor, 25_000)
        XCTAssertEqual(try b.negated().amountMinor, -25_000)
        XCTAssertEqual(try b.negated().abs().amountMinor, 25_000)
        XCTAssertTrue(try b.isLessThan(a))

        let usd = Money(amountMinor: 100, currency: .usd)
        XCTAssertThrowsError(try a.adding(usd)) { error in
            XCTAssertEqual(error as? LedgerError, .currencyMismatch(expected: "IDR", actual: "USD"))
        }
        XCTAssertThrowsError(try a.subtracting(usd))
        XCTAssertThrowsError(try a.isLessThan(usd))

        let maxMoney = Money(amountMinor: Int64.max, currency: .idr)
        XCTAssertThrowsError(try maxMoney.adding(Money(amountMinor: 1, currency: .idr))) { error in
            XCTAssertEqual(error as? LedgerError, .arithmeticOverflow)
        }

        let minMoney = Money(amountMinor: Int64.min, currency: .idr)
        XCTAssertThrowsError(try minMoney.negated()) { error in
            XCTAssertEqual(error as? LedgerError, .arithmeticOverflow)
        }
        XCTAssertThrowsError(try minMoney.abs()) { error in
            XCTAssertEqual(error as? LedgerError, .arithmeticOverflow)
        }
        XCTAssertThrowsError(try minMoney.subtracting(Money(amountMinor: 1, currency: .idr))) { error in
            XCTAssertEqual(error as? LedgerError, .arithmeticOverflow)
        }
    }

    func testMoneySplitEquallyConservesEveryMinorUnit() throws {
        let idr = Money(amountMinor: 100_000, currency: .idr)
        let shares = try idr.splitEqually(into: 3)
        XCTAssertEqual(shares.map(\.amountMinor), [33_334, 33_333, 33_333])
        XCTAssertEqual(shares.reduce(Int64(0)) { $0 + $1.amountMinor }, 100_000)

        let negative = Money(amountMinor: -100, currency: .usd)
        let negShares = try negative.splitEqually(into: 3)
        XCTAssertEqual(negShares.map(\.amountMinor), [-34, -33, -33])
        XCTAssertEqual(negShares.reduce(Int64(0)) { $0 + $1.amountMinor }, -100)

        XCTAssertThrowsError(try idr.splitEqually(into: 0)) { error in
            XCTAssertEqual(error as? LedgerError, .invalidSplitCount(0))
        }
    }

    func testMoneyNaNConversionRejected() {
        XCTAssertThrowsError(try Money(decimal: .nan, currency: .idr)) { error in
            XCTAssertEqual(error as? LedgerError, .invalidDecimalConversion)
        }
    }

    func testUUIDv7VersionVariantAndChronologicalOrder() {
        let t1 = Date(timeIntervalSince1970: 1_700_000_000)
        let t2 = Date(timeIntervalSince1970: 1_700_000_010)
        let id1 = UUIDv7.generate(at: t1)
        let id2 = UUIDv7.generate(at: t2)

        // Version 7 in high nibble of byte 6
        XCTAssertEqual(id1.uuid.6 & 0xF0, 0x70)
        XCTAssertEqual(id2.uuid.6 & 0xF0, 0x70)

        // RFC 9562 variant 0b10 in top 2 bits of byte 8
        XCTAssertEqual(id1.uuid.8 & 0xC0, 0x80)
        XCTAssertEqual(id2.uuid.8 & 0xC0, 0x80)

        // Chronological string ordering
        XCTAssertLessThan(id1.uuidString, id2.uuidString)
    }

    func testCurrencyCodableRejectsInvalidJSON() {
        let invalidPayloads = [
            #"{"code":"idr","exponent":0,"symbol":"Rp"}"#,
            #"{"code":"US","exponent":2,"symbol":"$"}"#,
            #"{"code":"USD","exponent":5,"symbol":"$"}"#,
            #"{"code":"USD","exponent":2,"symbol":"   "}"#,
        ]
        let decoder = JSONDecoder()
        for json in invalidPayloads {
            let data = Data(json.utf8)
            XCTAssertThrowsError(try decoder.decode(Currency.self, from: data)) { error in
                guard case LedgerError.invalidCurrency = error else {
                    return XCTFail("Expected LedgerError.invalidCurrency for \(json), got \(error)")
                }
            }
        }
    }

    func testMoneyDecimalInt64BoundariesAndSplitEquallyInt64Min() throws {
        let maxMoney = try Money(decimal: Decimal(Int64.max), currency: .idr)
        XCTAssertEqual(maxMoney.amountMinor, Int64.max)

        let minMoney = try Money(decimal: Decimal(Int64.min), currency: .idr)
        XCTAssertEqual(minMoney.amountMinor, Int64.min)

        let overMax = Decimal(Int64.max) + Decimal(1)
        XCTAssertThrowsError(try Money(decimal: overMax, currency: .idr)) { error in
            XCTAssertEqual(error as? LedgerError, .arithmeticOverflow)
        }

        let underMin = Decimal(Int64.min) - Decimal(1)
        XCTAssertThrowsError(try Money(decimal: underMin, currency: .idr)) { error in
            XCTAssertEqual(error as? LedgerError, .arithmeticOverflow)
        }

        // Int64.min = -9223372036854775808 -> dividing by 3 has remainder -2
        let shares = try minMoney.splitEqually(into: 3)
        XCTAssertEqual(shares.count, 3)
        XCTAssertEqual(shares[0].amountMinor, -3_074_457_345_618_258_603)
        XCTAssertEqual(shares[1].amountMinor, -3_074_457_345_618_258_603)
        XCTAssertEqual(shares[2].amountMinor, -3_074_457_345_618_258_602)
        // Verify exact sum without overflowing intermediate Int64
        let sumDecimal = shares.reduce(Decimal(0)) { $0 + Decimal($1.amountMinor) }
        XCTAssertEqual(sumDecimal, Decimal(Int64.min))
    }

    func testUUIDv7DeterministicRNGAndTimestampClamping() {
        struct SeededGenerator: RandomNumberGenerator {
            var state: UInt64
            mutating func next() -> UInt64 {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                return state
            }
        }

        let sampleDate = Date(timeIntervalSince1970: 1_700_000_000)
        var rng1 = SeededGenerator(state: 42)
        var rng2 = SeededGenerator(state: 42)
        XCTAssertEqual(
            UUIDv7.generate(at: sampleDate, using: &rng1),
            UUIDv7.generate(at: sampleDate, using: &rng2)
        )

        // Negative timestamp clamps to Unix epoch (first 48 bits == 0)
        var rngNeg = SeededGenerator(state: 7)
        let clampedNeg = UUIDv7.generate(at: Date(timeIntervalSince1970: -500), using: &rngNeg)
        XCTAssertEqual(clampedNeg.uuid.0, 0)
        XCTAssertEqual(clampedNeg.uuid.1, 0)
        XCTAssertEqual(clampedNeg.uuid.2, 0)
        XCTAssertEqual(clampedNeg.uuid.3, 0)
        XCTAssertEqual(clampedNeg.uuid.4, 0)
        XCTAssertEqual(clampedNeg.uuid.5, 0)

        // Far-future overflow timestamp clamps to max 48-bit ms (all 0xFF)
        var rngMax = SeededGenerator(state: 9)
        let clampedMax = UUIDv7.generate(at: Date(timeIntervalSince1970: 999_999_999_999), using: &rngMax)
        XCTAssertEqual(clampedMax.uuid.0, 0xFF)
        XCTAssertEqual(clampedMax.uuid.1, 0xFF)
        XCTAssertEqual(clampedMax.uuid.2, 0xFF)
        XCTAssertEqual(clampedMax.uuid.3, 0xFF)
        XCTAssertEqual(clampedMax.uuid.4, 0xFF)
        XCTAssertEqual(clampedMax.uuid.5, 0xFF)
    }
}
