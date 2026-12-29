import Foundation

// MARK: - Sync Contracts

/// Entity categories replicated through Budgely's local-first outbox queue.
public enum SyncEntityType: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case account
    case journalEntry
    case budget
    case savingsGoal
    case recurringBill
    case splitGroup
    case virtualCard
}

/// Outbox mutation operation dispatched to Supabase ACID RPCs or metadata endpoints.
public enum SyncOperation: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case upsertAccount
    case postJournalEntry
    case reverseJournalEntry
    case upsertMetadata
    case deleteMetadata
}

/// Lifecycle state of an individual record in the durable sync outbox.
public enum SyncOutboxStatus: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case pending
    case inFlight
    case synced
    case deadLetter
}

/// Immutable DTO snapshot representing a queued local-first sync mutation.
public struct SyncOutboxItemDTO: Sendable, Equatable, Hashable, Codable, Identifiable {
    public let id: UUID
    public let userID: UUID
    public let entityType: SyncEntityType
    public let entityID: UUID
    public let operation: SyncOperation
    public let payloadJSON: Data
    public let idempotencyKey: UUID
    public let status: SyncOutboxStatus
    public let attemptCount: Int
    public let nextRetryAt: Date?
    public let lastError: String?
    public let createdAt: Date
    public let updatedAt: Date

    public init(
        id: UUID = UUIDv7.generate(),
        userID: UUID,
        entityType: SyncEntityType,
        entityID: UUID,
        operation: SyncOperation,
        payloadJSON: Data,
        idempotencyKey: UUID = UUIDv7.generate(),
        status: SyncOutboxStatus = .pending,
        attemptCount: Int = 0,
        nextRetryAt: Date? = nil,
        lastError: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.userID = userID
        self.entityType = entityType
        self.entityID = entityID
        self.operation = operation
        self.payloadJSON = payloadJSON
        self.idempotencyKey = idempotencyKey
        self.status = status
        self.attemptCount = attemptCount
        self.nextRetryAt = nextRetryAt
        self.lastError = lastError
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// Observable high-level synchronization status surfaced to UI pills and banners.
public enum SyncState: Sendable, Equatable {
    case idle
    case syncing
    case queued(Int)
    case error(message: String, retryable: Bool)
}

/// Server-side progression watermark used for incremental delta pulls.
public struct SyncCursor: Sendable, Equatable, Codable {
    public let lastSyncedAt: Date
    public let lastEntryID: UUID?
    public let accountsLastSyncedAt: Date?
    public let entriesLastSyncedAt: Date?
    public let accountsCursorRaw: String?
    public let entriesCursorRaw: String?

    public init(
        lastSyncedAt: Date,
        lastEntryID: UUID? = nil,
        accountsLastSyncedAt: Date? = nil,
        entriesLastSyncedAt: Date? = nil,
        accountsCursorRaw: String? = nil,
        entriesCursorRaw: String? = nil
    ) {
        self.lastSyncedAt = lastSyncedAt
        self.lastEntryID = lastEntryID
        self.accountsLastSyncedAt = accountsLastSyncedAt
        self.entriesLastSyncedAt = entriesLastSyncedAt
        self.accountsCursorRaw = accountsCursorRaw
        self.entriesCursorRaw = entriesCursorRaw
    }
}

/// Delta payload returned from the remote backend since a given `SyncCursor`.
public struct RemoteDeltaBatch: Sendable, Equatable, Codable {
    public let accounts: [AccountDTO]
    public let entries: [PostedJournalEntry]
    public let serverTimestamp: Date

    public init(
        accounts: [AccountDTO],
        entries: [PostedJournalEntry],
        serverTimestamp: Date
    ) {
        self.accounts = accounts
        self.entries = entries
        self.serverTimestamp = serverTimestamp
    }
}

/// Server acknowledgement outcome for an idempotent outbox push.
public enum OutboxPushOutcome: Sendable, Equatable {
    case accepted(serverUpdatedAt: Date)
    case idempotentReplay(serverUpdatedAt: Date)
}

/// Typed errors emitted by outbox workers, transports, and remote delta merging.
public enum SyncError: Error, Sendable, Equatable {
    case unauthorized
    case networkUnavailable
    case transientServerError(statusCode: Int, message: String)
    case nonRetryableRejection(statusCode: Int, message: String)
    case invalidPayload(String)
    case invalidConfiguration(String)
    case outboxItemNotFound(UUID)
}

/// Persistence boundary coordinating outbox durability, cursors, and remote delta ingestion.
public protocol LocalSyncStore: Sendable {
    func pendingOutboxItems(asOf: Date) async -> [SyncOutboxItemDTO]
    func allOutboxItems() async -> [SyncOutboxItemDTO]
    func markOutboxInFlight(id: UUID, at: Date) async throws
    func markOutboxSynced(id: UUID, at: Date) async throws
    func markOutboxRetry(id: UUID, error: String, nextRetryAt: Date, at: Date) async throws
    func markOutboxDeadLetter(id: UUID, error: String, at: Date) async throws
    func resetStaleInFlightOutboxItems(at: Date) async
    func resetOutboxToPending(id: UUID, at: Date) async throws
    func syncCursor() async -> SyncCursor?
    func updateSyncCursor(_ cursor: SyncCursor) async
    func applyRemoteDelta(_ batch: RemoteDeltaBatch) async throws
}

/// Network transport boundary for pushing outbox items to ACID RPCs and pulling deltas.
public protocol RemoteSyncTransport: Sendable {
    func pushOutboxItem(_ item: SyncOutboxItemDTO, accessToken: String) async throws -> OutboxPushOutcome
    func pullDelta(since: SyncCursor?, accessToken: String) async throws -> RemoteDeltaBatch
}

/// Boundary for refreshing short-lived Supabase session credentials from a refresh token.
public protocol AuthTokenRefresher: Sendable {
    func refreshSession(using refreshToken: String) async throws -> AuthTokenBundle
}

// MARK: - Security & Biometric Contracts

/// Authenticated session credentials persisted strictly inside Keychain (`SecretStore`).
public struct AuthTokenBundle: Sendable, Equatable, Codable {
    public let accessToken: String
    public let refreshToken: String
    public let expiresAt: Date
    public let userID: UUID

    public init(
        accessToken: String,
        refreshToken: String,
        expiresAt: Date,
        userID: UUID
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.userID = userID
    }
}

/// Typed errors emitted by Keychain/secret storage and biometric authentication gates.
public enum SecurityError: Error, Sendable, Equatable {
    case itemNotFound
    case storageFailure(String)
    case biometricsUnavailable(String)
    case authenticationFailed(String)
    case authenticationCancelled
}

/// Secure credential persistence boundary (backed by iOS Keychain on Apple platforms).
public protocol SecretStore: Sendable {
    func save(_ data: Data, forKey key: String) async throws
    func read(forKey key: String) async throws -> Data?
    func delete(forKey key: String) async throws
    func clearAll() async throws
}

public extension SecretStore {
    /// Encodes a `Sendable` value as ISO-8601 JSON and stores it inside the secret store.
    func saveCodable<T: Encodable & Sendable>(_ value: T, forKey key: String) async throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data: Data
        do {
            data = try encoder.encode(value)
        } catch {
            throw SecurityError.storageFailure("Failed to encode secret payload for key \(key).")
        }
        try await save(data, forKey: key)
    }

    /// Reads and decodes a `Sendable` value from ISO-8601 JSON stored in the secret store.
    func readCodable<T: Decodable & Sendable>(_ type: T.Type, forKey key: String) async throws -> T? {
        guard let data = try await read(forKey: key) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw SecurityError.storageFailure("Failed to decode secret payload for key \(key).")
        }
    }
}

/// Grace interval (in seconds) before requiring biometric re-authentication after leaving active state.
public enum BiometricLockGracePeriod: Int, Sendable, Equatable, Codable, CaseIterable {
    case immediate = 0
    case oneMinute = 60
    case fiveMinutes = 300
}

/// Pure-`Foundation` mirror of app lifecycle phases used by lock-gate and privacy-blur policies.
public enum AppLifecyclePhase: String, Sendable, Equatable {
    case active
    case inactive
    case background
}

/// Outcome of a biometric (or device passcode fallback) authentication challenge.
public enum BiometricAuthResult: Sendable, Equatable {
    case authenticated
    case cancelled
    case failed(String)
    case unavailable(String)
}

/// Platform abstraction over FaceID/TouchID (`LocalAuthentication` on Apple platforms).
public protocol BiometricAuthProvider: Sendable {
    func canEvaluateBiometrics() async -> Bool
    func authenticate(reason: String, allowPasscodeFallback: Bool) async -> BiometricAuthResult
}
