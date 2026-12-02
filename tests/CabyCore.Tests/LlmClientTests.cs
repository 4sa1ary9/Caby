using System.Net;
using System.Text;
using System.Text.Json;
using CabyCore.Domain;
using CabyCore.Models;
using CabyCore.Network;
using Xunit;

namespace CabyCore.Tests;

public sealed class LlmClientTests
{
    private const string Key = "private-test-key";
    private const string OpenAiAnswer = "data: {\"choices\":[{\"delta\":{\"content\":\"OK\"}}]}\n\ndata: [DONE]\n\n";
    private const string AnthropicAnswer = """
        event: content_block_delta
        data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"OK"}}

        event: message_stop
        data: {"type":"message_stop"}
        """;
    private static readonly TeachingPrompt Prompt = PromptBuilder.Build(new PromptInput("print('hi')", [TeachingSection.Overview]));

    [Theory]
    [InlineData(ProviderProtocol.Anthropic, "https://api.anthropic.com/v1", "https://api.anthropic.com/v1/messages")]
    [InlineData(ProviderProtocol.Anthropic, "https://api.anthropic.com/v1/messages/", "https://api.anthropic.com/v1/messages")]
    [InlineData(ProviderProtocol.OpenAICompatible, "https://model.example/v1/chat/completions", "https://model.example/v1/chat/completions")]
    public async Task StreamReusesEndpointSuffixAndTrimsModelAndKey(ProviderProtocol protocol, string baseUrl, string expected)
    {
        var anthropic = protocol == ProviderProtocol.Anthropic;
        var service = Service.With(Response(anthropic ? AnthropicAnswer : OpenAiAnswer));
        using var client = new LlmClient(service);

        await Collect(client, Profile(protocol) with { BaseUrl = baseUrl, ModelId = " model\t" }, $"\t{Key} \r\n");

        var request = Assert.Single(service.Requests);
        Assert.Equal(expected, request.Url);
        if (anthropic)
            Assert.Equal(Key, request.ApiKey);
        else
            Assert.Equal($"Bearer {Key}", request.Authorization);
        using var body = JsonDocument.Parse(request.Body!);
        Assert.Equal("model", body.RootElement.GetProperty("model").GetString());
    }

    [Fact]
    public async Task OpenAiDecodesSplitUtf8AndMultilineSseWithoutReasoning()
    {
        const string events = """
            : heartbeat

            data: {"choices":[{"delta":{"reasoning_content":"hidden one","reasoning":"hidden two"}}]}

            data: {"choices":[
            data: {"delta":{"content":"中文😀"},"finish_reason":null}]}

            data: [DONE]

            """;
        var stream = new FragmentStream(Encoding.UTF8.GetBytes("\uFEFF" + events.ReplaceLineEndings("\r\n")));
        var service = Service.With(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StreamContent(stream) });
        using var client = new LlmClient(service);

        var result = await Collect(client, Profile() with { Temperature = 0.3 }, Key);

        Assert.Equal<LlmEvent>([new LlmEvent.TextDelta("中文😀"), new LlmEvent.Completed()], result);
        var request = Assert.Single(service.Requests);
        Assert.Equal(HttpMethod.Post, request.Method);
        Assert.Equal("https://model.example/v1/chat/completions", request.Url);
        Assert.Equal($"Bearer {Key}", request.Authorization);
        using var body = JsonDocument.Parse(request.Body!);
        Assert.Equal("model", body.RootElement.GetProperty("model").GetString());
        Assert.Equal("low", body.RootElement.GetProperty("reasoning_effort").GetString());
        Assert.Equal(0.3, body.RootElement.GetProperty("temperature").GetDouble());
        Assert.True(body.RootElement.GetProperty("stream").GetBoolean());
        Assert.False(body.RootElement.TryGetProperty("max_tokens", out _));
        Assert.False(body.RootElement.TryGetProperty("max_completion_tokens", out _));
    }

    [Fact]
    public async Task OpenAiStopFinishReasonCompletesWithoutDoneMarker()
    {
        var service = Service.With(Response("data: {\"choices\":[{\"delta\":{\"content\":\"OK\"},\"finish_reason\":\"stop\"}]}\n\n"));
        using var client = new LlmClient(service);

        Assert.Equal<LlmEvent>([new LlmEvent.TextDelta("OK"), new LlmEvent.Completed()], await Collect(client, Profile(), Key));
    }

    [Theory]
    [InlineData(HttpStatusCode.BadRequest, ProviderProtocol.OpenAICompatible)]
    [InlineData(HttpStatusCode.UnprocessableEntity, ProviderProtocol.OpenAICompatible)]
    [InlineData(HttpStatusCode.BadRequest, ProviderProtocol.Anthropic)]
    [InlineData(HttpStatusCode.UnprocessableEntity, ProviderProtocol.Anthropic)]
    public async Task RejectedThinkingParametersRetryOnceBeforeStreaming(HttpStatusCode status, ProviderProtocol protocol)
    {
        var anthropic = protocol == ProviderProtocol.Anthropic;
        var service = Service.With(new HttpResponseMessage(status), Response(anthropic ? AnthropicAnswer : OpenAiAnswer));
        using var client = new LlmClient(service);

        Assert.Equal<LlmEvent>([new LlmEvent.TextDelta("OK"), new LlmEvent.Completed()],
            await Collect(client, Profile(protocol) with { ThinkingEffort = ThinkingEffort.Medium }, Key));

        Assert.Equal(2, service.Requests.Count);
        using var first = JsonDocument.Parse(service.Requests[0].Body!);
        using var second = JsonDocument.Parse(service.Requests[1].Body!);
        if (anthropic)
        {
            Assert.Equal("https://model.example/v1/messages", service.Requests[0].Url);
            Assert.Equal(Key, service.Requests[0].ApiKey);
            Assert.Equal("2023-06-01", service.Requests[0].AnthropicVersion);
            Assert.Equal(16384, first.RootElement.GetProperty("max_tokens").GetInt32());
            Assert.Equal("adaptive", first.RootElement.GetProperty("thinking").GetProperty("type").GetString());
            Assert.Equal("medium", first.RootElement.GetProperty("output_config").GetProperty("effort").GetString());
            Assert.Equal(8192, second.RootElement.GetProperty("max_tokens").GetInt32());
            Assert.False(second.RootElement.TryGetProperty("thinking", out _));
            Assert.False(second.RootElement.TryGetProperty("output_config", out _));
        }
        else
        {
            Assert.Equal("medium", first.RootElement.GetProperty("reasoning_effort").GetString());
            Assert.False(second.RootElement.TryGetProperty("reasoning_effort", out _));
            Assert.False(second.RootElement.TryGetProperty("max_tokens", out _));
            Assert.False(second.RootElement.TryGetProperty("max_completion_tokens", out _));
        }
    }

    [Fact]
    public async Task AnthropicIgnoresThinkingAndRequiresMessageStop()
    {
        const string prefix = """
            data: {"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"hidden"}}

            data: {"type":"content_block_delta","delta":{"type":"signature_delta","signature":"hidden"}}

            data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"visible"}}

            data: {"type":"message_delta","delta":{"stop_reason":"end_turn"}}

            """;
        var service = Service.With(Response(prefix + "\ndata: {\"type\":\"message_stop\"}\n\n"), Response(prefix));
        using var client = new LlmClient(service);
        var profile = Profile(ProviderProtocol.Anthropic);

        Assert.Equal<LlmEvent>([new LlmEvent.TextDelta("visible"), new LlmEvent.Completed()], await Collect(client, profile, Key));
        var output = new List<LlmEvent>();
        var error = await Assert.ThrowsAsync<LlmClientException>(async () =>
        {
            await foreach (var item in client.StreamAsync(profile, Key, Prompt))
                output.Add(item);
        });
        Assert.Equal(LlmErrorKind.Truncated, error.Kind);
        Assert.Equal(new LlmEvent.TextDelta("visible"), Assert.Single(output));
    }

    [Theory]
    [InlineData("data: {\"choices\":[{\"finish_reason\":\"content_filter\"}]}\n\n", LlmErrorKind.ContentFiltered)]
    [InlineData("data: {\"choices\":[{\"finish_reason\":\"length\"}]}\n\n", LlmErrorKind.Truncated)]
    [InlineData("data: {\"choices\":[{\"delta\":{\"content\":\"start\"}}]}\n\n", LlmErrorKind.Truncated)]
    [InlineData("data: nope\n\n", LlmErrorKind.InvalidResponse)]
    [InlineData("no SSE", LlmErrorKind.InvalidResponse)]
    public async Task OpenAiClassifiesStreamFailures(string events, LlmErrorKind expected)
    {
        var service = Service.With(Response(events));
        using var client = new LlmClient(service);
        var error = await Assert.ThrowsAsync<LlmClientException>(() => Collect(client, Profile(), Key));
        Assert.Equal(expected, error.Kind);
        Assert.Single(service.Requests);
    }

    [Theory]
    [InlineData("max_tokens", LlmErrorKind.Truncated)]
    [InlineData("refusal", LlmErrorKind.ContentFiltered)]
    public async Task AnthropicClassifiesStopReasonsBeforeMessageStop(string reason, LlmErrorKind expected)
    {
        var service = Service.With(Response($$$"""
            data: {"type":"message_delta","delta":{"stop_reason":"{{{reason}}}"}}

            data: {"type":"message_stop"}
            """));
        using var client = new LlmClient(service);
        var error = await Assert.ThrowsAsync<LlmClientException>(() => Collect(client, Profile(ProviderProtocol.Anthropic), Key));
        Assert.Equal(expected, error.Kind);
    }

    [Theory]
    [InlineData(HttpStatusCode.Unauthorized, LlmErrorKind.AuthenticationFailed, 1)]
    [InlineData(HttpStatusCode.Forbidden, LlmErrorKind.AuthenticationFailed, 1)]
    [InlineData(HttpStatusCode.TooManyRequests, LlmErrorKind.RateLimited, 1)]
    [InlineData(HttpStatusCode.NotFound, LlmErrorKind.NotFound, 1)]
    [InlineData(HttpStatusCode.ServiceUnavailable, LlmErrorKind.ServiceUnavailable, 1)]
    [InlineData(HttpStatusCode.BadRequest, LlmErrorKind.RequestRejected, 2)]
    [InlineData(HttpStatusCode.UnprocessableEntity, LlmErrorKind.RequestRejected, 2)]
    [InlineData(HttpStatusCode.RequestTimeout, LlmErrorKind.Timeout, 1)]
    [InlineData(HttpStatusCode.Conflict, LlmErrorKind.HttpStatus, 1)]
    public async Task HttpErrorsDoNotExposeCredentials(HttpStatusCode status, LlmErrorKind kind, int attempts)
    {
        var service = new Service((_, _) => Task.FromResult(new HttpResponseMessage(status) { Content = new StringContent(Key) }));
        using var client = new LlmClient(service);
        var error = await Assert.ThrowsAsync<LlmClientException>(() => Collect(client, Profile(), Key));
        Assert.Equal(kind, error.Kind);
        Assert.Equal(status, error.StatusCode);
        Assert.DoesNotContain(Key, error.ToString());
        Assert.Equal(attempts, service.Requests.Count);
    }

    [Theory]
    [InlineData(HttpRequestError.NameResolutionError, LlmErrorKind.ConnectionFailed)]
    [InlineData(HttpRequestError.InvalidResponse, LlmErrorKind.InvalidResponse)]
    [InlineData(HttpRequestError.ResponseEnded, LlmErrorKind.Truncated)]
    public async Task TransportErrorDoesNotExposeInnerExceptionOrCredentials(HttpRequestError failure, LlmErrorKind expected)
    {
        using var http = new HttpClient(new Service((_, _) => Task.FromException<HttpResponseMessage>(new HttpRequestException(failure, Key))));
        using var client = new LlmClient(http);
        var error = await Assert.ThrowsAsync<LlmClientException>(() => Collect(client, Profile(), Key));
        Assert.Equal(expected, error.Kind);
        Assert.DoesNotContain(Key, error.ToString());
    }

    [Fact]
    public async Task RequestValidationAndUnsupportedDiscoveryDoNotContactServer()
    {
        var service = Service.With();
        using var client = new LlmClient(service);
        var profile = Profile(ProviderProtocol.Anthropic);
        Assert.Equal(LlmErrorKind.MissingKey, (await Assert.ThrowsAsync<LlmClientException>(() => Collect(client, profile, null))).Kind);
        Assert.Equal(LlmErrorKind.MissingModel, (await Assert.ThrowsAsync<LlmClientException>(() => Collect(client, profile with { ModelId = "" }, Key))).Kind);
        Assert.Equal(LlmErrorKind.InvalidUrl, (await Assert.ThrowsAsync<LlmClientException>(() => Collect(client, profile with { BaseUrl = "http:///v1" }, Key))).Kind);
        Assert.Equal(LlmErrorKind.InvalidUrl, (await Assert.ThrowsAsync<LlmClientException>(() => Collect(client, profile with { BaseUrl = "http://bad host/v1" }, Key))).Kind);
        Assert.Equal(LlmErrorKind.InvalidUrl, (await Assert.ThrowsAsync<LlmClientException>(() => Collect(client, profile with { BaseUrl = "ftp://model.example/v1" }, Key))).Kind);
        Assert.Equal(LlmErrorKind.InvalidParameters, (await Assert.ThrowsAsync<LlmClientException>(() => Collect(client, profile, "invalid key"))).Kind);
        Assert.Equal(LlmErrorKind.InvalidParameters, (await Assert.ThrowsAsync<LlmClientException>(() => Collect(client, profile with { TimeoutSeconds = 0 }, Key))).Kind);
        Assert.Equal(LlmErrorKind.UnsupportedModelDiscovery, (await Assert.ThrowsAsync<LlmClientException>(() => client.GetAvailableModelsAsync(profile, Key))).Kind);
        Assert.Empty(service.Requests);
    }

    [Theory]
    [InlineData("http://localhost:11434/v1")]
    [InlineData("http://127.0.0.1:11434/v1")]
    [InlineData("http://192.168.1.10:11434/v1")]
    [InlineData("http://[::1]:11434/v1")]
    public async Task LocalProfilesCanDiscoverModelsAndStreamWithoutKey(string baseUrl)
    {
        var service = Service.With(Response("""{"data":[{"id":"one"},{"id":"one"},{"id":"two"},{"id":" "}]}"""), Response(OpenAiAnswer));
        using var client = new LlmClient(service);
        var profile = Profile() with { BaseUrl = baseUrl, RequiresKey = false, ModelId = "" };

        Assert.Equal<string>(["one", "two"], await client.GetAvailableModelsAsync(profile, null));
        Assert.IsType<LlmEvent.Completed>((await Collect(client, profile with { ModelId = "one" }, null))[^1]);
        Assert.Equal(HttpMethod.Get, service.Requests[0].Method);
        Assert.Equal(baseUrl + "/models", service.Requests[0].Url);
        Assert.Equal(baseUrl + "/chat/completions", service.Requests[1].Url);
        Assert.All(service.Requests, request => Assert.Null(request.Authorization));
    }

    [Theory]
    [InlineData("/chat/completions")]
    [InlineData("/models/")]
    [InlineData("/models/chat/completions")]
    public async Task ModelDiscoveryUsesModelsEndpointAndTrimsKey(string suffix)
    {
        const string baseUrl = "https://model.example/v1";
        var service = Service.With(Response("""{"data":[]}"""));
        using var client = new LlmClient(service);

        await client.GetAvailableModelsAsync(Profile() with { BaseUrl = baseUrl + suffix }, $" {Key}\t");

        var request = Assert.Single(service.Requests);
        Assert.Equal(baseUrl + "/models", request.Url);
        Assert.Equal($"Bearer {Key}", request.Authorization);
    }

    [Fact]
    public async Task ProbeUsesOnlyFixedPromptsAndAnthropicLimitSurvivesRetry()
    {
        var service = Service.With(new HttpResponseMessage(HttpStatusCode.BadRequest), Response(AnthropicAnswer),
            Response("data: {\"choices\":[{\"delta\":{\"content\":\" \"}}]}\n\ndata: [DONE]\n\n"));
        using var client = new LlmClient(service);
        await client.TestConnectionAsync(Profile(ProviderProtocol.Anthropic) with { Temperature = 0.5 }, Key);
        var error = await Assert.ThrowsAsync<LlmClientException>(() => client.TestConnectionAsync(Profile() with { Temperature = 0.5 }, Key));
        Assert.Equal(LlmErrorKind.InvalidResponse, error.Kind);
        using var first = JsonDocument.Parse(service.Requests[0].Body!);
        using var second = JsonDocument.Parse(service.Requests[1].Body!);
        using var openAi = JsonDocument.Parse(service.Requests[2].Body!);
        Assert.Equal("Reply with only the word OK.", first.RootElement.GetProperty("system").GetString());
        Assert.Equal("Caby connectivity check.", first.RootElement.GetProperty("messages")[0].GetProperty("content").GetString());
        Assert.Equal("disabled", first.RootElement.GetProperty("thinking").GetProperty("type").GetString());
        Assert.Equal(1024, first.RootElement.GetProperty("max_tokens").GetInt32());
        Assert.Equal(1024, second.RootElement.GetProperty("max_tokens").GetInt32());
        Assert.False(second.RootElement.TryGetProperty("thinking", out _));
        Assert.Equal("none", openAi.RootElement.GetProperty("reasoning_effort").GetString());
        Assert.False(first.RootElement.TryGetProperty("temperature", out _));
        Assert.False(second.RootElement.TryGetProperty("temperature", out _));
        Assert.False(openAi.RootElement.TryGetProperty("temperature", out _));
    }

    [Fact]
    public async Task CancellationInterruptsBodyReadAfterImmediateTextEvent()
    {
        using var ct = new CancellationTokenSource();
        var body = new WaitingStream(Encoding.UTF8.GetBytes("data: {\"choices\":[{\"delta\":{\"content\":\"OK\"}}]}\n\n"));
        using var client = new LlmClient(Service.With(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StreamContent(body) }));
        await using var events = client.StreamAsync(Profile(), Key, Prompt, ct.Token).GetAsyncEnumerator();
        Assert.True(await events.MoveNextAsync());
        Assert.Equal(new LlmEvent.TextDelta("OK"), events.Current);
        var pending = events.MoveNextAsync().AsTask();
        await body.Waiting.Task.WaitAsync(TimeSpan.FromSeconds(5));

        ct.Cancel();

        var error = await Assert.ThrowsAnyAsync<OperationCanceledException>(() => pending);
        Assert.Equal(ct.Token, error.CancellationToken);
        Assert.True(body.Disposed);
    }

    [Fact]
    public async Task OutputLimitPreservesCompleteCharactersWithinVisibleUtf8Budget()
    {
        var prefix = new string('中', StructuredStreamParser.DefaultMaximumOutputBytes / 3 - 1) + "x";
        var service = Service.With(Response($$$"""
            data: {"choices":[{"delta":{"content":"{{{prefix}}}😀"}}]}

            data: [DONE]
            """));
        using var client = new LlmClient(service);
        var output = new List<LlmEvent>();
        var error = await Assert.ThrowsAsync<LlmClientException>(async () =>
        {
            await foreach (var item in client.StreamAsync(Profile(), Key, Prompt))
                output.Add(item);
        });
        Assert.Equal(LlmErrorKind.ResponseTooLarge, error.Kind);
        Assert.Equal(new LlmEvent.TextDelta(prefix), Assert.Single(output));
    }

    private static ApiProfile Profile(ProviderProtocol protocol = ProviderProtocol.OpenAICompatible) => new()
    {
        BaseUrl = protocol == ProviderProtocol.Anthropic ? "https://model.example" : "https://model.example/v1/",
        ProtocolKind = protocol,
        ModelId = "model"
    };

    private static async Task<List<LlmEvent>> Collect(LlmClient client, ApiProfile profile, string? key)
    {
        var result = new List<LlmEvent>();
        await foreach (var item in client.StreamAsync(profile, key, Prompt))
            result.Add(item);
        return result;
    }

    private static HttpResponseMessage Response(string events) =>
        new(HttpStatusCode.OK) { Content = new StringContent(events, Encoding.UTF8, "text/event-stream") };

    private sealed record Request(HttpMethod Method, string Url, string? Authorization, string? ApiKey, string? AnthropicVersion, string? Body);

    private sealed class Service(Func<int, CancellationToken, Task<HttpResponseMessage>> reply) : HttpMessageHandler
    {
        public List<Request> Requests { get; } = [];

        public static Service With(params HttpResponseMessage[] responses) => new((index, _) => Task.FromResult(responses[index]));

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            Requests.Add(new Request(request.Method, request.RequestUri!.AbsoluteUri, request.Headers.Authorization?.ToString(),
                Header("x-api-key"), Header("anthropic-version"),
                request.Content is null ? null : await request.Content.ReadAsStringAsync(ct)));
            return await reply(Requests.Count - 1, ct);

            string? Header(string name) => request.Headers.TryGetValues(name, out var values) ? values.Single() : null;
        }
    }

    private sealed class FragmentStream(byte[] bytes) : MemoryStream(bytes)
    {
        public override ValueTask<int> ReadAsync(Memory<byte> buffer, CancellationToken cancellationToken = default) =>
            base.ReadAsync(buffer[..Math.Min(buffer.Length, 2)], cancellationToken);
    }

    private sealed class WaitingStream(byte[] bytes) : MemoryStream(bytes)
    {
        public TaskCompletionSource Waiting { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public bool Disposed { get; private set; }

        public override ValueTask<int> ReadAsync(Memory<byte> buffer, CancellationToken cancellationToken = default) =>
            Position < Length ? base.ReadAsync(buffer, cancellationToken) : new ValueTask<int>(WaitAsync(cancellationToken));

        protected override void Dispose(bool disposing)
        {
            Disposed = true;
            base.Dispose(disposing);
        }

        private async Task<int> WaitAsync(CancellationToken ct)
        {
            Waiting.SetResult();
            await Task.Delay(Timeout.InfiniteTimeSpan, ct);
            return 0;
        }
    }
}
