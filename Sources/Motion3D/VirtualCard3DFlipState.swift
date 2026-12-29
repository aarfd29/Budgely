import Foundation

/// Active visible face of a 3D Virtual Card in the Apple Wallet–style vault.
public enum CardFace: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case front
    case back
}

/// Pure-`Foundation` state model controlling Virtual Card 3D flip, reveal countdown,
/// frozen frost overlay, and Reduce Motion crossfade fallback.
public struct VirtualCard3DFlipState: Sendable, Equatable {
    public var face: CardFace
    public var isFrozen: Bool
    public var remainingRevealSeconds: Int
    public var maxRevealSeconds: Int

    /// Exact `Decimal` frost overlay opacity when a card is frozen (`0.55`).
    public static let frozenOverlayOpacity = Decimal(sign: .plus, exponent: -2, significand: 55)

    /// Default biometric-gated reveal duration in seconds (`30`).
    public static let defaultMaxRevealSeconds: Int = 30

    public init(
        face: CardFace = .front,
        isFrozen: Bool = false,
        remainingRevealSeconds: Int = 0,
        maxRevealSeconds: Int = VirtualCard3DFlipState.defaultMaxRevealSeconds
    ) {
        self.face = face
        self.isFrozen = isFrozen
        self.maxRevealSeconds = max(1, maxRevealSeconds)
        self.remainingRevealSeconds = remainingRevealSeconds
    }

    /// Flips between `.front` and `.back`. Flipping back to `.front` clears any active reveal timer.
    public mutating func toggle() {
        switch face {
        case .front:
            face = .back
        case .back:
            resetToFront()
        }
    }

    /// Immediately returns the card to `.front` and clears the reveal countdown.
    public mutating func resetToFront() {
        face = .front
        remainingRevealSeconds = 0
    }

    /// Starts or resets the ephemeral reveal countdown using `maxRevealSeconds`.
    public mutating func beginRevealSession() {
        face = .back
        remainingRevealSeconds = max(1, maxRevealSeconds)
    }

    /// Advances the reveal countdown by `seconds` and auto-flips to `.front` upon expiry.
    public mutating func tick(seconds: Int = 1) {
        guard seconds > 0, remainingRevealSeconds > 0 else {
            if remainingRevealSeconds <= 0 && face == .back {
                resetToFront()
            }
            return
        }
        let updated = remainingRevealSeconds - seconds
        if updated <= 0 {
            resetToFront()
        } else {
            remainingRevealSeconds = updated
        }
    }

    /// Returns `true` when Reduce Motion requires an instant opacity crossfade instead of 3D Y-axis rotation.
    public func shouldUseCrossfade(reduceMotion: Bool) -> Bool {
        reduceMotion
    }

    /// Exact `Decimal` frost overlay opacity (`0.55` when frozen, `0` otherwise).
    public var frostOverlayOpacity: Decimal {
        isFrozen ? Self.frozenOverlayOpacity : 0
    }

    /// Exact `Decimal` countdown progress clamped within `0...1` over `maxRevealSeconds`.
    public var countdownFraction: Decimal {
        guard maxRevealSeconds > 0 else {
            return 0
        }
        let clamped = min(max(remainingRevealSeconds, 0), maxRevealSeconds)
        return Decimal(clamped) / Decimal(maxRevealSeconds)
    }

    // MARK: - Visual-Only Geometry Helpers (NEVER used for accounting state)

    /// Visual-only frost overlay opacity in `[0.0, 1.0]` for SwiftUI rendering.
    public var frostOverlayOpacityVisual: Double {
        isFrozen ? 0.55 : 0.0
    }

    /// Visual-only countdown ring fraction in `[0.0, 1.0]` for SwiftUI `Circle().trim`.
    public var countdownFractionVisual: Double {
        guard maxRevealSeconds > 0 else {
            return 0.0
        }
        let clamped = min(max(remainingRevealSeconds, 0), maxRevealSeconds)
        return Double(clamped) / Double(maxRevealSeconds)
    }

    /// Visual-only Y-axis rotation angle in degrees (`0°` front, `180°` back).
    public var rotationDegreesVisual: Double {
        face == .front ? 0.0 : 180.0
    }
}
