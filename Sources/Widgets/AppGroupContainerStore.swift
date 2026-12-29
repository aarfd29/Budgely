import Foundation
import CoreContracts

/// Thread-safe, actor-isolated file store backing Budgely's App Group (`group.com.budgely.app`).
///
/// Uses atomic writes (`[.atomic]`) so extensions and WidgetKit never observe truncated JSON.
/// On iOS, files are written with `.completeFileProtectionUntilFirstUserAuthentication` so
/// background Shortcut intents and WidgetKit timelines remain readable after first unlock.
///
/// Auth tokens, refresh tokens, CVVs, and encryption keys MUST NEVER be stored here.
public actor AppGroupContainerStore {
    private let explicitContainerURL: URL?
    private let suiteIdentifier: String

    public init(
        containerURL: URL? = nil,
        suiteIdentifier: String = BudgelyAppGroupConfig.suiteIdentifier
    ) {
        self.explicitContainerURL = containerURL
        self.suiteIdentifier = suiteIdentifier
    }

    private func resolveContainerURL() throws -> URL {
        if let explicitContainerURL {
            return explicitContainerURL
        }
        #if os(iOS) || os(macOS) || os(tvOS) || os(watchOS)
        guard let url = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: suiteIdentifier
        ) else {
            throw WidgetError.appGroupUnavailable
        }
        return url
        #else
        throw WidgetError.appGroupUnavailable
        #endif
    }

    private func fileURL(for filename: String) throws -> URL {
        let base = try resolveContainerURL()
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent(filename, isDirectory: false)
    }

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            var container = encoder.singleValueContainer()
            try container.encode(formatter.string(from: date))
        }
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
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
        return decoder
    }

    private func writeAtomic<T: Encodable>(_ value: T, to filename: String) throws {
        let data: Data
        do {
            data = try Self.makeEncoder().encode(value)
        } catch {
            throw WidgetError.encodingFailed
        }

        let url = try fileURL(for: filename)
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: [.atomic])
        #endif
    }

    private func readOptional<T: Decodable>(_ type: T.Type, from filename: String) throws -> T? {
        let url = try fileURL(for: filename)
        guard FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }
        let data = try Data(contentsOf: url)
        do {
            return try Self.makeDecoder().decode(T.self, from: data)
        } catch {
            throw WidgetError.decodingFailed
        }
    }

    // MARK: - WidgetSnapshot

    public func saveWidgetSnapshot(_ snapshot: WidgetSnapshot) throws {
        try writeAtomic(snapshot, to: BudgelyAppGroupConfig.widgetSnapshotFilename)
    }

    public func loadWidgetSnapshot() throws -> WidgetSnapshot? {
        try readOptional(WidgetSnapshot.self, from: BudgelyAppGroupConfig.widgetSnapshotFilename)
    }

    // MARK: - AppGroupSessionState

    public func saveSessionState(_ state: AppGroupSessionState) throws {
        try writeAtomic(state, to: BudgelyAppGroupConfig.sessionStateFilename)
    }

    public func loadSessionState() throws -> AppGroupSessionState? {
        try readOptional(AppGroupSessionState.self, from: BudgelyAppGroupConfig.sessionStateFilename)
    }

    // MARK: - Interactive Widget Quick-Log Queue

    public func loadQuickLogQueue() throws -> [WidgetQuickLogQueueItem] {
        try readOptional([WidgetQuickLogQueueItem].self, from: BudgelyAppGroupConfig.widgetQuickLogQueueFilename) ?? []
    }

    public func saveQuickLogQueue(_ items: [WidgetQuickLogQueueItem]) throws {
        try writeAtomic(items, to: BudgelyAppGroupConfig.widgetQuickLogQueueFilename)
    }

    public func appendQuickLogItem(_ item: WidgetQuickLogQueueItem) throws {
        var existing = try loadQuickLogQueue()
        if !existing.contains(where: { $0.idempotencyKey == item.idempotencyKey }) {
            existing.append(item)
            try saveQuickLogQueue(existing)
        }
    }

    /// Removes only items whose IDs are in `drainedIDs`, preserving any concurrently appended items.
    public func removeQuickLogItems(ids drainedIDs: Set<UUID>) throws {
        guard !drainedIDs.isEmpty else { return }
        let remaining = try loadQuickLogQueue().filter { !drainedIDs.contains($0.id) }
        try saveQuickLogQueue(remaining)
    }

    public func clearQuickLogQueue() throws {
        try saveQuickLogQueue([])
    }

    // MARK: - Shortcuts Staging Queue

    public func loadShortcutsStagingQueue() throws -> [CapturedTransactionDraft] {
        try readOptional([CapturedTransactionDraft].self, from: BudgelyAppGroupConfig.shortcutsStagingQueueFilename) ?? []
    }

    public func appendShortcutsStagingDraft(_ draft: CapturedTransactionDraft) throws {
        var existing = try loadShortcutsStagingQueue()
        if !existing.contains(where: { $0.id == draft.id }) {
            existing.append(draft)
            try writeAtomic(existing, to: BudgelyAppGroupConfig.shortcutsStagingQueueFilename)
        }
    }

    public func clearShortcutsStagingQueue() throws {
        try writeAtomic([CapturedTransactionDraft](), to: BudgelyAppGroupConfig.shortcutsStagingQueueFilename)
    }
}
