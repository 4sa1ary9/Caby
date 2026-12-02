namespace CabyCore.Domain;

public readonly record struct HotKeySpec
{
    private const uint Alt = 0x0001, Ctrl = 0x0002, Shift = 0x0004, Win = 0x0008;
    internal const string ExplainSelectionText = "Alt+C";
    internal const string ManualInputText = "Alt+Shift+C";
    internal const string ScreenshotOcrText = "Alt+Shift+S";

    private static readonly (string Name, uint Code)[] NamedKeys =
    [
        ("Backspace", 0x08), ("Tab", 0x09), ("Enter", 0x0D), ("Esc", 0x1B), ("Space", 0x20),
        ("PageUp", 0x21), ("PageDown", 0x22), ("End", 0x23), ("Home", 0x24), ("Left", 0x25),
        ("Up", 0x26), ("Right", 0x27), ("Down", 0x28), ("Insert", 0x2D), ("Delete", 0x2E)
    ];

    private HotKeySpec(uint modifiers, uint virtualKey) => (Modifiers, VirtualKey) = (modifiers, virtualKey);

    public uint Modifiers { get; }
    public uint VirtualKey { get; }
    public bool IsEmpty => VirtualKey == 0;

    public static HotKeySpec DefaultExplainSelection { get; } = ParseDefault(ExplainSelectionText);
    public static HotKeySpec DefaultManualInput { get; } = ParseDefault(ManualInputText);
    public static HotKeySpec DefaultScreenshotOcr { get; } = ParseDefault(ScreenshotOcrText);

    public bool ConflictsWith(HotKeySpec other) => !IsEmpty && this == other;

    public static bool TryParse(string? text, out HotKeySpec spec)
    {
        spec = default;
        if (string.IsNullOrWhiteSpace(text))
            return true;

        var tokens = text.Split('+', StringSplitOptions.TrimEntries);
        uint modifiers = 0;
        foreach (var token in tokens.AsSpan(0, tokens.Length - 1))
        {
            var modifier = token.ToUpperInvariant() switch
            {
                "ALT" => Alt,
                "CTRL" or "CONTROL" => Ctrl,
                "SHIFT" => Shift,
                "WIN" => Win,
                _ => 0u
            };
            if (modifier == 0 || (modifiers & modifier) != 0)
                return false;
            modifiers |= modifier;
        }

        var key = ParseKey(tokens[^1]);
        return key != 0 && TryFromWin32(modifiers, key, out spec);
    }

    public static bool TryFromWin32(uint modifiers, uint virtualKey, out HotKeySpec spec)
    {
        spec = default;
        if (modifiers == 0 && virtualKey == 0)
            return true;
        if (modifiers == 0 || (modifiers & ~(Alt | Ctrl | Shift | Win)) != 0 || KeyName(virtualKey) is null)
            return false;

        spec = new HotKeySpec(modifiers, virtualKey);
        return true;
    }

    public override string ToString() => IsEmpty ? "" : string.Concat(
        (Modifiers & Ctrl) != 0 ? "Ctrl+" : "", (Modifiers & Alt) != 0 ? "Alt+" : "",
        (Modifiers & Shift) != 0 ? "Shift+" : "", (Modifiers & Win) != 0 ? "Win+" : "", KeyName(VirtualKey));

    private static HotKeySpec ParseDefault(string text) => TryParse(text, out var result)
        ? result : throw new InvalidOperationException($"默认快捷键无效：{text}");

    private static uint ParseKey(string key)
    {
        if (key.Length == 1 && key[0] is (>= 'A' and <= 'Z') or (>= 'a' and <= 'z') or (>= '0' and <= '9'))
            return char.ToUpperInvariant(key[0]);
        if (key.Length is 2 or 3 && key[0] is 'F' or 'f' && key[1] is >= '1' and <= '9' &&
            (key.Length == 2 || key[2] is >= '0' and <= '9') && int.TryParse(key.AsSpan(1), out var number) && number <= 24)
            return (uint)(0x6F + number);
        if (key.Equals("Escape", StringComparison.OrdinalIgnoreCase))
            return 0x1B;

        return Array.Find(NamedKeys, item => item.Name.Equals(key, StringComparison.OrdinalIgnoreCase)).Code;
    }

    private static string? KeyName(uint virtualKey) => virtualKey switch
    {
        (>= 'A' and <= 'Z') or (>= '0' and <= '9') => ((char)virtualKey).ToString(),
        >= 0x70 and <= 0x87 => FormattableString.Invariant($"F{virtualKey - 0x6F}"),
        _ => Array.Find(NamedKeys, item => item.Code == virtualKey).Name
    };
}
