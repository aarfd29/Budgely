import Foundation

/// Pure-`Foundation` RFC 9562 time-ordered UUIDv7 generator.
public enum UUIDv7 {
    /// Generates a new UUIDv7 encoding the provided timestamp in milliseconds since Unix epoch.
    public static func generate(at date: Date = Date()) -> UUID {
        var rng = SystemRandomNumberGenerator()
        return generate(at: date, using: &rng)
    }

    /// Generates a new UUIDv7 using a caller-supplied random number generator for deterministic tests.
    public static func generate<RNG: RandomNumberGenerator>(
        at date: Date = Date(),
        using generator: inout RNG
    ) -> UUID {
        let rawSeconds = date.timeIntervalSince1970
        let clampedSeconds = rawSeconds.isFinite ? max(0, rawSeconds) : 0
        let millisScaled = (clampedSeconds * 1_000.0).rounded(.down)
        let maxTimestampMs: UInt64 = (1 << 48) - 1
        let timestampMs: UInt64
        if millisScaled >= 281_474_976_710_655.0 {
            timestampMs = maxTimestampMs
        } else {
            timestampMs = UInt64(millisScaled)
        }

        let randomA: UInt64 = generator.next()
        let randomB: UInt64 = generator.next()

        let b0 = UInt8((timestampMs >> 40) & 0xFF)
        let b1 = UInt8((timestampMs >> 32) & 0xFF)
        let b2 = UInt8((timestampMs >> 24) & 0xFF)
        let b3 = UInt8((timestampMs >> 16) & 0xFF)
        let b4 = UInt8((timestampMs >> 8) & 0xFF)
        let b5 = UInt8(timestampMs & 0xFF)

        // Version 7 (0b0111) in the upper 4 bits of byte 6, followed by 12 random bits.
        let b6 = UInt8(0x70) | UInt8((randomA >> 8) & 0x0F)
        let b7 = UInt8(randomA & 0xFF)

        // RFC 9562 variant (0b10) in the upper 2 bits of byte 8, followed by 62 random bits.
        let b8 = UInt8(0x80) | UInt8((randomB >> 56) & 0x3F)
        let b9 = UInt8((randomB >> 48) & 0xFF)
        let b10 = UInt8((randomB >> 40) & 0xFF)
        let b11 = UInt8((randomB >> 32) & 0xFF)
        let b12 = UInt8((randomB >> 24) & 0xFF)
        let b13 = UInt8((randomB >> 16) & 0xFF)
        let b14 = UInt8((randomB >> 8) & 0xFF)
        let b15 = UInt8(randomB & 0xFF)

        return UUID(uuid: (b0, b1, b2, b3, b4, b5, b6, b7, b8, b9, b10, b11, b12, b13, b14, b15))
    }
}
