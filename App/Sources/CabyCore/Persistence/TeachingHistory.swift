import Foundation

extension DataStore {
    public func history(searchable: Bool = false) throws -> [TeachingHistorySummary] {
        // 开始搜索时才读取完整原文和知识点名称，讲解正文仍只在选中后加载。
        let fields = searchable ? """
            'source', json_extract(doc, '$.source'),
            'names', (SELECT json_group_array(name) FROM (
                SELECT json_extract(value, '$.title') AS name FROM json_each(doc, '$.result.lessons')
                UNION ALL SELECT json_extract(value, '$.name') FROM json_each(doc, '$.result.topics.discovered')
            ) WHERE name IS NOT NULL),
            'topicIDs', (SELECT json_group_array(topic) FROM (
                SELECT json_extract(value, '$.topicID') AS topic FROM json_each(doc, '$.result.lessons')
                UNION SELECT value FROM json_each(doc, '$.result.topics.matched_ids')
            ))
            """ : "'source', substr(ltrim(json_extract(doc, '$.source'), char(9,10,13,32)), 1, 100)"
        return try sqlite.decodeRows(TeachingHistorySummary.self, """
            SELECT json_object('id', id, 'savedAt', json_extract(doc, '$.savedAt'),
                'language', json_extract(doc, '$.language'), \(fields))
            FROM (SELECT id, CAST(payload AS TEXT) AS doc, created_at, rowid AS position
                  FROM explanation_history) ORDER BY created_at DESC, position DESC
            """)
    }

    public func history(id: UUID) throws -> TeachingHistoryEntry? {
        try sqlite.decodeFirst(TeachingHistoryEntry.self,
            "SELECT payload FROM explanation_history WHERE id = ?", [.text(id.uuidString)])
    }

    /// 旧记录可能保存了中断的语法正文。按时间解码候选，找到可展示的课文就停止。
    public func latestHistory(teaching topicID: String) throws -> TeachingHistoryEntry? {
        try sqlite.decodeFirst(TeachingHistoryEntry.self, """
            SELECT payload FROM explanation_history
            WHERE EXISTS (
                SELECT 1 FROM json_each(CAST(payload AS TEXT), '$.result.lessons')
                WHERE json_extract(value, '$.topicID') = ?
            )
            ORDER BY created_at DESC, rowid DESC
            """, [.text(topicID)]) { $0.lesson(for: topicID) != nil }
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
