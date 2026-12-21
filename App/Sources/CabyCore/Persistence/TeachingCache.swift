import Foundation

public struct TeachingCacheKey: Encodable, Equatable, Sendable {
    private let keyVersion = 1
    private let promptVersion = PromptBuilder.version
    private let protocolVersion = StructuredStreamParser.version
    private let partition: TeachingPartition
    private let input: String
    private let catalogVersion: Int
    private let inheritancePolicy: InheritancePolicy
    private let profileID: UUID
    private let protocolKind: ProviderProtocol
    private let baseURL: String
    private let query: String?
    private let modelID: String
    private let thinkingEffort: ThinkingEffort
    private let temperature: Double?
    private let presetID: String

    public init(
        partition: TeachingPartition, prompt: TeachingPrompt, catalogVersion: Int,
        inheritancePolicy: InheritancePolicy, profile: APIProfile
    ) {
        self.partition = partition
        input = prompt.user
        self.catalogVersion = catalogVersion
        self.inheritancePolicy = inheritancePolicy
        profileID = profile.id
        protocolKind = profile.protocolKind
        var address = profile.baseURLComponents
        // 单独保存查询串，避免命中旧版本误删查询值末尾斜杠的键。
        query = address?.percentEncodedQuery
        address?.percentEncodedQuery = nil
        baseURL = address?.string ?? profile.baseURL
        modelID = profile.modelID
        thinkingEffort = profile.thinkingEffort
        temperature = profile.temperature
        presetID = profile.presetID
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    func data() throws -> Data {
        try Self.encoder.encode(self)
    }

    fileprivate func reusablePart(of result: TeachingResult) -> TeachingResult? {
        guard result.status == .structured else { return nil }
        return result.partition(partition)
    }
}

public struct TeachingHistorySummary: Decodable, Identifiable, Sendable {
    public let id: UUID
    public let savedAt: Date
    public let preview: String
}

public struct TeachingHistoryEntry: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let savedAt: Date
    public let source: String
    public let language: String?
    public let result: TeachingResult

    public init(id: UUID, savedAt: Date = .now, source: String, language: String?, result: TeachingResult) {
        self.id = id
        self.savedAt = savedAt
        self.source = source
        self.language = language
        self.result = result
    }
}

extension DataStore {
    public func cachedResult(
        for key: TeachingCacheKey, now: Date = .now
    ) throws -> TeachingResult? {
        let seconds = now.timeIntervalSince1970
        let keyData = try key.data()
        guard let result = try sqlite.decodeRows(
            TeachingResult.self,
            "SELECT payload FROM explanation_cache WHERE key = ? AND expires_at > ?",
            [.blob(keyData), .real(seconds)]
        ).first, let part = key.reusablePart(of: result) else { return nil }
        try sqlite.execute("UPDATE explanation_cache SET last_used_at = ? WHERE key = ?", [.real(seconds), .blob(keyData)])
        return part
    }

    public func cacheResult(
        _ result: TeachingResult, for key: TeachingCacheKey, now: Date = .now
    ) throws {
        guard let part = key.reusablePart(of: result) else { return }
        let seconds = now.timeIntervalSince1970
        try sqlite.transaction {
            try sqlite.execute("DELETE FROM explanation_cache WHERE expires_at <= ?", [.real(seconds)])
            try store(part, """
                INSERT OR REPLACE INTO explanation_cache(key, last_used_at, expires_at, payload)
                VALUES (?, ?, ?, ?)
                """, [.blob(try key.data()), .real(seconds), .real(seconds + 30 * 86_400)])
            try sqlite.execute("""
                DELETE FROM explanation_cache WHERE rowid IN (
                    SELECT rowid FROM (
                        SELECT rowid,
                            ROW_NUMBER() OVER (ORDER BY last_used_at DESC, rowid DESC) AS recency,
                            SUM(length(key) + length(payload)) OVER (ORDER BY last_used_at DESC, rowid DESC) AS bytes
                        FROM explanation_cache
                    ) WHERE recency > 500 OR bytes > 104857600
                )
                """)
        }
    }

    public func clearCache() throws {
        try sqlite.execute("DELETE FROM explanation_cache")
    }

    public func history() throws -> [TeachingHistorySummary] {
        try sqlite.decodeRows(TeachingHistorySummary.self, """
            SELECT json_object('id', id,
                'savedAt', json_extract(CAST(payload AS TEXT), '$.savedAt'),
                'preview', substr(ltrim(json_extract(CAST(payload AS TEXT), '$.source'), char(9,10,13,32)), 1, 100))
            FROM explanation_history ORDER BY created_at DESC, rowid DESC
            """)
    }

    public func history(id: UUID) throws -> TeachingHistoryEntry? {
        try sqlite.decodeRows(TeachingHistoryEntry.self,
            "SELECT payload FROM explanation_history WHERE id = ?", [.text(id.uuidString)]).first
    }

    /// 最近一条讲过该知识点的历史；在 SQLite 内筛选，只解码命中的那一行。
    public func latestHistory(teaching topicID: String) throws -> TeachingHistoryEntry? {
        try sqlite.decodeRows(TeachingHistoryEntry.self, """
            SELECT payload FROM explanation_history
            WHERE EXISTS (
                SELECT 1 FROM json_each(CAST(payload AS TEXT), '$.result.lessons')
                WHERE json_extract(value, '$.topicID') = ?
            )
            ORDER BY created_at DESC, rowid DESC LIMIT 1
            """, [.text(topicID)]).first
    }

    public func saveHistory(_ entry: TeachingHistoryEntry, limit: Int) throws {
        try sqlite.transaction {
            try store(entry, """
                INSERT OR REPLACE INTO explanation_history(id, created_at, payload) VALUES (?, ?, ?)
                """, [.text(entry.id.uuidString), .real(entry.savedAt.timeIntervalSince1970)])
            try sqlite.execute("""
                DELETE FROM explanation_history WHERE id IN (
                    SELECT id FROM explanation_history ORDER BY created_at DESC, rowid DESC LIMIT -1 OFFSET ?
                )
                """, [.integer(max(0, limit))])
        }
    }

    public func deleteHistory(id: UUID) throws {
        try sqlite.execute("DELETE FROM explanation_history WHERE id = ?", [.text(id.uuidString)])
    }

    public func clearHistory() throws {
        try sqlite.execute("DELETE FROM explanation_history")
    }
}
