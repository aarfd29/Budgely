import Foundation
import CoreContracts
import BudgelySecurity

/// Actor orchestrating sequential FIFO outbox draining, crash recovery for stale `.inFlight` items,
/// HTTP `401` token refresh, bounded exponential backoff, dead-letter isolation, and independent
/// per-entity incremental remote delta pulls.
public actor SyncCoordinator {
    private let localStore: any LocalSyncStore
    private let transport: any RemoteSyncTransport
    private let secretStore: any SecretStore
    private let tokenRefresher: (any AuthTokenRefresher)?
    private let tokenStorageKey: String
    private let backoffPolicy: OutboxBackoffPolicy
    private let logger = PrivacySafeLogger(category: "sync")

    private var state: SyncState = .idle

    public init(
        localStore: any LocalSyncStore,
        transport: any RemoteSyncTransport,
        secretStore: any SecretStore,
        tokenRefresher: (any AuthTokenRefresher)? = nil,
        tokenStorageKey: String = "budgely.auth.tokens",
        backoffPolicy: OutboxBackoffPolicy = OutboxBackoffPolicy()
    ) {
        self.localStore = localStore
        self.transport = transport
        self.secretStore = secretStore
        self.tokenRefresher = tokenRefresher
        self.tokenStorageKey = tokenStorageKey
        self.backoffPolicy = backoffPolicy
    }

    public func currentState() async -> SyncState {
        state
    }

    /// Recovers stale `.inFlight` items, drains ready outbox items in strict FIFO order,
    /// refreshes expired credentials once on `401`, pulls remote deltas when online, and returns `SyncState`.
    @discardableResult
    public func syncNow(at now: Date = Date()) async -> SyncState {
        let loadedTokens: AuthTokenBundle?
        do {
            loadedTokens = try await secretStore.readCodable(AuthTokenBundle.self, forKey: tokenStorageKey)
        } catch {
            logger.error(event: "token_read_failed", detail: String(describing: error))
            state = .error(message: "Authentication required", retryable: false)
            return state
        }

        guard var tokens = loadedTokens else {
            state = .error(message: "Authentication required", retryable: false)
            return state
        }

        // Recover any items left in-flight by a prior crash or terminated sync task
        await localStore.resetStaleInFlightOutboxItems(at: now)

        state = .syncing
        var hasAttemptedRefresh = false
        var hitOfflineOrTransient = false
        var lastErrorMessage: String?
        var lastErrorRetryable = false

        let orderedPending = await localStore.allOutboxItems()
            .filter { $0.status == .pending }
            .sorted { lhs, rhs in
                if lhs.createdAt != rhs.createdAt {
                    return lhs.createdAt < rhs.createdAt
                }
                return lhs.id.uuidString < rhs.id.uuidString
            }

        let headIsBackingOff = orderedPending.first.flatMap { head -> Bool? in
            guard let nextRetryAt = head.nextRetryAt else { return false }
            return nextRetryAt > now
        } ?? false

        if headIsBackingOff {
            let remaining = orderedPending.count
            state = .queued(remaining)
            return state
        }

        let pendingItems = await localStore.pendingOutboxItems(asOf: now)

        for item in pendingItems {
            try? await localStore.markOutboxInFlight(id: item.id, at: now)

            do {
                let outcome = try await pushWithRefresh(
                    item: item,
                    tokens: &tokens,
                    hasAttemptedRefresh: &hasAttemptedRefresh
                )
                switch outcome {
                case .accepted, .idempotentReplay:
                    try? await localStore.markOutboxSynced(id: item.id, at: now)
                }
            } catch SyncError.unauthorized {
                // Return item to pending without incrementing attemptCount
                try? await localStore.resetOutboxToPending(id: item.id, at: now)
                state = .error(message: "Authentication required", retryable: false)
                return state
            } catch let SyncError.invalidConfiguration(detail) {
                // Do not dead-letter user data for client misconfiguration; halt cleanly
                let message = "Invalid sync configuration: \(detail)"
                try? await localStore.resetOutboxToPending(id: item.id, at: now)
                logger.error(event: "sync_invalid_configuration", detail: message)
                state = .error(message: message, retryable: false)
                return state
            } catch SyncError.networkUnavailable {
                let message = "Network unavailable"
                await handleTransientFailure(item: item, message: message, at: now)
                hitOfflineOrTransient = true
                lastErrorMessage = message
                lastErrorRetryable = true
                break
            } catch let SyncError.transientServerError(statusCode, detail) {
                let message = "Transient server error (\(statusCode)): \(detail)"
                await handleTransientFailure(item: item, message: message, at: now)
                hitOfflineOrTransient = true
                lastErrorMessage = message
                lastErrorRetryable = true
                break
            } catch let SyncError.nonRetryableRejection(statusCode, detail) {
                let message = "Rejected (\(statusCode)): \(detail)"
                try? await localStore.markOutboxDeadLetter(id: item.id, error: message, at: now)
                logger.error(event: "outbox_dead_letter", detail: message)
                lastErrorMessage = message
                lastErrorRetryable = false
            } catch let SyncError.invalidPayload(detail) {
                let message = "Invalid payload: \(detail)"
                try? await localStore.markOutboxDeadLetter(id: item.id, error: message, at: now)
                logger.error(event: "outbox_invalid_payload", detail: message)
                lastErrorMessage = message
                lastErrorRetryable = false
            } catch {
                let message = "Unexpected sync failure"
                logger.error(event: "outbox_unexpected_error", detail: String(describing: error))
                await handleTransientFailure(item: item, message: message, at: now)
                hitOfflineOrTransient = true
                lastErrorMessage = message
                lastErrorRetryable = true
                break
            }
        }

        if !hitOfflineOrTransient {
            do {
                let previousCursor = await localStore.syncCursor()
                let batch = try await pullWithRefresh(
                    since: previousCursor,
                    tokens: &tokens,
                    hasAttemptedRefresh: &hasAttemptedRefresh
                )
                try await localStore.applyRemoteDelta(batch)

                let maxAccountUpdatedAt = batch.accounts.map(\.updatedAt).max()
                let maxEntryPostedAt = batch.entries.map(\.postedAt).max()

                let nextAccountsLastSyncedAt = maxAccountUpdatedAt
                    ?? previousCursor?.accountsLastSyncedAt
                let nextEntriesLastSyncedAt = maxEntryPostedAt
                    ?? previousCursor?.entriesLastSyncedAt

                let nextAccountsRaw = maxAccountUpdatedAt == nil
                    ? previousCursor?.accountsCursorRaw
                    : nil
                let nextEntriesRaw = maxEntryPostedAt == nil
                    ? previousCursor?.entriesCursorRaw
                    : nil

                let newCursor = SyncCursor(
                    lastSyncedAt: batch.serverTimestamp,
                    lastEntryID: batch.entries.last?.id ?? previousCursor?.lastEntryID,
                    accountsLastSyncedAt: nextAccountsLastSyncedAt,
                    entriesLastSyncedAt: nextEntriesLastSyncedAt,
                    accountsCursorRaw: nextAccountsRaw,
                    entriesCursorRaw: nextEntriesRaw
                )
                await localStore.updateSyncCursor(newCursor)
            } catch SyncError.unauthorized {
                state = .error(message: "Authentication required", retryable: false)
                return state
            } catch let SyncError.invalidConfiguration(detail) {
                state = .error(message: "Invalid sync configuration: \(detail)", retryable: false)
                return state
            } catch SyncError.networkUnavailable {
                lastErrorMessage = "Network unavailable"
                lastErrorRetryable = true
            } catch let SyncError.transientServerError(statusCode, detail) {
                lastErrorMessage = "Transient server error (\(statusCode)): \(detail)"
                lastErrorRetryable = true
            } catch {
                logger.error(event: "delta_pull_failed", detail: String(describing: error))
                lastErrorMessage = "Failed to apply remote delta"
                lastErrorRetryable = false
            }
        }

        let allItems = await localStore.allOutboxItems()
        let remaining = allItems.filter { $0.status == .pending || $0.status == .inFlight }.count

        if remaining > 0 {
            state = .queued(remaining)
        } else if let lastErrorMessage {
            state = .error(message: lastErrorMessage, retryable: lastErrorRetryable)
        } else {
            state = .idle
        }
        return state
    }

    // MARK: - Private Helpers

    private func handleTransientFailure(item: SyncOutboxItemDTO, message: String, at now: Date) async {
        let nextAttempt = item.attemptCount + 1
        if backoffPolicy.shouldDeadLetter(attempt: nextAttempt) {
            try? await localStore.markOutboxDeadLetter(id: item.id, error: message, at: now)
        } else {
            let nextRetryAt = backoffPolicy.nextRetryDate(attempt: nextAttempt, from: now)
            try? await localStore.markOutboxRetry(
                id: item.id,
                error: message,
                nextRetryAt: nextRetryAt,
                at: now
            )
        }
    }

    private func pushWithRefresh(
        item: SyncOutboxItemDTO,
        tokens: inout AuthTokenBundle,
        hasAttemptedRefresh: inout Bool
    ) async throws -> OutboxPushOutcome {
        do {
            return try await transport.pushOutboxItem(item, accessToken: tokens.accessToken)
        } catch SyncError.unauthorized {
            guard !hasAttemptedRefresh, let refresher = tokenRefresher else {
                throw SyncError.unauthorized
            }
            hasAttemptedRefresh = true
            tokens = try await refreshAndPersist(refresher: refresher, current: tokens)
            return try await transport.pushOutboxItem(item, accessToken: tokens.accessToken)
        }
    }

    private func pullWithRefresh(
        since cursor: SyncCursor?,
        tokens: inout AuthTokenBundle,
        hasAttemptedRefresh: inout Bool
    ) async throws -> RemoteDeltaBatch {
        do {
            return try await transport.pullDelta(since: cursor, accessToken: tokens.accessToken)
        } catch SyncError.unauthorized {
            guard !hasAttemptedRefresh, let refresher = tokenRefresher else {
                throw SyncError.unauthorized
            }
            hasAttemptedRefresh = true
            tokens = try await refreshAndPersist(refresher: refresher, current: tokens)
            return try await transport.pullDelta(since: cursor, accessToken: tokens.accessToken)
        }
    }

    private func refreshAndPersist(
        refresher: any AuthTokenRefresher,
        current: AuthTokenBundle
    ) async throws -> AuthTokenBundle {
        let refreshed: AuthTokenBundle
        do {
            refreshed = try await refresher.refreshSession(using: current.refreshToken)
        } catch {
            throw SyncError.unauthorized
        }
        try await secretStore.saveCodable(refreshed, forKey: tokenStorageKey)
        return refreshed
    }
}
