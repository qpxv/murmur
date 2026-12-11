namespace Murmur.Core;

/// <summary>
/// Everything the user can configure. Exists exactly once; the UI changes it through the settings
/// store. Missing JSON keys keep these defaults, so adding a setting never wipes the saved ones.
/// </summary>
public sealed record Settings
{
    /// <summary>Sets the input device to full volume while recording, so whispering works.</summary>
    public bool IsMicBoostEnabled { get; init; } = true;

    /// <summary>Endpoint id of the chosen microphone; <c>null</c> follows the Windows default.</summary>
    public string? InputDeviceId { get; init; }

    /// <summary>Terms that must be spelled exactly like this (sent to speech-to-text and cleanup).</summary>
    public IReadOnlyList<string> Vocabulary { get; init; } =
        ["Claude", "Claude Code", "Anthropic", "Opus", "Sonnet", "Haiku", "cmux", "SwiftUI"];

    /// <summary>
    /// The vocabulary as of the last sync with the user's database; <c>null</c> before the first one.
    /// Not shown anywhere: a sync compares against it to know what changed on this device.
    /// </summary>
    public IReadOnlyList<string>? SyncedVocabulary { get; init; }

    /// <summary>Where the overlay pill sits on screen.</summary>
    public OverlayPosition OverlayPosition { get; init; } = OverlayPosition.BottomCenter;

    /// <summary>Let Claude fix misheard words and punctuation before pasting.</summary>
    public bool IsCleanupEnabled { get; init; } = true;

    /// <summary>Which fixes Claude makes and in what style.</summary>
    public CleanupOptions Cleanup { get; init; } = CleanupOptions.Defaults;

    /// <summary>The user's typing speed, for the "time saved" number on the dashboard.</summary>
    public int TypingWordsPerMinute { get; init; } = 100;

    /// <summary>Keep the text of past dictations. Off still counts words and time for the dashboard.</summary>
    public bool IsHistoryEnabled { get; init; } = true;

    /// <summary>How this device is labelled in synced stats; empty uses the computer's name.</summary>
    public string SyncDeviceName { get; init; } = "";

    /// <summary>The key that dictates while held.</summary>
    public Hotkey Hotkey { get; init; } = Hotkey.CapsLock;

    /// <summary>The language the user speaks.</summary>
    public DictationLanguage Language { get; init; } = DictationLanguage.English;

    /// <summary>Read the front window's text at the start of a dictation, so names on screen come out right.</summary>
    public bool IsScreenContextEnabled { get; init; } = true;

    public static Settings Defaults { get; } = new();

    /// <summary>
    /// The settings with a vocabulary term added, or <c>null</c> when it's blank or already there
    /// (ignoring case).
    /// </summary>
    public Settings? AddingVocabularyTerm(string term)
    {
        var trimmed = term.Trim();
        var isDuplicate = Vocabulary.Any(existing => string.Equals(existing, trimmed, StringComparison.OrdinalIgnoreCase));
        return trimmed.Length == 0 || isDuplicate ? null : this with { Vocabulary = [.. Vocabulary, trimmed] };
    }

    // records compare lists by reference; settings compare by content (tests, and "did anything change")
    public bool Equals(Settings? other) =>
        other is not null
        && IsMicBoostEnabled == other.IsMicBoostEnabled
        && InputDeviceId == other.InputDeviceId
        && Vocabulary.SequenceEqual(other.Vocabulary)
        && (SyncedVocabulary is null ? other.SyncedVocabulary is null : other.SyncedVocabulary?.SequenceEqual(SyncedVocabulary) == true)
        && OverlayPosition == other.OverlayPosition
        && IsCleanupEnabled == other.IsCleanupEnabled
        && Cleanup == other.Cleanup
        && TypingWordsPerMinute == other.TypingWordsPerMinute
        && IsHistoryEnabled == other.IsHistoryEnabled
        && SyncDeviceName == other.SyncDeviceName
        && Hotkey == other.Hotkey
        && Language == other.Language
        && IsScreenContextEnabled == other.IsScreenContextEnabled;

    public override int GetHashCode() => HashCode.Combine(IsMicBoostEnabled, InputDeviceId, OverlayPosition, Cleanup);
}
