import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Generates deterministic lowercase-hex SHA-256 deduplication fingerprints and performs
/// sliding-window timestamp and merchant similarity checks.
///
/// Format:
/// `sha256(normalized_account_id | amount_minor | currency_code | floor_5min(occurred_at) | normalized_merchant_prefix)`
///
/// Uses `CryptoKit.SHA256` on Apple platforms and a bit-identical pure-Swift RFC 6234
/// SHA-256 implementation on Linux so fingerprints match identically across CI and devices.
public enum CaptureFingerprintGenerator: Sendable {
    /// Default cross-boundary deduplication window (`±5 minutes` = `±300 seconds`).
    public static let defaultDeduplicationWindowSeconds: TimeInterval = 300

    /// Bucket interval in seconds used inside `externalFingerprint` (`5 minutes`).
    public static let bucketIntervalSeconds: Int64 = 300

    /// Computes the deterministic SHA-256 `externalFingerprint` for a captured transaction.
    public static func generate(
        accountID: String?,
        amountMinor: Int64,
        currencyCode: String,
        occurredAt: Date,
        merchant: String
    ) -> String {
        let normalizedAccount = normalizeAccountID(accountID)
        let normalizedCurrency = currencyCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let bucketStart = floorTo5Minutes(occurredAt)
        let merchantPrefix = normalizeMerchantPrefix(merchant)
        let payload = "\(normalizedAccount)|\(amountMinor)|\(normalizedCurrency)|\(bucketStart)|\(merchantPrefix)"
        return sha256Hex(payload)
    }

    /// Computes lowercase hexadecimal SHA-256 digest of `input` encoded as UTF-8.
    public static func sha256Hex(_ input: String) -> String {
        let bytes = Array(input.utf8)
        #if canImport(CryptoKit)
        let digest = SHA256.hash(data: Data(bytes))
        return digest.map { hexByte($0) }.joined()
        #else
        return pureSwiftSHA256Digest(bytes).map { hexByte($0) }.joined()
        #endif
    }

    /// Returns `true` when two timestamps fall within the inclusive sliding deduplication window.
    public static func isWithinDeduplicationWindow(
        _ lhs: Date,
        _ rhs: Date,
        windowSeconds: TimeInterval = defaultDeduplicationWindowSeconds
    ) -> Bool {
        guard windowSeconds >= 0 else { return false }
        let delta = abs(lhs.timeIntervalSince(rhs))
        return delta.isFinite && delta <= windowSeconds
    }

    /// Floors `date` to the start of its 5-minute Unix-epoch bucket in whole seconds.
    public static func floorTo5Minutes(_ date: Date) -> Int64 {
        let rawSeconds = date.timeIntervalSince1970.rounded(.down)
        guard rawSeconds.isFinite else { return 0 }
        let wholeSeconds: Int64
        if rawSeconds >= 9_223_372_036_854_774_784.0 {
            wholeSeconds = Int64.max
        } else if rawSeconds <= -9_223_372_036_854_775_808.0 {
            wholeSeconds = Int64.min
        } else {
            wholeSeconds = Int64(rawSeconds)
        }
        let remainder = wholeSeconds % bucketIntervalSeconds
        if remainder >= 0 {
            return wholeSeconds - remainder
        }
        return wholeSeconds - remainder - bucketIntervalSeconds
    }

    /// Normalizes an account identifier or institution hint for fingerprint stability.
    public static func normalizeAccountID(_ accountID: String?) -> String {
        guard let accountID else { return "unknown" }
        let lower = accountID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let allowed = lower.unicodeScalars.compactMap { scalar -> Character? in
            if scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_") {
                return Character(scalar)
            }
            if CharacterSet.whitespaces.contains(scalar) {
                return "_"
            }
            return nil
        }
        let collapsed = String(allowed)
            .split(separator: "_", omittingEmptySubsequences: true)
            .joined(separator: "_")
        return collapsed.isEmpty ? "unknown" : collapsed
    }

    /// Normalizes a merchant name to lowercase alphanumeric words truncated to `maxLength`.
    public static func normalizeMerchantPrefix(_ merchant: String, maxLength: Int = 20) -> String {
        guard maxLength > 0 else { return "" }
        let folded = merchant
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
        var cleaned = ""
        cleaned.reserveCapacity(folded.count)
        var lastWasSpace = true
        for scalar in folded.unicodeScalars {
            let isAlnum = (scalar.value >= 97 && scalar.value <= 122) || (scalar.value >= 48 && scalar.value <= 57)
            if isAlnum {
                cleaned.unicodeScalars.append(scalar)
                lastWasSpace = false
            } else if !lastWasSpace {
                cleaned.append(" ")
                lastWasSpace = true
            }
        }
        let trimmed = cleaned.trimmingCharacters(in: .whitespaces)
        return String(trimmed.prefix(maxLength)).trimmingCharacters(in: .whitespaces)
    }

    /// Checks whether two merchant/memo strings refer to the same merchant using normalized prefixes.
    public static func merchantsMatch(_ lhs: String, _ rhs: String) -> Bool {
        let left = normalizeMerchantPrefix(lhs)
        let right = normalizeMerchantPrefix(rhs)
        guard !left.isEmpty, !right.isEmpty else { return false }
        if left == right {
            return true
        }
        let shorter = left.count <= right.count ? left : right
        let longer = left.count <= right.count ? right : left
        if shorter.count >= 4 && longer.hasPrefix(shorter) {
            return true
        }
        // Check significant first token match (e.g. "kopi kenangan" vs "kopi kenangan senopati")
        let leftTokens = left.split(separator: " ")
        let rightTokens = right.split(separator: " ")
        if let lFirst = leftTokens.first, let rFirst = rightTokens.first,
           lFirst.count >= 4, lFirst == rFirst {
            return true
        }
        return false
    }

    /// Pure-Swift RFC 6234 SHA-256 implementation returning the 32-byte digest.
    /// Exposed `internal` so unit tests can verify parity on both Linux and Apple platforms.
    internal static func pureSwiftSHA256Digest(_ message: [UInt8]) -> [UInt8] {
        let k: [UInt32] = [
            0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
            0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
            0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
            0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
            0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
            0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
            0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
            0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
        ]

        var h0: UInt32 = 0x6a09e667
        var h1: UInt32 = 0xbb67ae85
        var h2: UInt32 = 0x3c6ef372
        var h3: UInt32 = 0xa54ff53a
        var h4: UInt32 = 0x510e527f
        var h5: UInt32 = 0x9b05688c
        var h6: UInt32 = 0x1f83d9ab
        var h7: UInt32 = 0x5be0cd19

        // Pre-processing (padding)
        var padded = message
        let bitLength = UInt64(message.count) &* 8
        padded.append(0x80)
        while (padded.count % 64) != 56 {
            padded.append(0x00)
        }
        for shift in stride(from: 56, through: 0, by: -8) {
            padded.append(UInt8((bitLength >> shift) & 0xff))
        }

        // Process each 512-bit (64-byte) chunk
        var w = [UInt32](repeating: 0, count: 64)
        for chunkStart in stride(from: 0, to: padded.count, by: 64) {
            for i in 0..<16 {
                let idx = chunkStart + i * 4
                w[i] = (UInt32(padded[idx]) << 24)
                    | (UInt32(padded[idx + 1]) << 16)
                    | (UInt32(padded[idx + 2]) << 8)
                    | UInt32(padded[idx + 3])
            }
            for i in 16..<64 {
                let s0 = rotateRight(w[i - 15], by: 7) ^ rotateRight(w[i - 15], by: 18) ^ (w[i - 15] >> 3)
                let s1 = rotateRight(w[i - 2], by: 17) ^ rotateRight(w[i - 2], by: 19) ^ (w[i - 2] >> 10)
                w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
            }

            var a = h0
            var b = h1
            var c = h2
            var d = h3
            var e = h4
            var f = h5
            var g = h6
            var h = h7

            for i in 0..<64 {
                let s1 = rotateRight(e, by: 6) ^ rotateRight(e, by: 11) ^ rotateRight(e, by: 25)
                let ch = (e & f) ^ ((~e) & g)
                let temp1 = h &+ s1 &+ ch &+ k[i] &+ w[i]
                let s0 = rotateRight(a, by: 2) ^ rotateRight(a, by: 13) ^ rotateRight(a, by: 22)
                let maj = (a & b) ^ (a & c) ^ (b & c)
                let temp2 = s0 &+ maj

                h = g
                g = f
                f = e
                e = d &+ temp1
                d = c
                c = b
                b = a
                a = temp1 &+ temp2
            }

            h0 = h0 &+ a
            h1 = h1 &+ b
            h2 = h2 &+ c
            h3 = h3 &+ d
            h4 = h4 &+ e
            h5 = h5 &+ f
            h6 = h6 &+ g
            h7 = h7 &+ h
        }

        let words = [h0, h1, h2, h3, h4, h5, h6, h7]
        var result: [UInt8] = []
        result.reserveCapacity(32)
        for word in words {
            result.append(UInt8((word >> 24) & 0xff))
            result.append(UInt8((word >> 16) & 0xff))
            result.append(UInt8((word >> 8) & 0xff))
            result.append(UInt8(word & 0xff))
        }
        return result
    }

    @inline(__always)
    private static func rotateRight(_ value: UInt32, by count: UInt32) -> UInt32 {
        (value >> count) | (value << (32 - count))
    }

    private static let hexDigits: [Character] = Array("0123456789abcdef")

    @inline(__always)
    private static func hexByte(_ byte: UInt8) -> String {
        let hi = hexDigits[Int(byte >> 4)]
        let lo = hexDigits[Int(byte & 0x0f)]
        return String([hi, lo])
    }
}
