import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import CoreContracts
import BudgelySecurity

/// Validated public Supabase connection settings.
/// Strictly forbids non-HTTPS endpoints (except localhost loopback) and rejects `service_role` keys.
public struct SupabaseConfiguration: Sendable, Equatable {
    public let projectURL: URL
    public let publishableKey: String

    public init(projectURL: URL, publishableKey: String) throws {
        guard let scheme = projectURL.scheme?.lowercased(),
              let host = projectURL.host?.lowercased(),
              !host.isEmpty else {
            throw SyncError.invalidConfiguration("Supabase projectURL must include a valid scheme and host.")
        }

        let isLocalhost = host == "localhost" || host == "127.0.0.1" || host == "::1"
        guard scheme == "https" || (scheme == "http" && isLocalhost) else {
            throw SyncError.invalidConfiguration("Supabase projectURL must use HTTPS (HTTP allowed only for localhost).")
        }

        let trimmedKey = publishableKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw SyncError.invalidConfiguration("Supabase publishableKey must not be empty.")
        }

        if Self.looksLikeServiceRoleKey(trimmedKey) {
            throw SyncError.invalidConfiguration("Refusing to initialize SupabaseConfiguration with a service_role key.")
        }

        self.projectURL = projectURL
        self.publishableKey = trimmedKey
    }

    private static func looksLikeServiceRoleKey(_ key: String) -> Bool {
        if key.lowercased().contains("service_role") {
            return true
        }

        let segments = key.split(separator: ".")
        guard segments.count == 3 else {
            return false
        }

        var payload = String(segments[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = payload.count % 4
        if remainder != 0 {
            payload.append(String(repeating: "=", count: 4 - remainder))
        }

        guard let payloadData = Data(base64Encoded: payload),
              let json = try? JSONSerialization.jsonObject(with: payloadData) as? [String: Any],
              let role = json["role"] as? String else {
            return false
        }

        return role.lowercased() == "service_role"
    }
}

/// Minimal async HTTP transport abstraction enabling mock injection in Linux CI tests.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, Int)
}

/// Cross-platform `URLSession`-backed `HTTPTransport` using `dataTask` + continuation
/// for clean parity on Linux (`FoundationNetworking`) and Apple platforms.
public struct URLSessionHTTPTransport: HTTPTransport, Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ request: URLRequest) async throws -> (Data, Int) {
        try await withCheckedThrowingContinuation { continuation in
            let task = session.dataTask(with: request) { data, response, error in
                if error != nil {
                    continuation.resume(throwing: SyncError.networkUnavailable)
                    return
                }
                guard let httpResponse = response as? HTTPURLResponse else {
                    continuation.resume(throwing: SyncError.networkUnavailable)
                    return
                }
                continuation.resume(returning: (data ?? Data(), httpResponse.statusCode))
            }
            task.resume()
        }
    }
}

/// Supabase PostgREST / ACID RPC client implementing `RemoteSyncTransport`.
public struct SupabaseRPCClient: RemoteSyncTransport, Sendable {
    public let configuration: SupabaseConfiguration
    private let httpTransport: any HTTPTransport

    private static let knownCurrencyExponents: [String: Int] = [
        "IDR": 0, "JPY": 0, "KRW": 0, "VND": 0,
        "USD": 2, "SGD": 2, "EUR": 2, "MYR": 2,
        "GBP": 2, "AUD": 2, "CAD": 2, "CHF": 2,
        "CNY": 2, "HKD": 2, "THB": 2, "PHP": 2,
        "NZD": 2, "INR": 2,
        "BHD": 3, "KWD": 3, "OMR": 3,
    ]

    private static let knownCurrencySymbols: [String: String] = [
        "IDR": "Rp", "USD": "$", "SGD": "S$", "JPY": "¥",
        "EUR": "€", "MYR": "RM", "GBP": "£", "AUD": "A$",
        "CAD": "C$", "CHF": "CHF", "CNY": "¥", "HKD": "HK$",
        "THB": "฿", "PHP": "₱", "NZD": "NZ$", "INR": "₹",
        "KRW": "₩", "VND": "₫",
    ]

    public init(
        configuration: SupabaseConfiguration,
        httpTransport: any HTTPTransport = URLSessionHTTPTransport()
    ) {
        self.configuration = configuration
        self.httpTransport = httpTransport
    }

    public func pushOutboxItem(_ item: SyncOutboxItemDTO, accessToken: String) async throws -> OutboxPushOutcome {
        let request: URLRequest
        switch item.operation {
        case .postJournalEntry:
            request = try buildPostJournalEntryRequest(item: item, accessToken: accessToken)
        case .reverseJournalEntry:
            request = try buildReverseJournalEntryRequest(item: item, accessToken: accessToken)
        case .upsertAccount:
            request = try buildUpsertAccountRequest(item: item, accessToken: accessToken)
        case .upsertMetadata, .deleteMetadata:
            throw SyncError.invalidPayload("Unsupported metadata operation: \(item.operation.rawValue)")
        }

        let (data, statusCode) = try await httpTransport.send(request)
        try validateHTTPStatus(statusCode, data: data)
        return .accepted(serverUpdatedAt: Date())
    }

    public func pullDelta(since: SyncCursor?, accessToken: String) async throws -> RemoteDeltaBatch {
        let hasPerEntityWatermarks = (since?.accountsLastSyncedAt != nil)
            || (since?.entriesLastSyncedAt != nil)
            || (since?.accountsCursorRaw != nil)
            || (since?.entriesCursorRaw != nil)

        let accountsWatermark = since?.accountsCursorRaw
            ?? (since?.accountsLastSyncedAt ?? (hasPerEntityWatermarks ? nil : since?.lastSyncedAt)).map(Self.formatISO8601)
        let entriesWatermark = since?.entriesCursorRaw
            ?? (since?.entriesLastSyncedAt ?? (hasPerEntityWatermarks ? nil : since?.lastSyncedAt)).map(Self.formatISO8601)

        let accountsRequest = try buildDeltaRequest(
            path: "/rest/v1/accounts",
            select: "*",
            watermark: accountsWatermark,
            accessToken: accessToken
        )
        let (accountsData, accountsStatus) = try await httpTransport.send(accountsRequest)
        try validateHTTPStatus(accountsStatus, data: accountsData)

        let entriesRequest = try buildDeltaRequest(
            path: "/rest/v1/journal_entries",
            select: "*,journal_lines(*)",
            watermark: entriesWatermark,
            accessToken: accessToken
        )
        let (entriesData, entriesStatus) = try await httpTransport.send(entriesRequest)
        try validateHTTPStatus(entriesStatus, data: entriesData)

        let accounts = try decodeAccounts(from: accountsData)
        let (entries, maxEntryUpdatedAt) = try decodeEntries(from: entriesData)

        var maxTimestamp = since?.lastSyncedAt ?? Date(timeIntervalSince1970: 0)
        for account in accounts where account.updatedAt > maxTimestamp {
            maxTimestamp = account.updatedAt
        }
        if let maxEntryUpdatedAt, maxEntryUpdatedAt > maxTimestamp {
            maxTimestamp = maxEntryUpdatedAt
        }
        if accounts.isEmpty && entries.isEmpty && since == nil {
            maxTimestamp = Date()
        }

        return RemoteDeltaBatch(
            accounts: accounts,
            entries: entries,
            serverTimestamp: maxTimestamp
        )
    }

    // MARK: - Request Builders

    private func buildPostJournalEntryRequest(
        item: SyncOutboxItemDTO,
        accessToken: String
    ) throws -> URLRequest {
        let entry: PostedJournalEntry
        do {
            entry = try Self.makeDecoder().decode(PostedJournalEntry.self, from: item.payloadJSON)
        } catch {
            throw SyncError.invalidPayload("Unable to decode PostedJournalEntry for postJournalEntry.")
        }

        let linesPayload: [[String: Any]] = entry.lines.map { line in
            var rate = line.fxSnapshot.fxRate
            let fxRateString = NSDecimalString(&rate, nil)
            return [
                "id": line.id.uuidString,
                "account_id": line.accountID.uuidString,
                "side": line.side == .debit ? "DEBIT" : "CREDIT",
                "amount_minor": line.amount.amountMinor,
                "currency_code": line.amount.currency.code,
                "currency_exponent": line.amount.currency.exponent,
                "base_currency_code": line.fxSnapshot.baseCurrency.code,
                "base_amount_minor": line.fxSnapshot.baseAmountMinor,
                "fx_rate": fxRateString,
            ]
        }

        var body: [String: Any] = [
            "p_entry_id": entry.id.uuidString,
            "p_idempotency_key": item.idempotencyKey.uuidString,
            "p_occurred_at": Self.formatISO8601(entry.occurredAt),
            "p_memo": entry.memo,
            "p_source": entry.source.rawValue,
            "p_lines": linesPayload,
        ]
        if let fingerprint = entry.externalFingerprint {
            body["p_external_fingerprint"] = fingerprint
        } else {
            body["p_external_fingerprint"] = NSNull()
        }

        var request = makeAuthorizedRequest(
            path: "/rest/v1/rpc/post_journal_entry",
            method: "POST",
            accessToken: accessToken
        )
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private func buildReverseJournalEntryRequest(
        item: SyncOutboxItemDTO,
        accessToken: String
    ) throws -> URLRequest {
        let reversal: PostedJournalEntry
        do {
            reversal = try Self.makeDecoder().decode(PostedJournalEntry.self, from: item.payloadJSON)
        } catch {
            throw SyncError.invalidPayload("Unable to decode PostedJournalEntry for reverseJournalEntry.")
        }

        guard let originalEntryID = reversal.reversalOfID else {
            throw SyncError.invalidPayload("Reversal payload missing reversalOfID.")
        }

        let body: [String: Any] = [
            "p_entry_id": originalEntryID.uuidString,
            "p_reversal_entry_id": reversal.id.uuidString,
            "p_idempotency_key": item.idempotencyKey.uuidString,
            "p_occurred_at": Self.formatISO8601(reversal.occurredAt),
            "p_memo": reversal.memo,
        ]

        var request = makeAuthorizedRequest(
            path: "/rest/v1/rpc/reverse_journal_entry",
            method: "POST",
            accessToken: accessToken
        )
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private func buildUpsertAccountRequest(
        item: SyncOutboxItemDTO,
        accessToken: String
    ) throws -> URLRequest {
        let account: AccountDTO
        do {
            account = try Self.makeDecoder().decode(AccountDTO.self, from: item.payloadJSON)
        } catch {
            throw SyncError.invalidPayload("Unable to decode AccountDTO for upsertAccount.")
        }

        var body: [String: Any] = [
            "id": account.id.uuidString,
            "user_id": account.userID.uuidString,
            "name": account.name,
            "type": account.type.rawValue.uppercased(),
            "subtype": account.subtype.rawValue,
            "currency_code": account.currency.code,
            "currency_exponent": account.currency.exponent,
            "is_archived": account.isArchived,
            "created_at": Self.formatISO8601(account.createdAt),
            "updated_at": Self.formatISO8601(account.updatedAt),
        ]
        if let institutionCode = account.institutionCode {
            body["institution_code"] = institutionCode
        } else {
            body["institution_code"] = NSNull()
        }

        var request = makeAuthorizedRequest(
            path: "/rest/v1/accounts",
            method: "POST",
            accessToken: accessToken
        )
        request.setValue("resolution=merge-duplicates", forHTTPHeaderField: "Prefer")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private func buildDeltaRequest(
        path: String,
        select: String,
        watermark: String?,
        accessToken: String
    ) throws -> URLRequest {
        guard var components = URLComponents(url: endpointURL(path: path), resolvingAgainstBaseURL: false) else {
            throw SyncError.invalidConfiguration("Unable to construct delta URL for \(path).")
        }

        var queryItems = [
            URLQueryItem(name: "select", value: select),
            URLQueryItem(name: "order", value: "updated_at.asc"),
        ]
        if let watermark {
            // Use `gte.` rather than `gt.` so PostgreSQL microsecond timestamps are never skipped
            // across ISO-8601 millisecond serialization; local merge is strictly idempotent.
            queryItems.append(URLQueryItem(name: "updated_at", value: "gte.\(watermark)"))
        }
        components.queryItems = queryItems

        guard let url = components.url else {
            throw SyncError.invalidConfiguration("Unable to finalize delta URL for \(path).")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        applyHeaders(to: &request, accessToken: accessToken)
        return request
    }

    private func makeAuthorizedRequest(
        path: String,
        method: String,
        accessToken: String
    ) -> URLRequest {
        var request = URLRequest(url: endpointURL(path: path))
        request.httpMethod = method
        applyHeaders(to: &request, accessToken: accessToken)
        return request
    }

    private func applyHeaders(to request: inout URLRequest, accessToken: String) {
        request.setValue(configuration.publishableKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    }

    private func endpointURL(path: String) -> URL {
        let baseString = configuration.projectURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let normalizedPath = path.hasPrefix("/") ? path : "/\(path)"
        return URL(string: baseString + normalizedPath) ?? configuration.projectURL.appendingPathComponent(normalizedPath)
    }

    // MARK: - HTTP Status Validation

    private func validateHTTPStatus(_ statusCode: Int, data: Data) throws {
        if (200...299).contains(statusCode) {
            return
        }
        if statusCode == 401 {
            throw SyncError.unauthorized
        }

        let rawSnippet = String(data: data.prefix(256), encoding: .utf8) ?? ""
        let safeSnippet = PrivacyRedactor.redact(rawSnippet)

        if statusCode == 429 || (500...599).contains(statusCode) {
            throw SyncError.transientServerError(statusCode: statusCode, message: safeSnippet)
        }
        throw SyncError.nonRetryableRejection(statusCode: statusCode, message: safeSnippet)
    }

    // MARK: - Remote JSON Decoding

    private func decodeAccounts(from data: Data) throws -> [AccountDTO] {
        guard let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw SyncError.invalidPayload("Expected JSON array for accounts delta.")
        }

        var result: [AccountDTO] = []
        result.reserveCapacity(rows.count)
        for row in rows {
            guard let idString = row["id"] as? String,
                  let id = UUID(uuidString: idString),
                  let userIDString = row["user_id"] as? String,
                  let userID = UUID(uuidString: userIDString),
                  let name = row["name"] as? String,
                  let typeString = row["type"] as? String,
                  let type = AccountType(rawValue: typeString.lowercased()),
                  let subtypeString = row["subtype"] as? String,
                  let subtype = AccountSubtype(rawValue: subtypeString),
                  let currencyCode = row["currency_code"] as? String,
                  let currencyExp = Self.parseInt(row["currency_exponent"]),
                  let currency = try? Currency(
                      code: currencyCode,
                      exponent: currencyExp,
                      symbol: Self.symbol(for: currencyCode)
                  ),
                  let isArchived = row["is_archived"] as? Bool,
                  let createdAtString = row["created_at"] as? String,
                  let createdAt = Self.parseISO8601(createdAtString),
                  let updatedAtString = row["updated_at"] as? String,
                  let updatedAt = Self.parseISO8601(updatedAtString) else {
                throw SyncError.invalidPayload("Malformed account row in delta response.")
            }

            let institutionCode = row["institution_code"] as? String
            result.append(AccountDTO(
                id: id,
                userID: userID,
                name: name,
                type: type,
                subtype: subtype,
                institutionCode: institutionCode,
                currency: currency,
                isArchived: isArchived,
                createdAt: createdAt,
                updatedAt: updatedAt
            ))
        }
        return result
    }

    private func decodeEntries(from data: Data) throws -> ([PostedJournalEntry], Date?) {
        guard let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw SyncError.invalidPayload("Expected JSON array for journal_entries delta.")
        }

        var entries: [PostedJournalEntry] = []
        entries.reserveCapacity(rows.count)
        var maxUpdatedAt: Date?

        for row in rows {
            guard let idString = row["id"] as? String,
                  let id = UUID(uuidString: idString),
                  let userIDString = row["user_id"] as? String,
                  let userID = UUID(uuidString: userIDString),
                  let keyString = row["idempotency_key"] as? String,
                  let idempotencyKey = UUID(uuidString: keyString),
                  let occurredAtString = row["occurred_at"] as? String,
                  let occurredAt = Self.parseISO8601(occurredAtString),
                  let postedAtString = row["posted_at"] as? String,
                  let postedAt = Self.parseISO8601(postedAtString),
                  let memo = row["memo"] as? String,
                  let sourceString = row["source"] as? String,
                  let source = EntrySource(rawValue: sourceString),
                  let statusString = row["status"] as? String,
                  let status = EntryStatus(rawValue: statusString),
                  let rawLines = row["journal_lines"] as? [[String: Any]] else {
                throw SyncError.invalidPayload("Malformed journal_entries row in delta response.")
            }

            if let updatedAtString = row["updated_at"] as? String,
               let updatedAt = Self.parseISO8601(updatedAtString) {
                if let currentMax = maxUpdatedAt {
                    if updatedAt > currentMax { maxUpdatedAt = updatedAt }
                } else {
                    maxUpdatedAt = updatedAt
                }
            }

            let reversalOfID: UUID?
            if let revString = row["reversal_of_id"] as? String {
                reversalOfID = UUID(uuidString: revString)
            } else {
                reversalOfID = nil
            }
            let externalFingerprint = row["external_fingerprint"] as? String

            var lines: [PostedJournalLine] = []
            lines.reserveCapacity(rawLines.count)
            for lineRow in rawLines {
                guard let lineIDString = lineRow["id"] as? String,
                      let lineID = UUID(uuidString: lineIDString),
                      let entryIDString = lineRow["entry_id"] as? String,
                      let entryID = UUID(uuidString: entryIDString),
                      let accountIDString = lineRow["account_id"] as? String,
                      let accountID = UUID(uuidString: accountIDString),
                      let sideString = lineRow["side"] as? String,
                      let side = EntrySide(rawValue: sideString.lowercased()),
                      let amountMinor = Self.parseInt64(lineRow["amount_minor"]),
                      let currencyCode = lineRow["currency_code"] as? String,
                      let currencyExp = Self.parseInt(lineRow["currency_exponent"]),
                      let currency = try? Currency(
                          code: currencyCode,
                          exponent: currencyExp,
                          symbol: Self.symbol(for: currencyCode)
                      ),
                      let baseCurrencyCode = lineRow["base_currency_code"] as? String,
                      let baseAmountMinor = Self.parseInt64(lineRow["base_amount_minor"]),
                      let fxRate = Self.parseDecimal(lineRow["fx_rate"]) else {
                    throw SyncError.invalidPayload("Malformed journal_lines row in delta response.")
                }

                let baseExponent: Int
                if baseCurrencyCode == currencyCode {
                    baseExponent = currencyExp
                } else if let knownExp = Self.knownCurrencyExponents[baseCurrencyCode] {
                    baseExponent = knownExp
                } else {
                    throw SyncError.invalidPayload("Unknown base currency exponent: \(baseCurrencyCode)")
                }

                guard let baseCurrency = try? Currency(
                    code: baseCurrencyCode,
                    exponent: baseExponent,
                    symbol: Self.symbol(for: baseCurrencyCode)
                ) else {
                    throw SyncError.invalidPayload("Invalid base currency code: \(baseCurrencyCode)")
                }

                lines.append(PostedJournalLine(
                    id: lineID,
                    entryID: entryID,
                    accountID: accountID,
                    side: side,
                    amount: Money(amountMinor: amountMinor, currency: currency),
                    fxSnapshot: FXSnapshot(
                        baseCurrency: baseCurrency,
                        baseAmountMinor: baseAmountMinor,
                        fxRate: fxRate
                    )
                ))
            }

            entries.append(PostedJournalEntry(
                id: id,
                userID: userID,
                idempotencyKey: idempotencyKey,
                occurredAt: occurredAt,
                postedAt: postedAt,
                memo: memo,
                source: source,
                status: status,
                reversalOfID: reversalOfID,
                externalFingerprint: externalFingerprint,
                lines: lines
            ))
        }

        return (entries, maxUpdatedAt)
    }

    // MARK: - Formatting & Exact Numeric Parsing Helpers

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private static func formatISO8601(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    private static func parseISO8601(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) {
            return date
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: value)
    }

    private static func parseInt(_ value: Any?) -> Int? {
        if let intVal = value as? Int { return intVal }
        if let int64Val = value as? Int64 { return Int(exactly: int64Val) }
        if let stringVal = value as? String { return Int(stringVal) }
        return nil
    }

    private static func parseInt64(_ value: Any?) -> Int64? {
        if let int64Val = value as? Int64 { return int64Val }
        if let intVal = value as? Int { return Int64(intVal) }
        if let stringVal = value as? String { return Int64(stringVal) }
        return nil
    }

    private static func parseDecimal(_ value: Any?) -> Decimal? {
        if let stringVal = value as? String {
            return Decimal(string: stringVal, locale: Locale(identifier: "en_US_POSIX"))
        }
        if let int64Val = value as? Int64 {
            return Decimal(int64Val)
        }
        if let intVal = value as? Int {
            return Decimal(intVal)
        }
        if let number = value as? NSNumber {
            return Decimal(string: number.stringValue, locale: Locale(identifier: "en_US_POSIX"))
        }
        return nil
    }

    private static func symbol(for code: String) -> String {
        knownCurrencySymbols[code] ?? code
    }
}
