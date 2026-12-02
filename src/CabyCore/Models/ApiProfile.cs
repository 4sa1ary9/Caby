using System.Text.Json.Serialization;

namespace CabyCore.Models;

[JsonConverter(typeof(CamelCaseEnumConverter<ProviderProtocol>))]
public enum ProviderProtocol
{
    [JsonStringEnumMemberName("openAICompatible")] OpenAICompatible,
    [JsonStringEnumMemberName("anthropic")] Anthropic
}

[JsonConverter(typeof(CamelCaseEnumConverter<ThinkingEffort>))]
public enum ThinkingEffort { Off, Low, Medium }

public sealed record ApiProfile
{
    public Guid Id { get; set; } = Guid.NewGuid();
    [JsonPropertyName("presetID")] public string? PresetId { get; set; }
    public string Name { get; set; } = "";
    public ProviderProtocol ProtocolKind { get; set; }
    [JsonPropertyName("baseURL")] public string BaseUrl { get; set; } = "";
    [JsonPropertyName("modelID")] public string ModelId { get; set; } = "";
    public bool RequiresKey { get; set; } = true;
    public int TimeoutSeconds { get; set; } = 45;
    public ThinkingEffort ThinkingEffort { get; set; } = ThinkingEffort.Low;
    public double? Temperature { get; set; }
}

public sealed record ProviderPreset
{
    public string Id { get; set; } = "";
    public string Name { get; set; } = "";
    public ProviderProtocol ProtocolKind { get; set; }
    [JsonPropertyName("baseURL")] public string BaseUrl { get; set; } = "";
    [JsonPropertyName("modelID")] public string ModelId { get; set; } = "";
    public string[] SuggestedModels { get; set; } = [];
    public bool RequiresKey { get; set; }
    public int Version { get; set; }

    public static ProviderPreset[] LoadBundled() =>
        CabyJsonContext.LoadBundled("providers", CabyJsonContext.Default.ProviderPresetArray);

    public ApiProfile CreateProfile() => new()
    {
        PresetId = Id, Name = Name, ProtocolKind = ProtocolKind,
        BaseUrl = BaseUrl, ModelId = ModelId, RequiresKey = RequiresKey
    };
}
