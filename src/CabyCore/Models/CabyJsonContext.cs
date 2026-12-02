using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.Json.Serialization.Metadata;
using CabyCore.Domain;
using CabyCore.Network;
using CabyCore.Persistence;

namespace CabyCore.Models;

[JsonSourceGenerationOptions(PropertyNamingPolicy = JsonKnownNamingPolicy.CamelCase,
    DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull, UseStringEnumConverter = true)]
[JsonSerializable(typeof(ApiProfile))]
[JsonSerializable(typeof(ProviderPreset[]))]
[JsonSerializable(typeof(KnowledgeData))]
[JsonSerializable(typeof(DeviceSettings))]
[JsonSerializable(typeof(Curriculum))]
[JsonSerializable(typeof(Track))]
[JsonSerializable(typeof(Topic))]
[JsonSerializable(typeof(AgnosticConcept))]
[JsonSerializable(typeof(LearnerProfile))]
[JsonSerializable(typeof(MasteryRecord))]
[JsonSerializable(typeof(ConceptSyncGroup))]
[JsonSerializable(typeof(InheritanceRule))]
[JsonSerializable(typeof(ReviewRecord))]
[JsonSerializable(typeof(SourceSnapshot))]
[JsonSerializable(typeof(SourceReference))]
[JsonSerializable(typeof(TeachingResult))]
[JsonSerializable(typeof(ResolvedMastery))]
[JsonSerializable(typeof(PromptLearner))]
[JsonSerializable(typeof(PromptPayload))]
[JsonSerializable(typeof(ProtocolLessonHeader))]
[JsonSerializable(typeof(ProtocolTopics))]
[JsonSerializable(typeof(OpenAiChatRequest))]
[JsonSerializable(typeof(OpenAiStreamChunk))]
[JsonSerializable(typeof(OpenAiModelList))]
[JsonSerializable(typeof(AnthropicMessagesRequest))]
[JsonSerializable(typeof(AnthropicStreamEvent))]
[JsonSerializable(typeof(KnowledgeDocument))]
[JsonSerializable(typeof(KnowledgeMetadata))]
[JsonSerializable(typeof(TeachingCacheKey))]
[JsonSerializable(typeof(TeachingHistoryEntry))]
[JsonSerializable(typeof(Dictionary<string, string>), TypeInfoPropertyName = "StringDictionary")]
internal sealed partial class CabyJsonContext : JsonSerializerContext
{
    private static class PromptSerializer
    {
        internal static readonly CabyJsonContext Instance = new(new JsonSerializerOptions(Default.Options)
        {
            Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping
        });
    }

    internal static CabyJsonContext Prompt => PromptSerializer.Instance;

    public static byte[] OrderedUtf8<T>(T value, JsonTypeInfo<T> type) => JsonSerializer.SerializeToUtf8Bytes(value, type);

    internal static string PromptJson<T>(T value, JsonTypeInfo<T> type) =>
        JsonSerializer.Serialize(value, type).Replace("<", "\\u003c", StringComparison.Ordinal);

    internal static T LoadBundled<T>(string name, JsonTypeInfo<T> type)
    {
        using var stream = typeof(CabyJsonContext).Assembly.GetManifestResourceStream($"CabyCore.Resources.{name}.json")
            ?? throw new InvalidOperationException($"缺少内置资源 {name}.json。");
        return JsonSerializer.Deserialize(stream, type)
            ?? throw new JsonException($"内置资源 {name}.json 为空。");
    }
}

internal sealed class CamelCaseEnumConverter<T>() : JsonStringEnumConverter<T>(JsonNamingPolicy.CamelCase, allowIntegerValues: false)
    where T : struct, Enum;
