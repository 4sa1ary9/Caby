using System.Text.Json.Serialization;
using CabyCore.Domain;
using CabyCore.Models;
using CabyCore.Network;

namespace CabyCore.Persistence;

public sealed record TeachingCacheKey
{
    public int KeyVersion { get; init; } = 1;
    public int PromptVersion { get; init; } = PromptBuilder.Version;
    public int ProtocolVersion { get; init; } = StructuredStreamParser.Version;
    public TeachingPartition Partition { get; init; }
    public string Input { get; init; } = "";
    public int CatalogVersion { get; init; }
    public InheritancePolicy InheritancePolicy { get; init; }
    public Guid ProfileId { get; init; }
    public ProviderProtocol ProtocolKind { get; init; }
    [JsonPropertyName("baseURL")]
    public string BaseUrl { get; init; } = "";
    public string ModelId { get; init; } = "";
    public ThinkingEffort ThinkingEffort { get; init; }
    [JsonIgnore(Condition = JsonIgnoreCondition.Never)]
    public double? Temperature { get; init; }
    [JsonIgnore(Condition = JsonIgnoreCondition.Never)]
    public string? PresetId { get; init; }

    public TeachingCacheKey() { }

    public TeachingCacheKey(TeachingPartition partition, TeachingPrompt prompt, int catalogVersion,
        InheritancePolicy inheritancePolicy, ApiProfile profile)
    {
        Partition = partition;
        Input = prompt.User;
        CatalogVersion = catalogVersion;
        InheritancePolicy = inheritancePolicy;
        ProfileId = profile.Id;
        ProtocolKind = profile.ProtocolKind;
        BaseUrl = profile.BaseUrl.Trim().TrimEnd('/');
        ModelId = profile.ModelId;
        ThinkingEffort = profile.ThinkingEffort;
        Temperature = profile.Temperature;
        PresetId = profile.PresetId;
    }

    public byte[] ToBytes() => CabyJsonContext.OrderedUtf8(this, CabyJsonContext.Default.TeachingCacheKey);
}

public sealed record TeachingHistoryEntry
{
    public Guid Id { get; init; } = Guid.NewGuid();
    public DateTimeOffset SavedAt { get; init; } = DateTimeOffset.UtcNow;
    public string Source { get; init; } = "";
    public string? Language { get; init; }
    public required TeachingResult Result { get; init; }
}

public sealed partial class DataStore
{
    private static readonly TimeSpan CacheLifetime = TimeSpan.FromDays(30);
    private const int CacheLimit = 500;
    private const int CacheByteLimit = 100 * 1024 * 1024;

    public TeachingResult? CachedResult(TeachingCacheKey key, DateTimeOffset? now = null, bool enabled = true, bool bypass = false)
    {
        if (!enabled || bypass)
            return null;

        return WithDatabase(db => ReadRows(db, null, CabyJsonContext.Default.TeachingResult, """
            UPDATE explanation_cache
            SET last_used_at = $now, rowid = (SELECT MAX(rowid) + 1 FROM explanation_cache)
            WHERE key = $key AND expires_at > $now
            RETURNING payload
            """, ("$key", key.ToBytes()), ("$now", (now ?? DateTimeOffset.UtcNow).UtcTicks)).SingleOrDefault());
    }

    public void CacheResult(TeachingResult result, TeachingCacheKey key, DateTimeOffset? now = null, bool enabled = true)
    {
        if (!enabled || result.Status != TeachingStatus.Structured || result.Partition(key.Partition) is not { } partition)
            return;

        var time = now ?? DateTimeOffset.UtcNow;
        WithDatabase(db =>
        {
            using var transaction = db.BeginTransaction();
            Execute(db, transaction, "DELETE FROM explanation_cache WHERE expires_at <= $now", ("$now", time.UtcTicks));
            Execute(db, transaction, """
                INSERT OR REPLACE INTO explanation_cache(key, last_used_at, expires_at, payload)
                VALUES ($key, $now, $expires, $payload)
                """, ("$key", key.ToBytes()), ("$now", time.UtcTicks), ("$expires", (time + CacheLifetime).UtcTicks),
                ("$payload", Payload(partition, CabyJsonContext.Default.TeachingResult)));
            Execute(db, transaction, """
                DELETE FROM explanation_cache WHERE rowid IN (
                    SELECT rowid FROM (
                        SELECT rowid,
                               ROW_NUMBER() OVER (ORDER BY last_used_at DESC, rowid DESC) AS recency,
                               SUM(length(key) + length(payload)) OVER (ORDER BY last_used_at DESC, rowid DESC) AS bytes
                        FROM explanation_cache
                    ) WHERE recency > $limit OR bytes > $byteLimit
                )
                """, ("$limit", CacheLimit), ("$byteLimit", CacheByteLimit));
            transaction.Commit();
        });
    }

    public void ClearCache() => WithDatabase(db => Execute(db, null, "DELETE FROM explanation_cache"));

    public TeachingHistoryEntry[] LoadHistory() => WithDatabase(db => ReadRows(db, null, CabyJsonContext.Default.TeachingHistoryEntry,
        "SELECT payload FROM explanation_history ORDER BY created_at DESC, rowid DESC"));

    public void SaveHistory(TeachingHistoryEntry entry, int limit, bool enabled = true)
    {
        if (!enabled)
            return;

        WithDatabase(db =>
        {
            using var transaction = db.BeginTransaction();
            Execute(db, transaction, """
                INSERT OR REPLACE INTO explanation_history(id, created_at, payload) VALUES ($id, $created, $payload)
                """, ("$id", entry.Id.ToString("D")), ("$created", entry.SavedAt.UtcTicks),
                ("$payload", Payload(entry, CabyJsonContext.Default.TeachingHistoryEntry)));
            Execute(db, transaction, """
                DELETE FROM explanation_history WHERE id IN (
                    SELECT id FROM explanation_history ORDER BY created_at DESC, rowid DESC LIMIT -1 OFFSET $limit
                )
                """, ("$limit", Math.Max(0, limit)));
            transaction.Commit();
        });
    }

    public void DeleteHistory(Guid id) => WithDatabase(db =>
        Execute(db, null, "DELETE FROM explanation_history WHERE id = $id", ("$id", id.ToString("D"))));

    public void ClearHistory() => WithDatabase(db => Execute(db, null, "DELETE FROM explanation_history"));
}
