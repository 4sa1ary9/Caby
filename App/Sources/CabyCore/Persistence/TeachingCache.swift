import Foundation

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
        invalidatePendingCacheWrites()
    }
}
