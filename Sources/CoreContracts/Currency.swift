import Foundation

/// Validated ISO-style currency definition with fixed minor-unit precision.
public struct Currency: Sendable, Equatable, Hashable, Codable {
    /// Uppercase 3-letter ASCII currency code (for example `"IDR"` or `"USD"`).
    public let code: String
    /// Number of fractional decimal digits represented by one minor unit (`0...4`).
    public let exponent: Int
    /// Display currency symbol (for example `"Rp"` or `"$"`).
    public let symbol: String

    /// Creates a validated currency definition.
    /// - Throws: `LedgerError.invalidCurrency` if `code` is not 3 uppercase ASCII letters,
    ///   `exponent` is outside `0...4`, or `symbol` is empty after trimming whitespace.
    public init(code: String, exponent: Int, symbol: String) throws {
        let trimmedSymbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidISOCode(code) else {
            throw LedgerError.invalidCurrency("Currency code must be 3 uppercase ASCII letters: \(code)")
        }
        guard (0...4).contains(exponent) else {
            throw LedgerError.invalidCurrency("Currency exponent must be within 0...4: \(exponent)")
        }
        guard !trimmedSymbol.isEmpty else {
            throw LedgerError.invalidCurrency("Currency symbol must not be empty for \(code)")
        }
        self.code = code
        self.exponent = exponent
        self.symbol = trimmedSymbol
    }

    private init(validatedCode: String, exponent: Int, symbol: String) {
        self.code = validatedCode
        self.exponent = exponent
        self.symbol = symbol
    }

    private enum CodingKeys: String, CodingKey {
        case code
        case exponent
        case symbol
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let code = try container.decode(String.self, forKey: .code)
        let exponent = try container.decode(Int.self, forKey: .exponent)
        let symbol = try container.decode(String.self, forKey: .symbol)
        try self.init(code: code, exponent: exponent, symbol: symbol)
    }

    private static func isValidISOCode(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        guard bytes.count == 3 else { return false }
        return bytes.allSatisfy { $0 >= 65 && $0 <= 90 }
    }

    /// Indonesian Rupiah (`IDR`, exponent `0`, symbol `"Rp"`).
    public static let idr = Currency(validatedCode: "IDR", exponent: 0, symbol: "Rp")
    /// US Dollar (`USD`, exponent `2`, symbol `"$"`).
    public static let usd = Currency(validatedCode: "USD", exponent: 2, symbol: "$")
    /// Singapore Dollar (`SGD`, exponent `2`, symbol `"S$"`).
    public static let sgd = Currency(validatedCode: "SGD", exponent: 2, symbol: "S$")
    /// Japanese Yen (`JPY`, exponent `0`, symbol `"¥"`).
    public static let jpy = Currency(validatedCode: "JPY", exponent: 0, symbol: "¥")
    /// Euro (`EUR`, exponent `2`, symbol `"€"`).
    public static let eur = Currency(validatedCode: "EUR", exponent: 2, symbol: "€")
    /// Malaysian Ringgit (`MYR`, exponent `2`, symbol `"RM"`).
    public static let myr = Currency(validatedCode: "MYR", exponent: 2, symbol: "RM")
}
