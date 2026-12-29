import Foundation
import CoreContracts
import BudgelyLedger

#if canImport(CryptoKit)
import CryptoKit
#endif

#if canImport(Security)
import Security
#endif

/// Authenticated encrypted backup serializer using **PBKDF2-HMAC-SHA256** + **AES-256-GCM**.
///
/// - On Apple platforms (`#if canImport(CryptoKit)`), delegates to `CryptoKit.AES.GCM` and
///   `CryptoKit.HMAC<SHA256>` with `SecRandomCopyBytes`.
/// - On Linux (`#else`), executes a bit-identical pure-Swift **FIPS 180-4 SHA-256**,
///   **RFC 2898 / RFC 6070 PBKDF2-HMAC-SHA256**, and **FIPS-197 AES-256-GCM** (NIST SP 800-38D)
///   implementation seeded from `/dev/urandom`.
public enum EncryptedBackupService: Sendable {
    public static let backupVersion = 1
    public static let kdfName = "PBKDF2-HMAC-SHA256"
    public static let cipherName = "AES-256-GCM"
    public static let defaultKDFIterations = 100_000
    public static let minimumKDFIterations = 10_000
    public static let minimumPassphraseLength = 8
    public static let saltByteCount = 16
    public static let nonceByteCount = 12
    public static let tagByteCount = 16
    public static let keyByteCount = 32

    // MARK: - High-Level Backup Envelope API

    /// Validates, serializes, and encrypts `BackupPayloadV1` into an `EncryptedBackupEnvelope`.
    public static func encrypt(
        payload: BackupPayloadV1,
        passphrase: String,
        iterations: Int = defaultKDFIterations,
        createdAt: Date = Date()
    ) throws -> EncryptedBackupEnvelope {
        guard payload.backupVersion == backupVersion else {
            throw ExportError.unsupportedBackupVersion(payload.backupVersion)
        }
        guard passphrase.count >= minimumPassphraseLength else {
            throw ExportError.weakPassphrase(minLength: minimumPassphraseLength)
        }
        guard iterations >= minimumKDFIterations else {
            throw ExportError.encryptionFailed("KDF iterations must be at least \(minimumKDFIterations).")
        }

        do {
            try AccountBalanceCalculator.verifyZeroSumTrialBalance(entries: payload.entries)
        } catch {
            throw ExportError.encryptionFailed("Refusing to back up unbalanced ledger entries: \(error)")
        }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            var container = encoder.singleValueContainer()
            try container.encode(formatter.string(from: date))
        }
        encoder.outputFormatting = [.sortedKeys]

        let plaintext: Data
        do {
            plaintext = try encoder.encode(payload)
        } catch {
            throw ExportError.encryptionFailed("Failed to encode backup payload: \(error)")
        }

        let salt = try secureRandomBytes(count: saltByteCount)
        let nonce = try secureRandomBytes(count: nonceByteCount)
        let saltBase64 = salt.base64EncodedString()

        let key = try pbkdf2HMACSHA256(
            password: Data(passphrase.utf8),
            salt: salt,
            iterations: iterations,
            keyByteCount: keyByteCount
        )

        let aad = envelopeAAD(
            backupVersion: backupVersion,
            kdf: kdfName,
            iterations: iterations,
            cipher: cipherName,
            saltBase64: saltBase64
        )

        let (ciphertext, tag) = try aes256GCMEncrypt(
            key: key,
            nonce: nonce,
            plaintext: plaintext,
            aad: aad
        )

        return EncryptedBackupEnvelope(
            backupVersion: backupVersion,
            kdf: kdfName,
            kdfIterations: iterations,
            cipher: cipherName,
            saltBase64: saltBase64,
            nonceBase64: nonce.base64EncodedString(),
            ciphertextBase64: ciphertext.base64EncodedString(),
            tagBase64: tag.base64EncodedString(),
            createdAt: createdAt
        )
    }

    /// Authenticates and decrypts an `EncryptedBackupEnvelope`, rejecting tampered metadata,
    /// wrong passphrases, unsupported versions, and unbalanced restored journal entries.
    public static func decrypt(
        envelope: EncryptedBackupEnvelope,
        passphrase: String
    ) throws -> BackupPayloadV1 {
        guard envelope.backupVersion == backupVersion else {
            throw ExportError.unsupportedBackupVersion(envelope.backupVersion)
        }
        guard envelope.kdf == kdfName, envelope.cipher == cipherName else {
            throw ExportError.corruptedEnvelope("Unsupported KDF or cipher parameters.")
        }
        guard envelope.kdfIterations >= minimumKDFIterations else {
            throw ExportError.corruptedEnvelope("KDF iteration count below minimum policy.")
        }
        guard let salt = Data(base64Encoded: envelope.saltBase64), salt.count == saltByteCount else {
            throw ExportError.corruptedEnvelope("Invalid backup salt.")
        }
        guard let nonce = Data(base64Encoded: envelope.nonceBase64), nonce.count == nonceByteCount else {
            throw ExportError.corruptedEnvelope("Invalid backup nonce.")
        }
        guard let ciphertext = Data(base64Encoded: envelope.ciphertextBase64) else {
            throw ExportError.corruptedEnvelope("Invalid backup ciphertext encoding.")
        }
        guard let tag = Data(base64Encoded: envelope.tagBase64), tag.count == tagByteCount else {
            throw ExportError.corruptedEnvelope("Invalid backup authentication tag.")
        }

        let key = try pbkdf2HMACSHA256(
            password: Data(passphrase.utf8),
            salt: salt,
            iterations: envelope.kdfIterations,
            keyByteCount: keyByteCount
        )

        let aad = envelopeAAD(
            backupVersion: envelope.backupVersion,
            kdf: envelope.kdf,
            iterations: envelope.kdfIterations,
            cipher: envelope.cipher,
            saltBase64: envelope.saltBase64
        )

        let plaintext = try aes256GCMDecrypt(
            key: key,
            nonce: nonce,
            ciphertext: ciphertext,
            tag: tag,
            aad: aad
        )

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = fractional.date(from: string) {
                return date
            }
            let standard = ISO8601DateFormatter()
            standard.formatOptions = [.withInternetDateTime]
            if let date = standard.date(from: string) {
                return date
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO-8601 date: \(string)")
        }

        let payload: BackupPayloadV1
        do {
            payload = try decoder.decode(BackupPayloadV1.self, from: plaintext)
        } catch {
            throw ExportError.corruptedEnvelope("Decrypted payload is not valid BackupPayloadV1 JSON.")
        }

        guard payload.backupVersion == backupVersion else {
            throw ExportError.unsupportedBackupVersion(payload.backupVersion)
        }

        do {
            try AccountBalanceCalculator.verifyZeroSumTrialBalance(entries: payload.entries)
        } catch {
            throw ExportError.corruptedEnvelope("Restored backup contains unbalanced ledger entries: \(error)")
        }

        return payload
    }

    // MARK: - Exposed RFC 6070 / NIST SP 800-38D Crypto Primitives

    /// Derives `keyByteCount` bytes using RFC 2898 / RFC 6070 **PBKDF2-HMAC-SHA256**.
    public static func pbkdf2HMACSHA256(
        password: Data,
        salt: Data,
        iterations: Int,
        keyByteCount: Int
    ) throws -> Data {
        guard iterations >= 1 else {
            throw ExportError.encryptionFailed("PBKDF2 iterations must be >= 1.")
        }
        guard keyByteCount >= 1 else {
            throw ExportError.encryptionFailed("PBKDF2 keyByteCount must be >= 1.")
        }

        let hashLength = 32
        let blockCount = (keyByteCount + hashLength - 1) / hashLength
        var derived = [UInt8]()
        derived.reserveCapacity(blockCount * hashLength)

        let passwordBytes = Array(password)
        let saltBytes = Array(salt)

        #if canImport(CryptoKit)
        let symKey = SymmetricKey(data: passwordBytes)
        for blockIndex in 1...blockCount {
            var blockInput = saltBytes
            blockInput.append(UInt8((blockIndex >> 24) & 0xFF))
            blockInput.append(UInt8((blockIndex >> 16) & 0xFF))
            blockInput.append(UInt8((blockIndex >> 8) & 0xFF))
            blockInput.append(UInt8(blockIndex & 0xFF))

            var u = Array(HMAC<SHA256>.authenticationCode(for: blockInput, using: symKey))
            var t = u
            if iterations > 1 {
                for _ in 2...iterations {
                    u = Array(HMAC<SHA256>.authenticationCode(for: u, using: symKey))
                    for i in 0..<hashLength {
                        t[i] ^= u[i]
                    }
                }
            }
            derived.append(contentsOf: t)
        }
        #else
        let preparedKey = PureHMACSHA256(key: passwordBytes)
        var blockInput = [UInt8]()
        blockInput.reserveCapacity(saltBytes.count + 4)

        for blockIndex in 1...blockCount {
            blockInput.removeAll(keepingCapacity: true)
            blockInput.append(contentsOf: saltBytes)
            blockInput.append(UInt8((blockIndex >> 24) & 0xFF))
            blockInput.append(UInt8((blockIndex >> 16) & 0xFF))
            blockInput.append(UInt8((blockIndex >> 8) & 0xFF))
            blockInput.append(UInt8(blockIndex & 0xFF))

            var u = preparedKey.authenticate(blockInput)
            var t = u
            if iterations > 1 {
                for _ in 2...iterations {
                    u = preparedKey.authenticate(u)
                    for i in 0..<hashLength {
                        t[i] ^= u[i]
                    }
                }
            }
            derived.append(contentsOf: t)
        }
        #endif

        return Data(derived.prefix(keyByteCount))
    }

    /// Encrypts `plaintext` using **AES-256-GCM** (32-byte key, 12-byte nonce, 16-byte tag).
    public static func aes256GCMEncrypt(
        key: Data,
        nonce: Data,
        plaintext: Data,
        aad: Data = Data()
    ) throws -> (ciphertext: Data, tag: Data) {
        guard key.count == keyByteCount else {
            throw ExportError.encryptionFailed("AES-256-GCM key must be 32 bytes.")
        }
        guard nonce.count == nonceByteCount else {
            throw ExportError.encryptionFailed("AES-256-GCM nonce must be 12 bytes.")
        }

        #if canImport(CryptoKit)
        do {
            let gcmNonce = try AES.GCM.Nonce(data: nonce)
            let symKey = SymmetricKey(data: key)
            let sealed = try AES.GCM.seal(plaintext, using: symKey, nonce: gcmNonce, authenticating: aad)
            return (ciphertext: sealed.ciphertext, tag: sealed.tag)
        } catch {
            throw ExportError.encryptionFailed("CryptoKit AES-GCM seal failed: \(error)")
        }
        #else
        let (ct, tag) = PureAES256GCM.encrypt(
            key: Array(key),
            nonce: Array(nonce),
            plaintext: Array(plaintext),
            aad: Array(aad)
        )
        return (ciphertext: Data(ct), tag: Data(tag))
        #endif
    }

    /// Authenticates and decrypts **AES-256-GCM** ciphertext (constant-time tag check).
    public static func aes256GCMDecrypt(
        key: Data,
        nonce: Data,
        ciphertext: Data,
        tag: Data,
        aad: Data = Data()
    ) throws -> Data {
        guard key.count == keyByteCount else {
            throw ExportError.corruptedEnvelope("AES-256-GCM key must be 32 bytes.")
        }
        guard nonce.count == nonceByteCount else {
            throw ExportError.corruptedEnvelope("AES-256-GCM nonce must be 12 bytes.")
        }
        guard tag.count == tagByteCount else {
            throw ExportError.corruptedEnvelope("AES-256-GCM tag must be 16 bytes.")
        }

        #if canImport(CryptoKit)
        do {
            let gcmNonce = try AES.GCM.Nonce(data: nonce)
            let symKey = SymmetricKey(data: key)
            let box = try AES.GCM.SealedBox(nonce: gcmNonce, ciphertext: ciphertext, tag: tag)
            return try AES.GCM.open(box, using: symKey, authenticating: aad)
        } catch {
            throw ExportError.decryptionAuthenticationFailed
        }
        #else
        guard let plaintext = PureAES256GCM.decrypt(
            key: Array(key),
            nonce: Array(nonce),
            ciphertext: Array(ciphertext),
            tag: Array(tag),
            aad: Array(aad)
        ) else {
            throw ExportError.decryptionAuthenticationFailed
        }
        return Data(plaintext)
        #endif
    }

    // MARK: - Helpers

    private static func envelopeAAD(
        backupVersion: Int,
        kdf: String,
        iterations: Int,
        cipher: String,
        saltBase64: String
    ) -> Data {
        Data("budgely-backup-v\(backupVersion)|\(kdf)|\(cipher)|\(iterations)|\(saltBase64)".utf8)
    }

    private static func secureRandomBytes(count: Int) throws -> Data {
        guard count > 0 else { return Data() }

        #if canImport(Security)
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        guard status == errSecSuccess else {
            throw ExportError.encryptionFailed("CSPRNG failed with OSStatus \(status).")
        }
        return Data(bytes)
        #else
        guard let handle = FileHandle(forReadingAtPath: "/dev/urandom") else {
            throw ExportError.encryptionFailed("Unable to open /dev/urandom for cryptographic randomness.")
        }
        defer { try? handle.close() }
        var collected = Data()
        collected.reserveCapacity(count)
        while collected.count < count {
            let chunk = try handle.read(upToCount: count - collected.count) ?? Data()
            guard !chunk.isEmpty else {
                throw ExportError.encryptionFailed("Unexpected EOF reading /dev/urandom.")
            }
            collected.append(chunk)
        }
        return collected
        #endif
    }
}

// MARK: - Pure-Swift Cryptographic Fallbacks (Linux CI / Non-CryptoKit Platforms)

#if !canImport(CryptoKit)

/// FIPS 180-4 SHA-256 pure-Swift implementation.
private enum PureSHA256 {
    private static let k: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ]

    static let initialState: [UInt32] = [
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
        0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
    ]

    static func hash(_ message: [UInt8]) -> [UInt8] {
        var state = initialState
        var padded = message
        let bitLen = UInt64(message.count) &* 8
        padded.append(0x80)
        while (padded.count % 64) != 56 {
            padded.append(0x00)
        }
        for shift in stride(from: 56, through: 0, by: -8) {
            padded.append(UInt8((bitLen >> shift) & 0xFF))
        }

        padded.withUnsafeBufferPointer { buf in
            var offset = 0
            while offset < buf.count {
                compress(state: &state, block: buf.baseAddress! + offset)
                offset += 64
            }
        }
        return encodeState(state)
    }

    static func compress(state: inout [UInt32], block: UnsafePointer<UInt8>) {
        var w = [UInt32](repeating: 0, count: 64)
        for i in 0..<16 {
            let b = i * 4
            w[i] = (UInt32(block[b]) << 24)
                | (UInt32(block[b + 1]) << 16)
                | (UInt32(block[b + 2]) << 8)
                | UInt32(block[b + 3])
        }
        for i in 16..<64 {
            let s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3)
            let s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10)
            w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
        }

        var a = state[0]
        var b = state[1]
        var c = state[2]
        var d = state[3]
        var e = state[4]
        var f = state[5]
        var g = state[6]
        var h = state[7]

        for i in 0..<64 {
            let s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)
            let ch = (e & f) ^ ((~e) & g)
            let temp1 = h &+ s1 &+ ch &+ k[i] &+ w[i]
            let s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)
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

        state[0] = state[0] &+ a
        state[1] = state[1] &+ b
        state[2] = state[2] &+ c
        state[3] = state[3] &+ d
        state[4] = state[4] &+ e
        state[5] = state[5] &+ f
        state[6] = state[6] &+ g
        state[7] = state[7] &+ h
    }

    static func encodeState(_ state: [UInt32]) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: 32)
        for i in 0..<8 {
            let v = state[i]
            let b = i * 4
            out[b] = UInt8((v >> 24) & 0xFF)
            out[b + 1] = UInt8((v >> 16) & 0xFF)
            out[b + 2] = UInt8((v >> 8) & 0xFF)
            out[b + 3] = UInt8(v & 0xFF)
        }
        return out
    }

    @inline(__always)
    private static func rotr(_ x: UInt32, _ n: UInt32) -> UInt32 {
        (x >> n) | (x << (32 - n))
    }
}

/// RFC 2104 HMAC-SHA256 with precomputed inner/outer SHA-256 mid-states for fast PBKDF2.
private struct PureHMACSHA256: Sendable {
    private let innerState: [UInt32]
    private let outerState: [UInt32]

    init(key: [UInt8]) {
        var keyBlock = [UInt8](repeating: 0, count: 64)
        if key.count > 64 {
            let hashed = PureSHA256.hash(key)
            for i in 0..<32 {
                keyBlock[i] = hashed[i]
            }
        } else {
            for i in 0..<key.count {
                keyBlock[i] = key[i]
            }
        }

        var ipad = [UInt8](repeating: 0, count: 64)
        var opad = [UInt8](repeating: 0, count: 64)
        for i in 0..<64 {
            ipad[i] = keyBlock[i] ^ 0x36
            opad[i] = keyBlock[i] ^ 0x5C
        }

        var iState = PureSHA256.initialState
        ipad.withUnsafeBufferPointer { buf in
            PureSHA256.compress(state: &iState, block: buf.baseAddress!)
        }
        var oState = PureSHA256.initialState
        opad.withUnsafeBufferPointer { buf in
            PureSHA256.compress(state: &oState, block: buf.baseAddress!)
        }

        self.innerState = iState
        self.outerState = oState
    }

    func authenticate(_ message: [UInt8]) -> [UInt8] {
        // Inner hash starting from precomputed mid-state (64 bytes already consumed)
        var iState = innerState
        let innerTotalLen = UInt64(64 + message.count) &* 8
        var innerBuf = message
        innerBuf.append(0x80)
        while (innerBuf.count % 64) != 56 {
            innerBuf.append(0x00)
        }
        for shift in stride(from: 56, through: 0, by: -8) {
            innerBuf.append(UInt8((innerTotalLen >> shift) & 0xFF))
        }
        innerBuf.withUnsafeBufferPointer { buf in
            var offset = 0
            while offset < buf.count {
                PureSHA256.compress(state: &iState, block: buf.baseAddress! + offset)
                offset += 64
            }
        }
        let innerDigest = PureSHA256.encodeState(iState)

        // Outer hash starting from precomputed mid-state (64 bytes already consumed, 32-byte digest follows)
        var oState = outerState
        var outerBlock = [UInt8](repeating: 0, count: 64)
        for i in 0..<32 {
            outerBlock[i] = innerDigest[i]
        }
        outerBlock[32] = 0x80
        // Total outer message length = (64 + 32) * 8 = 768 bits = 0x0300
        outerBlock[62] = 0x03
        outerBlock[63] = 0x00
        outerBlock.withUnsafeBufferPointer { buf in
            PureSHA256.compress(state: &oState, block: buf.baseAddress!)
        }
        return PureSHA256.encodeState(oState)
    }
}

/// FIPS-197 AES-256 block cipher + NIST SP 800-38D GCM authenticated encryption.
private enum PureAES256GCM {
    private static let sbox: [UInt8] = [
        0x63, 0x7c, 0x77, 0x7b, 0xf2, 0x6b, 0x6f, 0xc5, 0x30, 0x01, 0x67, 0x2b, 0xfe, 0xd7, 0xab, 0x76,
        0xca, 0x82, 0xc9, 0x7d, 0xfa, 0x59, 0x47, 0xf0, 0xad, 0xd4, 0xa2, 0xaf, 0x9c, 0xa4, 0x72, 0xc0,
        0xb7, 0xfd, 0x93, 0x26, 0x36, 0x3f, 0xf7, 0xcc, 0x34, 0xa5, 0xe5, 0xf1, 0x71, 0xd8, 0x31, 0x15,
        0x04, 0xc7, 0x23, 0xc3, 0x18, 0x96, 0x05, 0x9a, 0x07, 0x12, 0x80, 0xe2, 0xeb, 0x27, 0xb2, 0x75,
        0x09, 0x83, 0x2c, 0x1a, 0x1b, 0x6e, 0x5a, 0xa0, 0x52, 0x3b, 0xd6, 0xb3, 0x29, 0xe3, 0x2f, 0x84,
        0x53, 0xd1, 0x00, 0xed, 0x20, 0xfc, 0xb1, 0x5b, 0x6a, 0xcb, 0xbe, 0x39, 0x4a, 0x4c, 0x58, 0xcf,
        0xd0, 0xef, 0xaa, 0xfb, 0x43, 0x4d, 0x33, 0x85, 0x45, 0xf9, 0x02, 0x7f, 0x50, 0x3c, 0x9f, 0xa8,
        0x51, 0xa3, 0x40, 0x8f, 0x92, 0x9d, 0x38, 0xf5, 0xbc, 0xb6, 0xda, 0x21, 0x10, 0xff, 0xf3, 0xd2,
        0xcd, 0x0c, 0x13, 0xec, 0x5f, 0x97, 0x44, 0x17, 0xc4, 0xa7, 0x7e, 0x3d, 0x64, 0x5d, 0x19, 0x73,
        0x60, 0x81, 0x4f, 0xdc, 0x22, 0x2a, 0x90, 0x88, 0x46, 0xee, 0xb8, 0x14, 0xde, 0x5e, 0x0b, 0xdb,
        0xe0, 0x32, 0x3a, 0x0a, 0x49, 0x06, 0x24, 0x5c, 0xc2, 0xd3, 0xac, 0x62, 0x91, 0x95, 0xe4, 0x79,
        0xe7, 0xc8, 0x37, 0x6d, 0x8d, 0xd5, 0x4e, 0xa9, 0x6c, 0x56, 0xf4, 0xea, 0x65, 0x7a, 0xae, 0x08,
        0xba, 0x78, 0x25, 0x2e, 0x1c, 0xa6, 0xb4, 0xc6, 0xe8, 0xdd, 0x74, 0x1f, 0x4b, 0xbd, 0x8b, 0x8a,
        0x70, 0x3e, 0xb5, 0x66, 0x48, 0x03, 0xf6, 0x0e, 0x61, 0x35, 0x57, 0xb9, 0x86, 0xc1, 0x1d, 0x9e,
        0xe1, 0xf8, 0x98, 0x11, 0x69, 0xd9, 0x8e, 0x94, 0x9b, 0x1e, 0x87, 0xe9, 0xce, 0x55, 0x28, 0xdf,
        0x8c, 0xa1, 0x89, 0x0d, 0xbf, 0xe6, 0x42, 0x68, 0x41, 0x99, 0x2d, 0x0f, 0xb0, 0x54, 0xbb, 0x16,
    ]

    private static let rcon: [UInt8] = [
        0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x80, 0x1b, 0x36,
    ]

    static func encrypt(
        key: [UInt8],
        nonce: [UInt8],
        plaintext: [UInt8],
        aad: [UInt8]
    ) -> (ciphertext: [UInt8], tag: [UInt8]) {
        let roundKeys = expandKey256(key)
        let h = aes256EncryptBlock([UInt8](repeating: 0, count: 16), roundKeys: roundKeys)

        var j0 = nonce
        j0.append(contentsOf: [0x00, 0x00, 0x00, 0x01])

        var counter = j0
        inc32(&counter)
        let ciphertext = gctr(icb: counter, input: plaintext, roundKeys: roundKeys)

        let s = ghash(h: h, aad: aad, ciphertext: ciphertext)
        let tagMask = aes256EncryptBlock(j0, roundKeys: roundKeys)
        var tag = [UInt8](repeating: 0, count: 16)
        for i in 0..<16 {
            tag[i] = tagMask[i] ^ s[i]
        }
        return (ciphertext: ciphertext, tag: tag)
    }

    static func decrypt(
        key: [UInt8],
        nonce: [UInt8],
        ciphertext: [UInt8],
        tag: [UInt8],
        aad: [UInt8]
    ) -> [UInt8]? {
        let roundKeys = expandKey256(key)
        let h = aes256EncryptBlock([UInt8](repeating: 0, count: 16), roundKeys: roundKeys)

        var j0 = nonce
        j0.append(contentsOf: [0x00, 0x00, 0x00, 0x01])

        let s = ghash(h: h, aad: aad, ciphertext: ciphertext)
        let tagMask = aes256EncryptBlock(j0, roundKeys: roundKeys)
        var expectedTag = [UInt8](repeating: 0, count: 16)
        for i in 0..<16 {
            expectedTag[i] = tagMask[i] ^ s[i]
        }

        // Constant-time authentication tag comparison
        guard constantTimeEqual(expectedTag, tag) else {
            return nil
        }

        var counter = j0
        inc32(&counter)
        return gctr(icb: counter, input: ciphertext, roundKeys: roundKeys)
    }

    private static func constantTimeEqual(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<a.count {
            diff |= a[i] ^ b[i]
        }
        return diff == 0
    }

    private static func gctr(icb: [UInt8], input: [UInt8], roundKeys: [UInt8]) -> [UInt8] {
        guard !input.isEmpty else { return [] }
        var output = [UInt8](repeating: 0, count: input.count)
        var cb = icb
        var offset = 0
        while offset < input.count {
            let keystream = aes256EncryptBlock(cb, roundKeys: roundKeys)
            let chunkLen = min(16, input.count - offset)
            for i in 0..<chunkLen {
                output[offset + i] = input[offset + i] ^ keystream[i]
            }
            offset += chunkLen
            inc32(&cb)
        }
        return output
    }

    @inline(__always)
    private static func inc32(_ block: inout [UInt8]) {
        var value = (UInt32(block[12]) << 24)
            | (UInt32(block[13]) << 16)
            | (UInt32(block[14]) << 8)
            | UInt32(block[15])
        value = value &+ 1
        block[12] = UInt8((value >> 24) & 0xFF)
        block[13] = UInt8((value >> 16) & 0xFF)
        block[14] = UInt8((value >> 8) & 0xFF)
        block[15] = UInt8(value & 0xFF)
    }

    private static func ghash(h: [UInt8], aad: [UInt8], ciphertext: [UInt8]) -> [UInt8] {
        let hPair = bytesToUInt64Pair(h)
        var yHi: UInt64 = 0
        var yLo: UInt64 = 0

        func absorb(_ data: [UInt8]) {
            var offset = 0
            while offset < data.count {
                var block = [UInt8](repeating: 0, count: 16)
                let len = min(16, data.count - offset)
                for i in 0..<len {
                    block[i] = data[offset + i]
                }
                let xPair = bytesToUInt64Pair(block)
                yHi ^= xPair.hi
                yLo ^= xPair.lo
                (yHi, yLo) = gf128Multiply(xHi: yHi, xLo: yLo, yHi: hPair.hi, yLo: hPair.lo)
                offset += 16
            }
        }

        absorb(aad)
        absorb(ciphertext)

        let aadBits = UInt64(aad.count) &* 8
        let ctBits = UInt64(ciphertext.count) &* 8
        yHi ^= aadBits
        yLo ^= ctBits
        (yHi, yLo) = gf128Multiply(xHi: yHi, xLo: yLo, yHi: hPair.hi, yLo: hPair.lo)

        return uint64PairToBytes(hi: yHi, lo: yLo)
    }

    /// NIST SP 800-38D Algorithm 1 multiplication in GF(2^128) with R = 0xE1 << 120.
    private static func gf128Multiply(
        xHi: UInt64,
        xLo: UInt64,
        yHi: UInt64,
        yLo: UInt64
    ) -> (hi: UInt64, lo: UInt64) {
        var zHi: UInt64 = 0
        var zLo: UInt64 = 0
        var vHi = yHi
        var vLo = yLo

        for i in 0..<64 {
            if ((xHi >> (63 - i)) & 1) == 1 {
                zHi ^= vHi
                zLo ^= vLo
            }
            let lsb = vLo & 1
            vLo = (vLo >> 1) | ((vHi & 1) << 63)
            vHi >>= 1
            if lsb == 1 {
                vHi ^= 0xE100_0000_0000_0000
            }
        }
        for i in 0..<64 {
            if ((xLo >> (63 - i)) & 1) == 1 {
                zHi ^= vHi
                zLo ^= vLo
            }
            let lsb = vLo & 1
            vLo = (vLo >> 1) | ((vHi & 1) << 63)
            vHi >>= 1
            if lsb == 1 {
                vHi ^= 0xE100_0000_0000_0000
            }
        }
        return (zHi, zLo)
    }

    private static func expandKey256(_ key: [UInt8]) -> [UInt8] {
        // 15 round keys * 16 bytes = 240 bytes (60 words of 4 bytes)
        var expanded = [UInt8](repeating: 0, count: 240)
        for i in 0..<32 {
            expanded[i] = key[i]
        }

        var temp = [UInt8](repeating: 0, count: 4)
        var i = 8
        while i < 60 {
            let prev = (i - 1) * 4
            temp[0] = expanded[prev]
            temp[1] = expanded[prev + 1]
            temp[2] = expanded[prev + 2]
            temp[3] = expanded[prev + 3]

            if i % 8 == 0 {
                // RotWord + SubWord + Rcon
                let t0 = temp[0]
                temp[0] = sbox[Int(temp[1])] ^ rcon[(i / 8) - 1]
                temp[1] = sbox[Int(temp[2])]
                temp[2] = sbox[Int(temp[3])]
                temp[3] = sbox[Int(t0)]
            } else if i % 8 == 4 {
                // SubWord only (AES-256 requirement)
                temp[0] = sbox[Int(temp[0])]
                temp[1] = sbox[Int(temp[1])]
                temp[2] = sbox[Int(temp[2])]
                temp[3] = sbox[Int(temp[3])]
            }

            let dst = i * 4
            let ref = (i - 8) * 4
            expanded[dst] = expanded[ref] ^ temp[0]
            expanded[dst + 1] = expanded[ref + 1] ^ temp[1]
            expanded[dst + 2] = expanded[ref + 2] ^ temp[2]
            expanded[dst + 3] = expanded[ref + 3] ^ temp[3]
            i += 1
        }
        return expanded
    }

    private static func aes256EncryptBlock(_ input: [UInt8], roundKeys: [UInt8]) -> [UInt8] {
        var state = input
        addRoundKey(&state, roundKeys: roundKeys, round: 0)

        for round in 1...13 {
            // SubBytes
            for i in 0..<16 {
                state[i] = sbox[Int(state[i])]
            }
            // ShiftRows
            let t1 = state[1]
            state[1] = state[5]; state[5] = state[9]; state[9] = state[13]; state[13] = t1
            let t2 = state[2]; let t6 = state[6]
            state[2] = state[10]; state[6] = state[14]; state[10] = t2; state[14] = t6
            let t15 = state[15]
            state[15] = state[11]; state[11] = state[7]; state[7] = state[3]; state[3] = t15

            // MixColumns
            for col in 0..<4 {
                let c = col * 4
                let s0 = state[c]
                let s1 = state[c + 1]
                let s2 = state[c + 2]
                let s3 = state[c + 3]
                let x0 = xtime(s0)
                let x1 = xtime(s1)
                let x2 = xtime(s2)
                let x3 = xtime(s3)
                state[c] = x0 ^ (x1 ^ s1) ^ s2 ^ s3
                state[c + 1] = s0 ^ x1 ^ (x2 ^ s2) ^ s3
                state[c + 2] = s0 ^ s1 ^ x2 ^ (x3 ^ s3)
                state[c + 3] = (x0 ^ s0) ^ s1 ^ s2 ^ x3
            }

            addRoundKey(&state, roundKeys: roundKeys, round: round)
        }

        // Final round (14): no MixColumns
        for i in 0..<16 {
            state[i] = sbox[Int(state[i])]
        }
        let t1 = state[1]
        state[1] = state[5]; state[5] = state[9]; state[9] = state[13]; state[13] = t1
        let t2 = state[2]; let t6 = state[6]
        state[2] = state[10]; state[6] = state[14]; state[10] = t2; state[14] = t6
        let t15 = state[15]
        state[15] = state[11]; state[11] = state[7]; state[7] = state[3]; state[3] = t15
        addRoundKey(&state, roundKeys: roundKeys, round: 14)

        return state
    }

    @inline(__always)
    private static func addRoundKey(_ state: inout [UInt8], roundKeys: [UInt8], round: Int) {
        let base = round * 16
        for i in 0..<16 {
            state[i] ^= roundKeys[base + i]
        }
    }

    @inline(__always)
    private static func xtime(_ x: UInt8) -> UInt8 {
        (x << 1) ^ (((x & 0x80) != 0) ? 0x1B : 0x00)
    }

    private static func bytesToUInt64Pair(_ bytes: [UInt8]) -> (hi: UInt64, lo: UInt64) {
        var hi: UInt64 = 0
        var lo: UInt64 = 0
        for i in 0..<8 {
            hi = (hi << 8) | UInt64(bytes[i])
            lo = (lo << 8) | UInt64(bytes[i + 8])
        }
        return (hi, lo)
    }

    private static func uint64PairToBytes(hi: UInt64, lo: UInt64) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: 16)
        for i in 0..<8 {
            out[i] = UInt8((hi >> ((7 - i) * 8)) & 0xFF)
            out[i + 8] = UInt8((lo >> ((7 - i) * 8)) & 0xFF)
        }
        return out
    }
}

#endif
