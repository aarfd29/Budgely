import XCTest
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import CoreContracts
import BudgelyPersistence
import BudgelySecurity
import BudgelySync

private actor MockRemoteSyncTransport: RemoteSyncTransport {
    private(set) var pushedItemIDs: [UUID] = []
    private(set) var pushedAccessTokens: [String] = []
    private var pushHandlers: [UUID: [Result<OutboxPushOutcome, Error>]] = [:]
    private var defaultPushResult: Result<OutboxPushOutcome, Error> = .success(.accepted(serverUpdatedAt: Date()))
    private var deltaResult: Result<RemoteDeltaBatch, Error> = .success(
        RemoteDeltaBatch(accounts: [], entries: [], serverTimestamp: Date(timeIntervalSince1970: 1_700_000_500))
    )

    func setPushResults(_ results: [Result<OutboxPushOutcome, Error>], for itemID: UUID) {
        pushHandlers[itemID] = results
    }

    func setDefaultPushResult(_ result: Result<OutboxPushOutcome, Error>) {
        defaultPushResult = result
    }

    func setDeltaResult(_ result: Result<RemoteDeltaBatch, Error>) {
        deltaResult = result
    }

    func pushOutboxItem(_ item: SyncOutboxItemDTO, accessToken: String) async throws -> OutboxPushOutcome {
        pushedItemIDs.append(item.id)
        pushedAccessTokens.append(accessToken)
        if var queue = pushHandlers[item.id], !queue.isEmpty {
            let next = queue.removeFirst()
            pushHandlers[item.id] = queue
            return try next.get()
        }
        return try defaultPushResult.get()
    }

    func pullDelta(since: SyncCursor?, accessToken: String) async throws -> RemoteDeltaBatch {
        try deltaResult.get()
    }
}

private actor MockTokenRefresher: AuthTokenRefresher {
    private(set) var refreshCalls: [String] = []
    private let refreshedBundle: AuthTokenBundle

    init(refreshedBundle: AuthTokenBundle) {
        self.refreshedBundle = refreshedBundle
    }

    func refreshSession(using refreshToken: String) async throws -> AuthTokenBundle {
        refreshCalls.append(refreshToken)
        return refreshedBundle
    }
}

private actor MockHTTPTransport: HTTPTransport {
    private(set) var recordedRequests: [URLRequest] = []
    private var responses: [(Data, Int)]

    init(responses: [(Data, Int)]) {
        self.responses = responses
    }

    func send(_ request: URLRequest) async throws -> (Data, Int) {
        recordedRequests.append(request)
        guard !responses.isEmpty else {
            return (Data("[]".utf8), 200)
        }
        return responses.removeFirst()
    }
}

final class SyncCoordinatorTests: XCTestCase {
    private let userID = UUID(uuidString: "11111111-1111-7111-8111-111111111111")!
    private let foodID = UUID(uuidString: "a0000000-0000-7000-8000-000000000001")!
    private let gopayID = UUID(uuidString: "a0000000-0000-7000-8000-000000000002")!
    private let tokenKey = "budgely.auth.tokens"

    private func makeTokens(access: String = "access-1", refresh: String = "refresh-1") -> AuthTokenBundle {
        AuthTokenBundle(
            accessToken: access,
            refreshToken: refresh,
            expiresAt: Date(timeIntervalSince1970: 1_800_000_000),
            userID: userID
        )
    }

    private func seedAccounts(in store: LocalFirstLedgerStore, baseTime: Date) async throws {
        try await store.registerAccount(AccountDTO(
            id: foodID, userID: userID, name: "Food", type: .expense, subtype: .food,
            currency: .idr, createdAt: baseTime, updatedAt: baseTime
        ))
        try await store.registerAccount(AccountDTO(
            id: gopayID, userID: userID, name: "GoPay", type: .asset, subtype: .ewallet,
            currency: .idr, createdAt: baseTime.addingTimeInterval(1), updatedAt: baseTime.addingTimeInterval(1)
        ))
    }

    func testExponentialBackoffSequenceAndOverflowSafety() {
        let policy = OutboxBackoffPolicy()
        XCTAssertEqual(policy.delaySeconds(forAttempt: 1), 2)
        XCTAssertEqual(policy.delaySeconds(forAttempt: 2), 4)
        XCTAssertEqual(policy.delaySeconds(forAttempt: 3), 8)
        XCTAssertEqual(policy.delaySeconds(forAttempt: 4), 16)
        XCTAssertEqual(policy.delaySeconds(forAttempt: 5), 32)
        XCTAssertEqual(policy.delaySeconds(forAttempt: 6), 64)
        XCTAssertEqual(policy.delaySeconds(forAttempt: 7), 128)
        XCTAssertEqual(policy.delaySeconds(forAttempt: 8), 256)
        XCTAssertEqual(policy.delaySeconds(forAttempt: 9), 300)
        XCTAssertEqual(policy.delaySeconds(forAttempt: 100), 300)
        XCTAssertFalse(policy.shouldDeadLetter(attempt: 7))
        XCTAssertTrue(policy.shouldDeadLetter(attempt: 8))
    }

    func testFIFODrainAndIndependentPerEntityCursors() async throws {
        let baseTime = Date(timeIntervalSince1970: 1_700_000_000)
        let store = LocalFirstLedgerStore()
        try await seedAccounts(in: store, baseTime: baseTime)

        let secretStore = InMemorySecretStore()
        try await secretStore.saveCodable(makeTokens(), forKey: tokenKey)

        let transport = MockRemoteSyncTransport()
        let accountTime = baseTime.addingTimeInterval(900)
        let entryTime = baseTime.addingTimeInterval(400)
        let entryID = UUIDv7.generate(at: entryTime)
        let updatedFood = AccountDTO(
            id: foodID, userID: userID, name: "Dining", type: .expense, subtype: .food,
            currency: .idr, createdAt: baseTime, updatedAt: accountTime
        )
        let remoteEntry = PostedJournalEntry(
            id: entryID,
            userID: userID,
            idempotencyKey: UUIDv7.generate(at: entryTime),
            occurredAt: entryTime,
            postedAt: entryTime,
            memo: "Snack",
            source: .manual,
            status: .posted,
            lines: [
                PostedJournalLine(
                    id: UUIDv7.generate(at: entryTime), entryID: entryID, accountID: foodID, side: .debit,
                    amount: Money(amountMinor: 15_000, currency: .idr),
                    fxSnapshot: .identity(amount: Money(amountMinor: 15_000, currency: .idr))
                ),
                PostedJournalLine(
                    id: UUIDv7.generate(at: entryTime), entryID: entryID, accountID: gopayID, side: .credit,
                    amount: Money(amountMinor: 15_000, currency: .idr),
                    fxSnapshot: .identity(amount: Money(amountMinor: 15_000, currency: .idr))
                ),
            ]
        )
        await transport.setDeltaResult(.success(RemoteDeltaBatch(
            accounts: [updatedFood],
            entries: [remoteEntry],
            serverTimestamp: accountTime
        )))

        let coordinator = SyncCoordinator(
            localStore: store,
            transport: transport,
            secretStore: secretStore,
            tokenStorageKey: tokenKey
        )

        let state = await coordinator.syncNow(at: baseTime.addingTimeInterval(10))
        XCTAssertEqual(state, .idle)

        let cursor = await store.syncCursor()
        XCTAssertEqual(cursor?.accountsLastSyncedAt, accountTime)
        XCTAssertEqual(cursor?.entriesLastSyncedAt, entryTime)
        XCTAssertEqual(cursor?.lastSyncedAt, accountTime)

        // Next pull returns only an account update at +1200: entriesLastSyncedAt MUST remain at +400
        let newerAccountTime = baseTime.addingTimeInterval(1200)
        let newerFood = AccountDTO(
            id: foodID, userID: userID, name: "Dining & Cafe", type: .expense, subtype: .food,
            currency: .idr, createdAt: baseTime, updatedAt: newerAccountTime
        )
        await transport.setDeltaResult(.success(RemoteDeltaBatch(
            accounts: [newerFood],
            entries: [],
            serverTimestamp: newerAccountTime
        )))
        _ = await coordinator.syncNow(at: baseTime.addingTimeInterval(20))

        let cursor2 = await store.syncCursor()
        XCTAssertEqual(cursor2?.accountsLastSyncedAt, newerAccountTime)
        XCTAssertEqual(cursor2?.entriesLastSyncedAt, entryTime)
    }

    func testStaleInFlightRecoveryOnSyncNow() async throws {
        let baseTime = Date(timeIntervalSince1970: 1_700_000_000)
        let store = LocalFirstLedgerStore()
        try await seedAccounts(in: store, baseTime: baseTime)

        let first = (await store.pendingOutboxItems(asOf: baseTime.addingTimeInterval(10))).first!
        try await store.markOutboxInFlight(id: first.id, at: baseTime.addingTimeInterval(5))

        let secretStore = InMemorySecretStore()
        try await secretStore.saveCodable(makeTokens(), forKey: tokenKey)

        let transport = MockRemoteSyncTransport()
        let coordinator = SyncCoordinator(
            localStore: store,
            transport: transport,
            secretStore: secretStore,
            tokenStorageKey: tokenKey
        )

        let state = await coordinator.syncNow(at: baseTime.addingTimeInterval(10))
        XCTAssertEqual(state, .idle)

        let allItems = await store.allOutboxItems()
        XCTAssertTrue(allItems.allSatisfy { $0.status == .synced && $0.attemptCount == 0 })
    }

    func testUnauthorizedWithoutRefresherPreservesAttemptCount() async throws {
        let baseTime = Date(timeIntervalSince1970: 1_700_000_000)
        let store = LocalFirstLedgerStore()
        try await seedAccounts(in: store, baseTime: baseTime)

        let secretStore = InMemorySecretStore()
        try await secretStore.saveCodable(makeTokens(), forKey: tokenKey)

        let transport = MockRemoteSyncTransport()
        await transport.setDefaultPushResult(.failure(SyncError.unauthorized))

        let coordinator = SyncCoordinator(
            localStore: store,
            transport: transport,
            secretStore: secretStore,
            tokenRefresher: nil,
            tokenStorageKey: tokenKey
        )

        let state = await coordinator.syncNow(at: baseTime.addingTimeInterval(10))
        XCTAssertEqual(state, .error(message: "Authentication required", retryable: false))

        let items = await store.allOutboxItems()
        XCTAssertTrue(items.allSatisfy { $0.status == .pending && $0.attemptCount == 0 })
    }

    func testInvalidConfigurationHaltsWithoutDeadLettering() async throws {
        let baseTime = Date(timeIntervalSince1970: 1_700_000_000)
        let store = LocalFirstLedgerStore()
        try await seedAccounts(in: store, baseTime: baseTime)

        let secretStore = InMemorySecretStore()
        try await secretStore.saveCodable(makeTokens(), forKey: tokenKey)

        let transport = MockRemoteSyncTransport()
        await transport.setDefaultPushResult(.failure(SyncError.invalidConfiguration("Bad URL")))

        let coordinator = SyncCoordinator(
            localStore: store,
            transport: transport,
            secretStore: secretStore,
            tokenStorageKey: tokenKey
        )

        let state = await coordinator.syncNow(at: baseTime.addingTimeInterval(10))
        if case .error(_, let retryable) = state {
            XCTAssertFalse(retryable)
        } else {
            XCTFail("Expected non-retryable error, got \(state)")
        }

        let items = await store.allOutboxItems()
        XCTAssertTrue(items.allSatisfy { $0.status == .pending && $0.attemptCount == 0 })
        let pushed = await transport.pushedItemIDs
        XCTAssertEqual(pushed.count, 1)
    }

    func testOfflineStopsDrainAndRecoversLater() async throws {
        let baseTime = Date(timeIntervalSince1970: 1_700_000_000)
        let store = LocalFirstLedgerStore()
        try await seedAccounts(in: store, baseTime: baseTime)

        let secretStore = InMemorySecretStore()
        try await secretStore.saveCodable(makeTokens(), forKey: tokenKey)

        let transport = MockRemoteSyncTransport()
        await transport.setDefaultPushResult(.failure(SyncError.networkUnavailable))

        let coordinator = SyncCoordinator(
            localStore: store,
            transport: transport,
            secretStore: secretStore,
            tokenStorageKey: tokenKey
        )

        let offlineState = await coordinator.syncNow(at: baseTime.addingTimeInterval(10))
        XCTAssertEqual(offlineState, .queued(2))

        let attemptedAfterOffline = await transport.pushedItemIDs
        XCTAssertEqual(attemptedAfterOffline.count, 1)

        await transport.setDefaultPushResult(.success(.accepted(serverUpdatedAt: baseTime.addingTimeInterval(12))))
        let tooEarlyState = await coordinator.syncNow(at: baseTime.addingTimeInterval(11))
        XCTAssertEqual(tooEarlyState, .queued(2))

        let recoveredState = await coordinator.syncNow(at: baseTime.addingTimeInterval(12))
        XCTAssertEqual(recoveredState, .idle)

        let allItems = await store.allOutboxItems()
        XCTAssertTrue(allItems.allSatisfy { $0.status == .synced })
    }

    func testUnauthorizedTriggersTokenRefreshPersistenceAndRetry() async throws {
        let baseTime = Date(timeIntervalSince1970: 1_700_000_000)
        let store = LocalFirstLedgerStore()
        try await seedAccounts(in: store, baseTime: baseTime)

        let firstItem = (await store.pendingOutboxItems(asOf: baseTime.addingTimeInterval(10))).first!

        let secretStore = InMemorySecretStore()
        try await secretStore.saveCodable(makeTokens(access: "expired", refresh: "r-old"), forKey: tokenKey)

        let refreshed = makeTokens(access: "fresh-token", refresh: "r-new")
        let refresher = MockTokenRefresher(refreshedBundle: refreshed)

        let transport = MockRemoteSyncTransport()
        await transport.setPushResults([
            .failure(SyncError.unauthorized),
            .success(.accepted(serverUpdatedAt: baseTime.addingTimeInterval(10))),
        ], for: firstItem.id)

        let coordinator = SyncCoordinator(
            localStore: store,
            transport: transport,
            secretStore: secretStore,
            tokenRefresher: refresher,
            tokenStorageKey: tokenKey
        )

        let state = await coordinator.syncNow(at: baseTime.addingTimeInterval(10))
        XCTAssertEqual(state, .idle)

        let refreshCalls = await refresher.refreshCalls
        XCTAssertEqual(refreshCalls, ["r-old"])

        let storedAfter = try await secretStore.readCodable(AuthTokenBundle.self, forKey: tokenKey)
        XCTAssertEqual(storedAfter?.accessToken, "fresh-token")
    }

    func testNonRetryable4xxDeadLettersWithoutBlockingNextValidItem() async throws {
        let baseTime = Date(timeIntervalSince1970: 1_700_000_000)
        let store = LocalFirstLedgerStore()
        try await seedAccounts(in: store, baseTime: baseTime)

        let pending = await store.pendingOutboxItems(asOf: baseTime.addingTimeInterval(10))
        let first = pending[0]
        let second = pending[1]

        let secretStore = InMemorySecretStore()
        try await secretStore.saveCodable(makeTokens(), forKey: tokenKey)

        let transport = MockRemoteSyncTransport()
        await transport.setPushResults([
            .failure(SyncError.nonRetryableRejection(statusCode: 400, message: "Bad payload")),
        ], for: first.id)
        await transport.setPushResults([
            .success(.accepted(serverUpdatedAt: baseTime.addingTimeInterval(10))),
        ], for: second.id)

        let coordinator = SyncCoordinator(
            localStore: store,
            transport: transport,
            secretStore: secretStore,
            tokenStorageKey: tokenKey
        )

        let state = await coordinator.syncNow(at: baseTime.addingTimeInterval(10))
        if case .error(_, let retryable) = state {
            XCTAssertFalse(retryable)
        } else {
            XCTFail("Expected non-retryable .error state after dead-letter, got \(state)")
        }

        let items = await store.allOutboxItems()
        XCTAssertEqual(items.first { $0.id == first.id }?.status, .deadLetter)
        XCTAssertEqual(items.first { $0.id == second.id }?.status, .synced)
    }

    func testSupabaseConfigurationRejectsHTTPAndServiceRole() throws {
        let remoteHTTP = URL(string: "http://example.supabase.co")!
        XCTAssertThrowsError(try SupabaseConfiguration(projectURL: remoteHTTP, publishableKey: "anon-key"))

        let localhostHTTP = URL(string: "http://127.0.0.1:54321")!
        XCTAssertNoThrow(try SupabaseConfiguration(projectURL: localhostHTTP, publishableKey: "anon-key"))

        let httpsURL = URL(string: "https://example.supabase.co")!
        let header = Data("{\"alg\":\"HS256\",\"typ\":\"JWT\"}".utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let body = Data("{\"role\":\"service_role\"}".utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let forgedServiceRoleJWT = "\(header).\(body).sig"

        XCTAssertThrowsError(try SupabaseConfiguration(projectURL: httpsURL, publishableKey: forgedServiceRoleJWT))
    }

    func testSupabaseRPCClientSerializesPostReverseUpsertAndPullDelta() async throws {
        let config = try SupabaseConfiguration(
            projectURL: URL(string: "https://budgely.supabase.co")!,
            publishableKey: "pub_test_key"
        )

        let entryID = UUIDv7.generate()
        let revID = UUIDv7.generate()
        let key = UUIDv7.generate()
        let revKey = UUIDv7.generate()
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        let entry = PostedJournalEntry(
            id: entryID,
            userID: userID,
            idempotencyKey: key,
            occurredAt: now,
            postedAt: now,
            memo: "Kopi",
            source: .manual,
            status: .posted,
            lines: [
                PostedJournalLine(
                    id: UUIDv7.generate(), entryID: entryID, accountID: foodID, side: .debit,
                    amount: Money(amountMinor: 35_000, currency: .idr),
                    fxSnapshot: .identity(amount: Money(amountMinor: 35_000, currency: .idr))
                ),
                PostedJournalLine(
                    id: UUIDv7.generate(), entryID: entryID, accountID: gopayID, side: .credit,
                    amount: Money(amountMinor: 35_000, currency: .idr),
                    fxSnapshot: .identity(amount: Money(amountMinor: 35_000, currency: .idr))
                ),
            ]
        )
        let reversal = PostedJournalEntry(
            id: revID,
            userID: userID,
            idempotencyKey: revKey,
            occurredAt: now,
            postedAt: now,
            memo: "Cancel kopi",
            source: .reversal,
            status: .posted,
            reversalOfID: entryID,
            lines: entry.lines
        )
        let account = AccountDTO(
            id: foodID, userID: userID, name: "Food", type: .expense, subtype: .food,
            currency: .idr, createdAt: now, updatedAt: now
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601

        let postItem = SyncOutboxItemDTO(
            userID: userID, entityType: .journalEntry, entityID: entryID,
            operation: .postJournalEntry, payloadJSON: try encoder.encode(entry), idempotencyKey: key
        )
        let reverseItem = SyncOutboxItemDTO(
            userID: userID, entityType: .journalEntry, entityID: revID,
            operation: .reverseJournalEntry, payloadJSON: try encoder.encode(reversal), idempotencyKey: revKey
        )
        let upsertItem = SyncOutboxItemDTO(
            userID: userID, entityType: .account, entityID: foodID,
            operation: .upsertAccount, payloadJSON: try encoder.encode(account)
        )

        let accountsDeltaJSON = """
        [{"id":"\(foodID.uuidString)","user_id":"\(userID.uuidString)","name":"Food","type":"EXPENSE","subtype":"food","currency_code":"IDR","currency_exponent":0,"is_archived":false,"created_at":"2023-11-14T22:13:20.000Z","updated_at":"2023-11-14T22:13:20.123456Z"}]
        """
        let entriesDeltaGBPJSON = """
        [{"id":"\(entryID.uuidString)","user_id":"\(userID.uuidString)","idempotency_key":"\(key.uuidString)","occurred_at":"2023-11-14T22:13:20Z","posted_at":"2023-11-14T22:13:20Z","memo":"GBP base","source":"manual","status":"posted","updated_at":"2023-11-14T22:13:21.654321Z","journal_lines":[{"id":"\(UUIDv7.generate().uuidString)","entry_id":"\(entryID.uuidString)","account_id":"\(foodID.uuidString)","side":"DEBIT","amount_minor":35000,"currency_code":"IDR","currency_exponent":0,"base_currency_code":"GBP","base_amount_minor":175,"fx_rate":"0.005"}]}]
        """
        let entriesDeltaUnknownBaseJSON = """
        [{"id":"\(entryID.uuidString)","user_id":"\(userID.uuidString)","idempotency_key":"\(key.uuidString)","occurred_at":"2023-11-14T22:13:20Z","posted_at":"2023-11-14T22:13:20Z","memo":"Unknown base","source":"manual","status":"posted","updated_at":"2023-11-14T22:13:21Z","journal_lines":[{"id":"\(UUIDv7.generate().uuidString)","entry_id":"\(entryID.uuidString)","account_id":"\(foodID.uuidString)","side":"DEBIT","amount_minor":35000,"currency_code":"IDR","currency_exponent":0,"base_currency_code":"ZZZ","base_amount_minor":100,"fx_rate":"1"}]}]
        """

        let mockHTTP = MockHTTPTransport(responses: [
            (Data("\"\(entryID.uuidString)\"".utf8), 200),
            (Data("\"\(revID.uuidString)\"".utf8), 200),
            (Data("".utf8), 201),
            (Data(accountsDeltaJSON.utf8), 200),
            (Data(entriesDeltaGBPJSON.utf8), 200),
            (Data(accountsDeltaJSON.utf8), 200),
            (Data(entriesDeltaUnknownBaseJSON.utf8), 200),
            (Data("{\"message\":\"unauthorized\"}".utf8), 401),
            (Data("{\"message\":\"rate limited\"}".utf8), 429),
            (Data("{\"message\":\"bad request\"}".utf8), 400),
        ])
        let client = SupabaseRPCClient(configuration: config, httpTransport: mockHTTP)

        // post_journal_entry
        _ = try await client.pushOutboxItem(postItem, accessToken: "tok-123")
        // reverse_journal_entry
        _ = try await client.pushOutboxItem(reverseItem, accessToken: "tok-123")
        // upsertAccount
        _ = try await client.pushOutboxItem(upsertItem, accessToken: "tok-123")

        // pullDelta with raw microsecond watermarks & GBP base currency exponent == 2
        let cursor = SyncCursor(
            lastSyncedAt: now,
            accountsLastSyncedAt: now,
            entriesLastSyncedAt: now,
            accountsCursorRaw: "2023-11-14T22:13:20.123456Z",
            entriesCursorRaw: "2023-11-14T22:13:21.654321Z"
        )
        let batch = try await client.pullDelta(since: cursor, accessToken: "tok-123")
        XCTAssertEqual(batch.accounts.count, 1)
        XCTAssertEqual(batch.entries.count, 1)
        XCTAssertEqual(batch.entries[0].lines[0].fxSnapshot.baseCurrency.code, "GBP")
        XCTAssertEqual(batch.entries[0].lines[0].fxSnapshot.baseCurrency.exponent, 2)
        XCTAssertEqual(batch.entries[0].lines[0].fxSnapshot.baseCurrency.symbol, "£")

        // Verify gte. microsecond watermarks used on pullDelta requests
        let recorded = await mockHTTP.recordedRequests
        XCTAssertEqual(recorded[0].url?.path, "/rest/v1/rpc/post_journal_entry")
        XCTAssertEqual(recorded[1].url?.path, "/rest/v1/rpc/reverse_journal_entry")
        XCTAssertEqual(recorded[2].url?.path, "/rest/v1/accounts")
        XCTAssertEqual(recorded[2].value(forHTTPHeaderField: "Prefer"), "resolution=merge-duplicates")
        XCTAssertTrue(recorded[3].url?.query?.contains("gte.2023-11-14T22:13:20.123456Z") == true)
        XCTAssertTrue(recorded[4].url?.query?.contains("gte.2023-11-14T22:13:21.654321Z") == true)

        // Unknown base currency exponent must fail closed
        do {
            _ = try await client.pullDelta(since: cursor, accessToken: "tok-123")
            XCTFail("Expected invalidPayload for unknown base currency ZZZ")
        } catch SyncError.invalidPayload(let msg) {
            XCTAssertTrue(msg.contains("ZZZ"))
        }

        // HTTP status mappings
        do { _ = try await client.pushOutboxItem(postItem, accessToken: "tok-123"); XCTFail("Expected 401") }
        catch SyncError.unauthorized {}

        do { _ = try await client.pushOutboxItem(postItem, accessToken: "tok-123"); XCTFail("Expected 429") }
        catch SyncError.transientServerError(let code, _) { XCTAssertEqual(code, 429) }

        do { _ = try await client.pushOutboxItem(postItem, accessToken: "tok-123"); XCTFail("Expected 400") }
        catch SyncError.nonRetryableRejection(let code, _) { XCTAssertEqual(code, 400) }
    }
}
