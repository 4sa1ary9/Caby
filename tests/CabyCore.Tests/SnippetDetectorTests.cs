using CabyCore.Domain;
using Xunit;

namespace CabyCore.Tests;

public sealed class SnippetDetectorTests
{
    [Theory]
    [InlineData("result = [x * 2 for x in data]", SnippetLanguage.Python, "python")]
    [InlineData("#include <stdio.h>\nint main(void) { return 0; }", SnippetLanguage.C, "c-cpp")]
    [InlineData("std::vector<int> values{1, 2, 3};", SnippetLanguage.Cpp, "c-cpp")]
    [InlineData("public static void main(String[] args) { System.out.println(1); }", SnippetLanguage.Java, "java")]
    [InlineData("func double(x int) int { return x * 2 }", SnippetLanguage.Go, "go")]
    [InlineData("fn main() { println!(\"hi\"); }", SnippetLanguage.Rust, "rust")]
    [InlineData("type Pair<T> = [T, T];", SnippetLanguage.TypeScript, "typescript")]
    [InlineData("const double = x => x * 2;", SnippetLanguage.JavaScript, "javascript")]
    [InlineData("lsof -i :8080\r\nawk '{print $1}' ports.txt", SnippetLanguage.Shell, "shell")]
    [InlineData("$ git rebase -i HEAD~3", SnippetLanguage.Git, "git")]
    [InlineData("{\"ready\": true}", SnippetLanguage.Json, "general")]
    [InlineData("func load() async throws -> String {}", SnippetLanguage.Swift, "general")]
    [InlineData("fun main() = println(1)", SnippetLanguage.Kotlin, "general")]
    [InlineData("select album_id\nfrom albums;", SnippetLanguage.Sql, "general")]
    [InlineData("local function run() end", SnippetLanguage.Lua, "general")]
    [InlineData("计算两次并返回结果", SnippetLanguage.Unknown, "general")]
    public void DetectsLanguageAndTrackWithoutMetadata(string source, SnippetLanguage expected, string expectedTrack)
    {
        var result = SnippetDetector.Detect(source);

        Assert.Equal(expected, result.Language);
        Assert.Equal(expectedTrack, result.TrackId);
    }

    [Theory]
    [InlineData("total += 1", ".PY", null, SnippetLanguage.Python, SnippetConfidence.Medium)]
    [InlineData("#!/usr/bin/env python3\r\nrun()", "sh", null, SnippetLanguage.Python, SnippetConfidence.High)]
    [InlineData("#!/usr/bin/env zsh\nwhich swift", "py", null, SnippetLanguage.Shell, SnippetConfidence.High)]
    [InlineData("#!/usr/bin/env -S python3.12 -u\nrun()", null, null, SnippetLanguage.Python, SnippetConfidence.High)]
    [InlineData("#!/bin/bash -lc python\necho hi", null, null, SnippetLanguage.Shell, SnippetConfidence.High)]
    [InlineData("const x = 1;", "tsx", null, SnippetLanguage.TypeScript, SnippetConfidence.Medium)]
    [InlineData("total += 1", null, "C++", SnippetLanguage.Cpp, SnippetConfidence.High)]
    [InlineData("git status", "py", null, SnippetLanguage.Git, SnippetConfidence.Medium)]
    [InlineData("fn main() {}", "c", null, SnippetLanguage.Rust, SnippetConfidence.Medium)]
    [InlineData("func start() {}", "swift", null, SnippetLanguage.Swift, SnippetConfidence.Medium)]
    [InlineData("{\"items\": [1, 2]}", "py", null, SnippetLanguage.Python, SnippetConfidence.Medium)]
    [InlineData("echo ready\ngit status", null, null, SnippetLanguage.Shell, SnippetConfidence.Medium)]
    [InlineData("foo(bar)", null, null, SnippetLanguage.Unknown, SnippetConfidence.Low)]
    public void ResolvesFileHintsAgainstStrongSignals(
        string source, string? extension, string? hint, SnippetLanguage expected, SnippetConfidence confidence)
    {
        var result = SnippetDetector.Detect(source, extension, hint);

        Assert.Equal(expected, result.Language);
        Assert.Equal(confidence, result.Confidence);
    }

    [Fact]
    public void DetectsFrameworksWithoutReadingJsonStringContentsAsCode()
    {
        var result = SnippetDetector.Detect("import torch\nfrom peft import LoraConfig\nfrom langgraph.graph import StateGraph");
        var json = SnippetDetector.Detect("  {\r\n  \"note\": \"torch.Tensor(1)\"\r\n} ", "js");

        Assert.Equal(new[] { "pytorch", "transformers", "langchain" }, result.FrameworkTrackIds);
        Assert.Equal(SnippetLanguage.Json, json.Language);
        Assert.Empty(json.FrameworkTrackIds);
    }

    [Fact]
    public void ResolvesCustomTrackFromFileAliasWithOrWithoutBuiltInSyntax()
    {
        var catalog = new Curriculum
        {
            Tracks =
            [
                new Track("user.elixir", "Elixir") { Aliases = ["ex"] },
                new Track("user.postgres", "PostgreSQL") { Aliases = ["psql"] }
            ]
        };
        var result = SnippetDetector.Detect("    value |> IO.inspect()\r\n", ".EX", curriculum: catalog);

        Assert.Equal(SnippetLanguage.Unknown, result.Language);
        Assert.Equal("Elixir", result.LanguageLabel);
        Assert.Equal("user.elixir", result.TrackId);
        Assert.Equal(SnippetConfidence.Medium, result.Confidence);
        var sql = SnippetDetector.Detect("SELECT 1;", ".psql", curriculum: catalog);
        Assert.Equal(SnippetLanguage.Sql, sql.Language);
        Assert.Equal("user.postgres", sql.TrackId);
    }
}
