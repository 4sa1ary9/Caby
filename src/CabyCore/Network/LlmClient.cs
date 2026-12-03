using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Runtime.CompilerServices;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.Json.Serialization.Metadata;
using CabyCore.Domain;
using CabyCore.Models;

namespace CabyCore.Network;

public abstract record LlmEvent
{
    private LlmEvent() { }

    public sealed record TextDelta(string Text) : LlmEvent;
    public sealed record Completed : LlmEvent;
}

public enum LlmErrorKind
{
    MissingKey, MissingModel, InvalidUrl, InvalidParameters, UnsupportedModelDiscovery,
    AuthenticationFailed, RateLimited, NotFound, ServiceUnavailable, RequestRejected,
    ContentFiltered, Timeout, ConnectionFailed, HttpStatus, InvalidResponse, Truncated, ResponseTooLarge
}

public sealed class LlmClientException(LlmErrorKind kind, HttpStatusCode? statusCode = null) : Exception(kind switch
{
    LlmErrorKind.MissingKey => "请先填写当前服务的 API Key。",
    LlmErrorKind.MissingModel => "请先选择或填写模型。",
    LlmErrorKind.InvalidUrl => "服务地址无效，请使用有效的 HTTP 或 HTTPS 地址。",
    LlmErrorKind.InvalidParameters => "请求参数无效，请检查当前服务配置。",
    LlmErrorKind.UnsupportedModelDiscovery => "当前协议不支持自动获取模型列表，请手动填写模型。",
    LlmErrorKind.AuthenticationFailed => "服务认证失败，请检查 API Key 和模型访问权限。",
    LlmErrorKind.RateLimited => "服务请求过于频繁，请稍后重试。",
    LlmErrorKind.NotFound => "服务找不到请求的接口或模型，请检查服务地址和模型名称。",
    LlmErrorKind.ServiceUnavailable => "模型服务暂时不可用，请稍后重试。",
    LlmErrorKind.RequestRejected => "服务拒绝了请求，请检查模型和请求参数。",
    LlmErrorKind.ContentFiltered => "服务过滤了模型的回答。",
    LlmErrorKind.Timeout => "等待模型响应超时，请重试。",
    LlmErrorKind.ConnectionFailed => "无法连接模型服务，请检查网络和服务地址。",
    LlmErrorKind.HttpStatus => $"服务返回意外的 HTTP 状态码（{(int?)statusCode}）。",
    LlmErrorKind.InvalidResponse => "模型服务返回了无法读取的响应。",
    LlmErrorKind.Truncated => "模型回答在完成前中断。",
    LlmErrorKind.ResponseTooLarge => "模型回答超过大小限制。",
    _ => "模型请求失败。"
})
{
    public LlmErrorKind Kind { get; } = kind;
    public HttpStatusCode? StatusCode { get; } = statusCode;
}

public sealed class LlmClient : IDisposable
{
    private const int MaximumEnvelopeSize = 8 * StructuredStreamParser.DefaultMaximumOutputBytes;
    private static readonly UTF8Encoding StrictUtf8 = new(encoderShouldEmitUTF8Identifier: false, throwOnInvalidBytes: true);
    private readonly HttpClient _http;
    private readonly bool _ownsHttp;

    public LlmClient() : this(new HttpClientHandler { AllowAutoRedirect = false }) { }

    public LlmClient(HttpMessageHandler handler) : this(new HttpClient(handler) { Timeout = Timeout.InfiniteTimeSpan })
    {
        _ownsHttp = true;
    }

    public LlmClient(HttpClient http) => _http = http;

    public void Dispose()
    {
        if (_ownsHttp)
            _http.Dispose();
    }

    public IAsyncEnumerable<LlmEvent> StreamAsync(ApiProfile profile, string? apiKey, TeachingPrompt prompt,
        CancellationToken ct = default) => StreamAsync(profile, apiKey, prompt.System, prompt.User, probe: false, ct);

    public async Task TestConnectionAsync(ApiProfile profile, string? apiKey, CancellationToken ct = default)
    {
        var hasText = false;
        var probe = profile with { ThinkingEffort = ThinkingEffort.Off, Temperature = null };
        await foreach (var item in StreamAsync(probe, apiKey, "Reply with only the word OK.", "Caby connectivity check.",
            probe: true, ct).ConfigureAwait(false))
        {
            if (item is LlmEvent.TextDelta delta && !string.IsNullOrWhiteSpace(delta.Text))
                hasText = true;
        }
        if (!hasText)
            throw new LlmClientException(LlmErrorKind.InvalidResponse);
    }

    public async Task<string[]> GetAvailableModelsAsync(ApiProfile profile, string? apiKey, CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
        if (profile.ProtocolKind == ProviderProtocol.Anthropic)
            throw new LlmClientException(LlmErrorKind.UnsupportedModelDiscovery);
        apiKey = apiKey?.Trim();
        var uri = Endpoint(profile, apiKey, discovery: true);
        using var deadline = RequestDeadline(profile, ct);
        using var request = CreateRequest(profile, apiKey, HttpMethod.Get, uri, "application/json");
        using var response = await SendAsync(request, deadline.Token, ct).ConfigureAwait(false);
        EnsureSuccess(response);
        using var stream = await ReceiveAsync(response.Content.ReadAsStreamAsync, deadline.Token, ct).ConfigureAwait(false);
        using var buffer = new MemoryStream();
        var bytes = new byte[4096];
        while (true)
        {
            var count = await ReceiveAsync(token => stream.ReadAsync(bytes.AsMemory(), token).AsTask(), deadline.Token, ct)
                .ConfigureAwait(false);
            if (count == 0)
                break;
            if (buffer.Length + count > MaximumEnvelopeSize)
                throw new LlmClientException(LlmErrorKind.ResponseTooLarge);
            buffer.Write(bytes, 0, count);
        }
        CheckCancellation(deadline.Token, ct);
        var models = ReadJson(buffer.GetBuffer().AsSpan(0, (int)buffer.Length), CabyJsonContext.Default.OpenAiModelList);
        if (models.Data is null)
            throw new LlmClientException(LlmErrorKind.InvalidResponse);
        return models.Data.Select(model => model?.Id).OfType<string>().Where(id => !string.IsNullOrWhiteSpace(id))
            .Distinct(StringComparer.Ordinal).ToArray();
    }

    private async IAsyncEnumerable<LlmEvent> StreamAsync(ApiProfile profile, string? apiKey, string system, string user,
        bool probe, [EnumeratorCancellation] CancellationToken ct)
    {
        ct.ThrowIfCancellationRequested();
        var options = profile with { ModelId = profile.ModelId?.Trim() ?? "" };
        apiKey = apiKey?.Trim();
        var uri = Endpoint(options, apiKey, discovery: false);
        using var deadline = RequestDeadline(options, ct);
        using var response = await OpenStreamAsync(options, apiKey, uri, system, user, probe, deadline.Token, ct)
            .ConfigureAwait(false);
        using var stream = await ReceiveAsync(response.Content.ReadAsStreamAsync, deadline.Token, ct).ConfigureAwait(false);
        var bytes = 0;
        var hasEvent = false;
        await foreach (var payload in ReadEventsAsync(stream, deadline.Token, ct).ConfigureAwait(false))
        {
            CheckCancellation(deadline.Token, ct);
            if (string.IsNullOrWhiteSpace(payload))
                continue;
            hasEvent = true;
            var item = options.ProtocolKind == ProviderProtocol.Anthropic ? ReadAnthropic(payload) : ReadOpenAi(payload);
            if (item.Text is { Length: > 0 } text)
            {
                var textBytes = Encoding.UTF8.GetByteCount(text);
                var remainingBytes = StructuredStreamParser.DefaultMaximumOutputBytes - bytes;
                if (textBytes > remainingBytes)
                {
                    var prefix = FittingPrefix(text, remainingBytes);
                    if (prefix.Length > 0)
                        yield return new LlmEvent.TextDelta(prefix);
                    CheckCancellation(deadline.Token, ct);
                    throw new LlmClientException(LlmErrorKind.ResponseTooLarge);
                }
                bytes += textBytes;
                yield return new LlmEvent.TextDelta(text);
            }
            CheckCancellation(deadline.Token, ct);
            if (item.Error is { } error)
                throw new LlmClientException(error);
            if (item.Completed)
            {
                yield return new LlmEvent.Completed();
                yield break;
            }
        }
        CheckCancellation(deadline.Token, ct);
        throw new LlmClientException(hasEvent ? LlmErrorKind.Truncated : LlmErrorKind.InvalidResponse);
    }

    private static string FittingPrefix(string text, int remainingBytes)
    {
        var length = 0;
        foreach (var rune in text.EnumerateRunes())
        {
            if (rune.Utf8SequenceLength > remainingBytes)
                break;
            remainingBytes -= rune.Utf8SequenceLength;
            length += rune.Utf16SequenceLength;
        }
        return text[..length];
    }

    private async Task<HttpResponseMessage> OpenStreamAsync(ApiProfile profile, string? apiKey, Uri uri, string system,
        string user, bool probe, CancellationToken deadline, CancellationToken ct)
    {
        for (var attempt = 0; ; attempt++)
        {
            using var request = CreateRequest(profile, apiKey, HttpMethod.Post, uri, "text/event-stream");
            request.Content = CreateBody(profile, system, user, probe, compatible: attempt > 0);
            var response = await SendAsync(request, deadline, ct).ConfigureAwait(false);
            if (response.IsSuccessStatusCode)
                return response;
            using (response)
            {
                if (attempt != 0 || response.StatusCode is not (HttpStatusCode.BadRequest or HttpStatusCode.UnprocessableEntity))
                    EnsureSuccess(response);
            }
        }
    }

    private static HttpContent CreateBody(ApiProfile profile, string system, string user, bool probe, bool compatible)
    {
        var effort = profile.ThinkingEffort switch
        {
            ThinkingEffort.Off => "none",
            ThinkingEffort.Low => "low",
            ThinkingEffort.Medium => "medium",
            _ => throw new LlmClientException(LlmErrorKind.InvalidParameters)
        };
        var message = new LlmMessage("user", user);
        if (profile.ProtocolKind == ProviderProtocol.OpenAICompatible)
        {
            return JsonContent.Create(new OpenAiChatRequest(profile.ModelId, true, [new("system", system), message],
                profile.Temperature, compatible ? null : effort), CabyJsonContext.Default.OpenAiChatRequest);
        }
        var enabled = profile.ThinkingEffort != ThinkingEffort.Off;
        return JsonContent.Create(new AnthropicMessagesRequest(profile.ModelId, true, [message], system,
            profile.Temperature, probe ? 1024 : compatible ? 8192 : 16384,
            compatible ? null : new(enabled ? "adaptive" : "disabled"),
            compatible || !enabled ? null : new(effort)), CabyJsonContext.Default.AnthropicMessagesRequest);
    }

    public static void ValidateProfile(ApiProfile profile) => _ = ProfileUri(profile, discovery: false);

    private static Uri Endpoint(ApiProfile profile, string? apiKey, bool discovery)
    {
        if (profile.RequiresKey && string.IsNullOrWhiteSpace(apiKey))
            throw new LlmClientException(LlmErrorKind.MissingKey);
        if (!string.IsNullOrWhiteSpace(apiKey) && apiKey.Any(character => character is <= ' ' or > '~'))
            throw new LlmClientException(LlmErrorKind.InvalidParameters);
        var uri = ProfileUri(profile, discovery);

        const string chat = "/chat/completions";
        const string models = "/models";
        const string messages = "/v1/messages";
        var path = uri.AbsolutePath.TrimEnd('/');
        if (discovery)
        {
            if (path.EndsWith(chat, StringComparison.Ordinal))
                path = path[..^chat.Length];
            if (!path.EndsWith(models, StringComparison.Ordinal))
                path += models;
        }
        else if (profile.ProtocolKind == ProviderProtocol.Anthropic)
        {
            if (!path.EndsWith(messages, StringComparison.Ordinal))
                path += path.EndsWith("/v1", StringComparison.Ordinal) ? "/messages" : messages;
        }
        else if (!path.EndsWith(chat, StringComparison.Ordinal))
        {
            path += chat;
        }
        return new Uri(uri.GetLeftPart(UriPartial.Authority) + path);
    }

    private static Uri ProfileUri(ApiProfile profile, bool discovery)
    {
        if (!discovery && string.IsNullOrWhiteSpace(profile.ModelId))
            throw new LlmClientException(LlmErrorKind.MissingModel);
        if (!Enum.IsDefined(profile.ProtocolKind))
            throw new LlmClientException(LlmErrorKind.InvalidParameters);
        var maximumTemperature = profile.ProtocolKind == ProviderProtocol.Anthropic ? 1 : 2;
        if (!discovery && profile.Temperature is { } temperature &&
            (!double.IsFinite(temperature) || temperature < 0 || temperature > maximumTemperature))
            throw new LlmClientException(LlmErrorKind.InvalidParameters);

        if (!Uri.TryCreate(profile.BaseUrl?.Trim(), UriKind.Absolute, out var uri) ||
            (uri.Scheme != Uri.UriSchemeHttp && uri.Scheme != Uri.UriSchemeHttps) || string.IsNullOrEmpty(uri.Host) ||
            uri.HostNameType is not (UriHostNameType.Dns or UriHostNameType.IPv4 or UriHostNameType.IPv6) ||
            uri.UserInfo.Length != 0 || uri.Query.Length != 0 || uri.Fragment.Length != 0)
            throw new LlmClientException(LlmErrorKind.InvalidUrl);
        return uri;
    }

    private static HttpRequestMessage CreateRequest(ApiProfile profile, string? apiKey, HttpMethod method, Uri uri, string accept)
    {
        var request = new HttpRequestMessage(method, uri);
        request.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue(accept));
        if (profile.ProtocolKind == ProviderProtocol.Anthropic)
        {
            request.Headers.Add("anthropic-version", "2023-06-01");
            if (!string.IsNullOrWhiteSpace(apiKey))
                request.Headers.Add("x-api-key", apiKey);
        }
        else if (!string.IsNullOrWhiteSpace(apiKey))
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", apiKey);
        return request;
    }

    private Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken deadline, CancellationToken ct) =>
        ReceiveAsync(token => _http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, token), deadline, ct);

    private static CancellationTokenSource RequestDeadline(ApiProfile profile, CancellationToken ct)
    {
        if (profile.TimeoutSeconds is <= 0 or > 4_294_967)
            throw new LlmClientException(LlmErrorKind.InvalidParameters);
        var deadline = CancellationTokenSource.CreateLinkedTokenSource(ct);
        deadline.CancelAfter(TimeSpan.FromSeconds(profile.TimeoutSeconds));
        return deadline;
    }

    private static void CheckCancellation(CancellationToken deadline, CancellationToken ct)
    {
        ct.ThrowIfCancellationRequested();
        if (deadline.IsCancellationRequested)
            throw new LlmClientException(LlmErrorKind.Timeout);
    }

    private static async Task<T> ReceiveAsync<T>(Func<CancellationToken, Task<T>> receive, CancellationToken deadline,
        CancellationToken ct)
    {
        CheckCancellation(deadline, ct);
        try
        {
            return await receive(deadline).ConfigureAwait(false);
        }
        catch (OperationCanceledException)
        {
            ct.ThrowIfCancellationRequested();
            throw new LlmClientException(LlmErrorKind.Timeout);
        }
        catch (Exception exception) when (exception is HttpRequestException or IOException)
        {
            CheckCancellation(deadline, ct);
            var error = exception switch
            {
                HttpIOException streamError => streamError.HttpRequestError,
                HttpRequestException requestError => requestError.HttpRequestError,
                _ => HttpRequestError.Unknown
            };
            throw new LlmClientException(error switch
            {
                HttpRequestError.ResponseEnded => LlmErrorKind.Truncated,
                HttpRequestError.InvalidResponse or HttpRequestError.HttpProtocolError => LlmErrorKind.InvalidResponse,
                _ => LlmErrorKind.ConnectionFailed
            });
        }
    }

    private static void EnsureSuccess(HttpResponseMessage response)
    {
        if (response.IsSuccessStatusCode)
            return;
        throw new LlmClientException(response.StatusCode switch
        {
            HttpStatusCode.Unauthorized or HttpStatusCode.Forbidden => LlmErrorKind.AuthenticationFailed,
            HttpStatusCode.TooManyRequests => LlmErrorKind.RateLimited,
            HttpStatusCode.NotFound => LlmErrorKind.NotFound,
            HttpStatusCode.RequestTimeout => LlmErrorKind.Timeout,
            HttpStatusCode.BadRequest or HttpStatusCode.UnprocessableEntity => LlmErrorKind.RequestRejected,
            >= HttpStatusCode.InternalServerError and < (HttpStatusCode)600 => LlmErrorKind.ServiceUnavailable,
            _ => LlmErrorKind.HttpStatus
        }, response.StatusCode);
    }

    private static async IAsyncEnumerable<string> ReadEventsAsync(Stream stream, CancellationToken deadline,
        [EnumeratorCancellation] CancellationToken ct)
    {
        var bytes = new byte[4096];
        var characters = new char[bytes.Length + 1];
        var decoder = StrictUtf8.GetDecoder();
        var line = new StringBuilder();
        var data = new StringBuilder();
        var skipLineFeed = false;
        var firstCharacter = true;
        while (true)
        {
            var read = await ReceiveAsync(token => stream.ReadAsync(bytes.AsMemory(), token).AsTask(), deadline, ct)
                .ConfigureAwait(false);
            int count;
            try
            {
                count = decoder.GetChars(bytes.AsSpan(0, read), characters, flush: read == 0);
            }
            catch (DecoderFallbackException)
            {
                throw new LlmClientException(read == 0 ? LlmErrorKind.Truncated : LlmErrorKind.InvalidResponse);
            }
            if (read == 0)
                break;
            for (var index = 0; index < count; index++)
            {
                var character = characters[index];
                if (firstCharacter)
                {
                    firstCharacter = false;
                    if (character == '\uFEFF')
                        continue;
                }
                if (skipLineFeed && character == '\n')
                {
                    skipLineFeed = false;
                    continue;
                }
                skipLineFeed = character == '\r';
                if (character is not ('\r' or '\n'))
                {
                    if (line.Length == MaximumEnvelopeSize)
                        throw new LlmClientException(LlmErrorKind.ResponseTooLarge);
                    line.Append(character);
                }
                else if (line.Length != 0)
                {
                    AppendData(line.ToString(), data);
                    line.Clear();
                }
                else if (data.Length != 0)
                {
                    var payload = data.ToString(0, data.Length - 1);
                    data.Clear();
                    yield return payload;
                }
            }
        }
        AppendData(line.ToString(), data);
        if (data.Length != 0)
            yield return data.ToString(0, data.Length - 1);
    }

    private static void AppendData(string line, StringBuilder data)
    {
        if (!line.StartsWith("data:", StringComparison.Ordinal) && line != "data")
            return;
        var value = line.AsSpan(Math.Min(5, line.Length));
        if (!value.IsEmpty && value[0] == ' ')
            value = value[1..];
        if (data.Length + value.Length >= MaximumEnvelopeSize)
            throw new LlmClientException(LlmErrorKind.ResponseTooLarge);
        data.Append(value).Append('\n');
    }

    private static T ReadJson<T>(ReadOnlySpan<byte> json, JsonTypeInfo<T> type)
    {
        try
        {
            return JsonSerializer.Deserialize(json, type) ?? throw new LlmClientException(LlmErrorKind.InvalidResponse);
        }
        catch (JsonException)
        {
            throw new LlmClientException(LlmErrorKind.InvalidResponse);
        }
    }

    private static (string? Text, bool Completed, LlmErrorKind? Error) ReadOpenAi(string payload)
    {
        if (payload.Trim() == "[DONE]")
            return (null, true, null);
        var item = ReadJson(Encoding.UTF8.GetBytes(payload), CabyJsonContext.Default.OpenAiStreamChunk);
        if (item.Error.ValueKind == JsonValueKind.Object)
            return (null, false, ReadProviderError(item.Error));
        if (item.Choices is null)
            return (null, false, LlmErrorKind.InvalidResponse);
        var choice = item.Choices.FirstOrDefault();
        return choice?.FinishReason switch
        {
            null => (choice?.Delta?.Content, false, null),
            "stop" => (choice.Delta?.Content, true, null),
            "length" => (choice.Delta?.Content, false, LlmErrorKind.Truncated),
            "content_filter" => (null, false, LlmErrorKind.ContentFiltered),
            _ => (null, false, LlmErrorKind.InvalidResponse)
        };
    }

    private static (string? Text, bool Completed, LlmErrorKind? Error) ReadAnthropic(string payload)
    {
        var item = ReadJson(Encoding.UTF8.GetBytes(payload), CabyJsonContext.Default.AnthropicStreamEvent);
        return item.Type switch
        {
            "content_block_delta" when item.Delta?.Type == "text_delta" => (item.Delta.Text, false, null),
            "message_delta" when item.Delta?.StopReason == "max_tokens" => (null, false, LlmErrorKind.Truncated),
            "message_delta" when item.Delta?.StopReason == "refusal" => (null, false, LlmErrorKind.ContentFiltered),
            "message_delta" when item.Delta?.StopReason is "tool_use" or "pause_turn" => (null, false, LlmErrorKind.InvalidResponse),
            "message_stop" => (null, true, null),
            "error" => (null, false, ReadProviderError(item.Error)),
            null or "" => (null, false, LlmErrorKind.InvalidResponse),
            _ => (null, false, null)
        };
    }

    private static LlmErrorKind ReadProviderError(JsonElement error)
    {
        var code = StringProperty(error, "code") ?? StringProperty(error, "type");
        return code switch
        {
            "content_filter" or "content_policy_violation" => LlmErrorKind.ContentFiltered,
            "invalid_api_key" or "authentication_error" or "permission_error" => LlmErrorKind.AuthenticationFailed,
            "rate_limit_exceeded" or "rate_limit_error" => LlmErrorKind.RateLimited,
            "model_not_found" or "not_found_error" => LlmErrorKind.NotFound,
            "server_error" or "api_error" or "overloaded_error" => LlmErrorKind.ServiceUnavailable,
            "invalid_request_error" => LlmErrorKind.RequestRejected,
            _ => LlmErrorKind.InvalidResponse
        };
    }

    private static string? StringProperty(JsonElement value, string name) =>
        value.ValueKind == JsonValueKind.Object && value.TryGetProperty(name, out var property) &&
        property.ValueKind == JsonValueKind.String ? property.GetString() : null;
}

internal sealed record LlmMessage(string Role, string Content);
internal sealed record OpenAiChatRequest(string Model, bool Stream, LlmMessage[] Messages, double? Temperature,
    [property: JsonPropertyName("reasoning_effort")] string? ReasoningEffort);
internal sealed record AnthropicMessagesRequest(string Model, bool Stream, LlmMessage[] Messages, string System,
    double? Temperature, [property: JsonPropertyName("max_tokens")] int MaxTokens, AnthropicThinking? Thinking,
    [property: JsonPropertyName("output_config")] AnthropicOutputConfig? OutputConfig);
internal sealed record AnthropicThinking(string Type);
internal sealed record AnthropicOutputConfig(string Effort);
internal sealed record OpenAiModelList(OpenAiModel?[]? Data);
internal sealed record OpenAiModel(string? Id);
internal sealed record OpenAiStreamChunk(OpenAiChoice?[]? Choices, JsonElement Error);
internal sealed record OpenAiChoice(OpenAiDelta? Delta, [property: JsonPropertyName("finish_reason")] string? FinishReason);
internal sealed record OpenAiDelta(string? Content);
internal sealed record AnthropicStreamEvent(string? Type, AnthropicDelta? Delta, JsonElement Error);
internal sealed record AnthropicDelta(string? Type, string? Text, [property: JsonPropertyName("stop_reason")] string? StopReason);
