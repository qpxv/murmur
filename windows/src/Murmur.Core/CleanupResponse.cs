namespace Murmur.Core;

/// <summary>
/// What a Claude cleanup response means for the dictation. The SDK does the wire format; this is
/// the rule on top, the same as the Mac's <c>AnthropicMessages.cleanedText</c>.
/// </summary>
public static class CleanupResponse
{
    public const string EndTurn = "end_turn";
    private const string OpenTag = "<cleaned>";
    private const string CloseTag = "</cleaned>";

    /// <summary>
    /// The cleaned text, or <c>null</c> when the model didn't finish normally (refusal, cut off)
    /// or returned no tagged text, in which case the caller keeps the raw text.
    /// </summary>
    public static string? CleanedText(string? stopReason, IEnumerable<string> textBlocks)
    {
        if (stopReason != EndTurn)
        {
            return null;
        }
        return TaggedText(string.Concat(textBlocks));
    }

    // the model sometimes thinks out loud before (or between) its answers, so only the last tagged
    // text counts. no tags means we can't tell text from thoughts
    private static string? TaggedText(string answer)
    {
        var close = answer.LastIndexOf(CloseTag, StringComparison.Ordinal);
        if (close < 0)
        {
            return null;
        }
        var open = answer[..close].LastIndexOf(OpenTag, StringComparison.Ordinal);
        if (open < 0)
        {
            return null;
        }
        var text = answer[(open + OpenTag.Length)..close].Trim();
        return text.Length == 0 ? null : text;
    }
}
