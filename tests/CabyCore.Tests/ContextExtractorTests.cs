using CabyCore.Domain;
using CabyCore.Models;
using Xunit;

namespace CabyCore.Tests;

public sealed class ContextExtractorTests
{
    [Fact]
    public void IncludesFileHeaderAndSixtyLinesOnEachSideWithoutChangingSourceText()
    {
        var lines = Enumerable.Range(1, 150).Select(line => $"line {line:D3}\r\n").ToArray();
        lines[0] = "package sample\r\n";
        lines[1] = "#include<library>\r\n";
        lines[2] = "using System;\r\n";
        lines[3] = "import sample\r\n";
        lines[4] = "public class Example {\r\n";
        lines[5] = "    import localOnly\r\n";
        lines[6] = "import (\r\n";
        lines[7] = "\t\"fmt\"\r\n";
        lines[8] = ")\r\n";
        const string selection = " \tvar selected = 7;\r\n";
        lines[79] = selection;

        var (context, summary) = ContextExtractor.Extract(string.Concat(lines), selection, "Example.cs");

        Assert.Equal("文档上下文（第 20–140 行）", summary);
        Assert.Equal("Example.cs", context!.FileOrWindowName);
        Assert.StartsWith(string.Concat(lines[..5]), context.Text);
        Assert.Contains(string.Concat(lines[6..9]), context.Text);
        Assert.Contains("line 020\r\n", context.Text);
        Assert.Contains(selection, context.Text);
        Assert.EndsWith("line 140\r\n", context.Text);
        Assert.DoesNotContain("line 019\r\n", context.Text);
        Assert.DoesNotContain("localOnly", context.Text);
    }

    [Theory]
    [InlineData("\tvalue\r\n", "\tvalue\n")]
    [InlineData("value\nvalue", "value")]
    [InlineData("aaa", "aa")]
    [InlineData(" \t", " \t")]
    public void FallsBackToTitleWhenSelectionCannotBeLocatedUniquely(string document, string selection)
    {
        Assert.Equal((new PromptContext("", "Window"), "仅窗口标题"),
            ContextExtractor.Extract(document, selection, "Window"));
        Assert.Equal(((PromptContext?)null, "无额外上下文"), ContextExtractor.Extract(document, selection, null));
    }

    [Fact]
    public void CountsWindowTitleInBudgetAndKeepsUnicodeScalarsIntact()
    {
        var repeated = string.Concat(Enumerable.Repeat("😀", 3_000));
        const string selected = "target";
        var (context, summary) = ContextExtractor.Extract(
            repeated + "\r\n  " + selected + "\r\n" + repeated, selected, repeated);

        Assert.Equal("文档上下文（第 1–3 行）", summary);
        Assert.InRange(context!.Text.Length + context.FileOrWindowName!.Length, 4_490, PromptBuilder.MaximumContextLength);
        Assert.Contains("\r\n  target\r\n", context.Text);
        PromptBuilder.Build(new PromptInput(selected, [TeachingSection.Overview]) { AuthorizedContext = context });
    }

    [Fact]
    public void KeepsSurroundingTextWhenTheSelectionAloneExceedsContextBudget()
    {
        var selected = new string('x', PromptBuilder.MaximumContextLength + 1);

        var (context, _) = ContextExtractor.Extract("before\r\n" + selected + "\r\nafter", selected, null);

        Assert.Equal("before\r\n…\r\nafter", context!.Text);
    }
}
