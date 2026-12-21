import Foundation

public final class DataStore {
    let sqlite: SQLite
    private let directory: URL
    private let encoder = JSONEncoder()
    private static let schemaVersion = 1

    public static func applicationDirectory() throws -> URL {
        try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        ).appending(path: "Caby", directoryHint: .isDirectory)
    }

    public init(directory: URL, catalog: Curriculum? = nil) throws {
        self.directory = directory
        let file = directory.appending(path: "caby.db")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        sqlite = try SQLite(file)
        let version = try sqlite.integer("PRAGMA user_version")
        guard version <= Self.schemaVersion else { throw DataStoreError.unsupportedVersion(version) }
        if version > 0 {
            _ = try backup()
            try upgradeCatalog(to: catalog)
        }
        if version == 0 {
            let seed = try catalog ?? Curriculum.bundled()
            try sqlite.transaction {
                try sqlite.execute(Self.initialSchema)
                try writeKnowledge(KnowledgeData(catalog: seed))
                try sqlite.execute("PRAGMA user_version = \(Self.schemaVersion)")
            }
        }
    }

    /// 内置清单有新版本时升级已有数据库的清单；掌握、复习、同步组和继承规则都按稳定 ID 保留。
    private func upgradeCatalog(to catalog: Curriculum?) throws {
        guard try knowledgeMetadata().catalogVersion < (catalog?.version ?? Curriculum.bundledVersion) else { return }
        var knowledge = try knowledge()
        knowledge.catalog = knowledge.catalog.upgraded(to: try catalog ?? Curriculum.bundled())
        try saveKnowledge(knowledge)
    }

    public func knowledge() throws -> KnowledgeData {
        var result = try knowledgeConfiguration(metadata: knowledgeMetadata(), tracks: knowledgeTracks())
        result.mastery = try sqlite.decodeRows(MasteryRecord.self, "SELECT payload FROM mastery_records ORDER BY topic_id")
        result.reviews = try sqlite.decodeRows(ReviewRecord.self, "SELECT payload FROM review_records ORDER BY reviewed_at DESC")
        return result
    }

    private func knowledgeMetadata() throws -> KnowledgeMetadata {
        guard let metadata = try sqlite.decodeRows(KnowledgeMetadata.self, "SELECT payload FROM learner_profile").first
        else { throw DataStoreError.sqlite("缺少学习画像。") }
        return metadata
    }

    private func knowledgeTracks() throws -> [Track] {
        try sqlite.decodeRows(Track.self, "SELECT payload FROM tracks ORDER BY rowid")
    }

    private func knowledgeConfiguration(metadata: KnowledgeMetadata, tracks: [Track]) throws -> KnowledgeData {
        var catalog = Curriculum(
            version: metadata.catalogVersion, tracks: tracks,
            topics: try sqlite.decodeRows(Topic.self, "SELECT payload FROM topics ORDER BY rowid"),
            concepts: metadata.concepts, defaultSyncConceptIDs: metadata.defaultSyncConceptIDs
        )
        catalog.inheritanceRules = try sqlite.decodeRows(
            InheritanceRule.self, "SELECT payload FROM inheritance_rules ORDER BY rowid"
        )
        var result = KnowledgeData(catalog: catalog, learner: metadata.learner)
        result.teachingLanguage = metadata.teachingLanguage
        result.keepsEnglishTerms = metadata.keepsEnglishTerms
        result.inheritancePolicy = metadata.inheritancePolicy
        result.syncEnabled = metadata.syncEnabled
        result.syncGroups = try sqlite.decodeRows(ConceptSyncGroup.self, "SELECT payload FROM sync_groups ORDER BY rowid")
        return result
    }

    /// 保存一次知识库编辑，返回按数据库读取顺序排列的结果。
    /// 只有掌握或复习记录变化时只写变化的行；清单、掌握、同步组和复习记录都未变时只写学习画像一行；否则校验后整体重写。
    public func saveKnowledge(_ knowledge: KnowledgeData, previous: KnowledgeData) throws -> KnowledgeData {
        var value = knowledge
        value.mastery.sort { $0.topicID.utf8.lexicographicallyPrecedes($1.topicID.utf8) }
        value.reviews.sort { $0.reviewedAt > $1.reviewedAt }
        var recordsOnly = previous
        recordsOnly.mastery = value.mastery
        recordsOnly.reviews = value.reviews
        if value == recordsOnly {
            try KnowledgeTransfer.validateRecords(value, topics: Set(value.catalog.topics.lazy.map(\.id)))
            try sqlite.transaction { try writeRecords(value, previous: previous) }
        } else if value.catalog == previous.catalog, value.mastery == previous.mastery,
           value.syncGroups == previous.syncGroups, value.reviews == previous.reviews {
            try saveKnowledgeMetadata(value)
        } else {
            try saveKnowledge(value)
        }
        return value
    }

    public func saveKnowledge(_ knowledge: KnowledgeData) throws {
        try KnowledgeTransfer.validate(knowledge)
        try sqlite.transaction { try writeKnowledge(knowledge) }
    }

    /// Writes learner and teaching preferences against the currently stored catalog and rules.
    func saveKnowledgeMetadata(_ knowledge: KnowledgeData) throws {
        try sqlite.transaction {
            var metadata = try knowledgeMetadata()
            let tracks = try knowledgeTracks()
            let learnerTracks = Set(knowledge.learner.primaryTrackIDs + knowledge.learner.enabledFrameworkIDs)
            guard learnerTracks.isSubset(of: Set(tracks.lazy.map(\.id))) else {
                throw DataStoreError.invalidKnowledge("记录引用了不存在的清单或知识点。")
            }
            metadata.learner = knowledge.learner
            metadata.teachingLanguage = knowledge.teachingLanguage
            metadata.keepsEnglishTerms = knowledge.keepsEnglishTerms
            metadata.inheritancePolicy = knowledge.inheritancePolicy
            metadata.syncEnabled = knowledge.syncEnabled
            if metadata.syncEnabled {
                try knowledgeConfiguration(metadata: metadata, tracks: tracks).resolver().validate()
            }
            try store(metadata, Self.metadataInsert)
        }
    }

    /// 按稳定 ID 移出仍存在的记录，剩下的才是需要删除的行。
    private func writeRecords(_ knowledge: KnowledgeData, previous: KnowledgeData) throws {
        if knowledge.mastery != previous.mastery {
            var old = Dictionary(previous.mastery.lazy.map { ($0.topicID, $0) }, uniquingKeysWith: { _, last in last })
            for record in knowledge.mastery {
                guard old.removeValue(forKey: record.topicID) != record else { continue }
                try store(record, "INSERT OR REPLACE INTO mastery_records(topic_id, payload) VALUES (?, ?)", [.text(record.topicID)])
            }
            for id in old.keys {
                try sqlite.execute("DELETE FROM mastery_records WHERE topic_id = ?", [.text(id)])
            }
        }
        if knowledge.reviews != previous.reviews {
            var old = Dictionary(previous.reviews.lazy.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
            for review in knowledge.reviews {
                guard old.removeValue(forKey: review.id) != review else { continue }
                try store(review, "INSERT OR REPLACE INTO review_records(id, topic_id, reviewed_at, payload) VALUES (?, ?, ?, ?)", reviewKeys(review))
            }
            for id in old.keys {
                try sqlite.execute("DELETE FROM review_records WHERE id = ?", [.text(id.uuidString)])
            }
        }
    }

    public func profiles() throws -> [APIProfile] {
        try sqlite.decodeRows(APIProfile.self, "SELECT payload FROM api_profiles ORDER BY rowid")
    }

    /// 服务行和凭据已有各自的写入与回滚。两者失败时同时撤回本机选择。
    package func updateProfiles(
        settings: DeviceSettings, selection: (inout DeviceSettings) -> Void, write: () throws -> Void
    ) throws -> DeviceSettings {
        var next = settings
        selection(&next)
        let changed = next != settings
        if changed { try saveDeviceSettings(next) }
        do {
            try write()
            return next
        } catch {
            if changed { try saveDeviceSettings(settings) }
            throw error
        }
    }

    public func saveProfile(_ profile: APIProfile) throws {
        try store(profile, """
            INSERT INTO api_profiles(id, payload) VALUES (?, ?)
            ON CONFLICT(id) DO UPDATE SET payload = excluded.payload
            """, [.text(profile.id.uuidString)])
    }

    public func deleteProfile(id: UUID) throws {
        try sqlite.execute("DELETE FROM api_profiles WHERE id = ?", [.text(id.uuidString)])
    }

    public func saveProfile(_ profile: APIProfile, key: String?, in secrets: SecretStore) throws {
        try setKey(key, for: profile.id, in: secrets) { try saveProfile(profile) }
    }

    public func deleteProfile(id: UUID, clearingKeyIn secrets: SecretStore) throws {
        try setKey(nil, for: id, in: secrets) { try deleteProfile(id: id) }
    }

    /// 先写 Key 再写服务行；服务行写入失败时放回原来的 Key。
    private func setKey(_ key: String?, for id: UUID, in secrets: SecretStore, then write: () throws -> Void) throws {
        let previous = try secrets.key(for: id)
        try secrets.setKey(key, for: id)
        do { try write() }
        catch {
            try secrets.setKey(previous, for: id)
            throw error
        }
    }

    public func deviceSettings() throws -> DeviceSettings {
        let url = directory.appending(path: "device-settings.json")
        do { return try JSONDecoder().decode(DeviceSettings.self, from: Data(contentsOf: url)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return DeviceSettings() }
    }

    public func saveDeviceSettings(_ settings: DeviceSettings) throws {
        try encoder.encode(settings).write(to: directory.appending(path: "device-settings.json"), options: .atomic)
    }

    public func backups() throws -> [URL] {
        let url = directory.appending(path: "backups", directoryHint: .isDirectory)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("caby-") && $0.pathExtension == "db" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    @discardableResult
    public func backup() throws -> URL {
        let folder = directory.appending(path: "backups", directoryHint: .isDirectory)
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let time = Int64(Date.now.timeIntervalSince1970 * 1000)
        let target = folder.appending(path: "caby-\(time)-\(UUID().uuidString).db")
        let temporary = folder.appending(path: ".\(UUID().uuidString).tmp")
        defer { try? fileManager.removeItem(at: temporary) }
        try sqlite.backup(to: temporary)
        try fileManager.moveItem(at: temporary, to: target)
        for old in try backups().dropFirst(5) { try fileManager.removeItem(at: old) }
        return target
    }

    public func restore(from url: URL, clearingKeysIn secrets: SecretStore) throws -> [String] {
        let source = try SQLite(url, readOnly: true)
        let version = try source.integer("PRAGMA user_version")
        guard version == Self.schemaVersion else { throw DataStoreError.unsupportedVersion(version) }
        let addresses = Dictionary(uniqueKeysWithValues: try profiles().map { ($0.id, $0.baseURL) })
        let changed = try source.decodeRows(APIProfile.self, "SELECT payload FROM api_profiles ORDER BY rowid")
            .filter { addresses[$0.id] != $0.baseURL }
        var removed: [UUID: String] = [:]
        do {
            for profile in changed {
                if let key = try secrets.key(for: profile.id) {
                    try secrets.setKey(nil, for: profile.id)
                    removed[profile.id] = key
                }
            }
            try sqlite.restore(from: source)
        } catch {
            for (id, key) in removed { try secrets.setKey(key, for: id) }
            throw error
        }
        return changed.filter { $0.requiresKey || removed[$0.id] != nil }.map(\.name)
    }

    private func writeKnowledge(_ knowledge: KnowledgeData) throws {
        try sqlite.execute("""
            DELETE FROM review_records;
            DELETE FROM mastery_records;
            DELETE FROM inheritance_allowlists;
            DELETE FROM inheritance_rules;
            DELETE FROM sync_groups;
            DELETE FROM aliases;
            DELETE FROM topics;
            DELETE FROM tracks;
            """)
        try store(KnowledgeMetadata(knowledge), Self.metadataInsert)
        try storeRows(knowledge.catalog.tracks, "INSERT INTO tracks(id, payload) VALUES (?, ?)") {
            [.text($0.id)]
        }
        try storeRows(knowledge.catalog.topics, "INSERT INTO topics(id, track_id, parent_id, payload) VALUES (?, ?, NULLIF(?, ''), ?)") { topic in
            [
                .text(topic.id), .text(topic.trackID), .text(topic.parentID ?? "")
            ]
        }
        try sqlite.withPreparedWrite("INSERT INTO aliases(topic_id, value) VALUES (?, ?)") { insert in
            for topic in knowledge.catalog.topics {
                for alias in Set(topic.aliases) {
                    try insert([.text(topic.id), .text(alias)])
                }
            }
        }
        try storeRows(knowledge.catalog.inheritanceRules, "INSERT INTO inheritance_rules(source, target, payload) VALUES (?, ?, ?)") {
            [.text($0.sourceTrackID), .text($0.targetTrackID)]
        }
        try sqlite.withPreparedWrite("INSERT INTO inheritance_allowlists(source, target, concept_id) VALUES (?, ?, ?)") { insert in
            for rule in knowledge.catalog.inheritanceRules {
                let key: [SQLite.Value] = [.text(rule.sourceTrackID), .text(rule.targetTrackID)]
                for concept in rule.allowedConceptIDs.sorted() {
                    try insert(key + [.text(concept)])
                }
            }
        }
        try storeRows(knowledge.syncGroups, "INSERT INTO sync_groups(payload) VALUES (?)") { _ in [] }
        try storeRows(knowledge.mastery, "INSERT INTO mastery_records(topic_id, payload) VALUES (?, ?)") {
            [.text($0.topicID)]
        }
        try storeRows(knowledge.reviews, Self.reviewInsert, keys: reviewKeys)
    }

    private func storeRows<T: Encodable>(_ rows: [T], _ sql: String, keys: (T) -> [SQLite.Value]) throws {
        guard !rows.isEmpty else { return }
        try sqlite.withPreparedWrite(sql) { insert in
            for row in rows {
                try insert(keys(row) + [.blob(try encoder.encode(row))])
            }
        }
    }

    private func reviewKeys(_ review: ReviewRecord) -> [SQLite.Value] {
        [.text(review.id.uuidString), .text(review.topicID), .integer(Int(review.reviewedAt.timeIntervalSince1970))]
    }

    func store<T: Encodable>(_ value: T, _ sql: String, _ keys: [SQLite.Value] = []) throws {
        try sqlite.execute(sql, keys + [.blob(try encoder.encode(value))])
    }

    private struct KnowledgeMetadata: Codable {
        var learner: LearnerProfile
        var teachingLanguage: String
        var keepsEnglishTerms: Bool
        var inheritancePolicy: InheritancePolicy
        var syncEnabled: Bool
        let catalogVersion: Int
        let concepts: [AgnosticConcept]
        let defaultSyncConceptIDs: Set<String>

        init(_ knowledge: KnowledgeData) {
            learner = knowledge.learner
            teachingLanguage = knowledge.teachingLanguage
            keepsEnglishTerms = knowledge.keepsEnglishTerms
            inheritancePolicy = knowledge.inheritancePolicy
            syncEnabled = knowledge.syncEnabled
            catalogVersion = knowledge.catalog.version
            concepts = knowledge.catalog.concepts
            defaultSyncConceptIDs = knowledge.catalog.defaultSyncConceptIDs
        }
    }

    private static let metadataInsert = "INSERT OR REPLACE INTO learner_profile(id, payload) VALUES (1, ?)"
    private static let reviewInsert = "INSERT INTO review_records(id, topic_id, reviewed_at, payload) VALUES (?, ?, ?, ?)"

    private static let initialSchema = """
        CREATE TABLE learner_profile (id INTEGER PRIMARY KEY CHECK(id = 1), payload BLOB NOT NULL);
        CREATE TABLE api_profiles (id TEXT PRIMARY KEY, payload BLOB NOT NULL);
        CREATE TABLE tracks (id TEXT PRIMARY KEY, payload BLOB NOT NULL);
        CREATE TABLE topics (
            id TEXT PRIMARY KEY, track_id TEXT NOT NULL REFERENCES tracks(id),
            parent_id TEXT REFERENCES topics(id) DEFERRABLE INITIALLY DEFERRED, payload BLOB NOT NULL
        );
        CREATE TABLE aliases (
            topic_id TEXT NOT NULL REFERENCES topics(id), value TEXT NOT NULL, PRIMARY KEY(topic_id, value)
        );
        CREATE TABLE mastery_records (topic_id TEXT PRIMARY KEY REFERENCES topics(id), payload BLOB NOT NULL);
        CREATE TABLE inheritance_rules (
            source TEXT REFERENCES tracks(id), target TEXT REFERENCES tracks(id), payload BLOB NOT NULL, PRIMARY KEY(source, target)
        );
        CREATE TABLE inheritance_allowlists (
            source TEXT, target TEXT, concept_id TEXT, PRIMARY KEY(source, target, concept_id),
            FOREIGN KEY (source, target) REFERENCES inheritance_rules(source, target)
        );
        CREATE TABLE sync_groups (payload BLOB NOT NULL);
        CREATE TABLE review_records (id TEXT PRIMARY KEY, topic_id TEXT NOT NULL REFERENCES topics(id), reviewed_at INTEGER NOT NULL, payload BLOB NOT NULL);
        CREATE TABLE explanation_history (id TEXT PRIMARY KEY, created_at REAL NOT NULL, payload BLOB NOT NULL);
        CREATE TABLE explanation_cache (key BLOB PRIMARY KEY, last_used_at REAL NOT NULL, expires_at REAL NOT NULL, payload BLOB NOT NULL);
        """
}
