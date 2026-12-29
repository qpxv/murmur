
namespace Murmur.Core.Tests;

public class CleanupResponseTests
{
    [Fact]
    public void End_turn_returns_joined_text_blocks_trimmed() =>
        Assert.Equal("Open Claude Code.", CleanupResponse.CleanedText("end_turn", ["<cleaned> Open Claude", " Code. </cleaned>"]));

    [Fact]
    public void Thoughts_around_the_tags_never_reach_the_text() =>
        Assert.Equal(
            "but, yeah",
            CleanupResponse.CleanedText(
                "end_turn", ["Wait, <cleaned>but, Yeah</cleaned> no. <cleaned>but, yeah</cleaned> done"]));

    [Theory]
    [InlineData("but, yeah")]
    [InlineData("<cleaned>but, yeah")]
    [InlineData("<cleaned> </cleaned>")]
    public void Answer_without_tagged_text_keeps_raw_text(string answer) =>
        Assert.Null(CleanupResponse.CleanedText("end_turn", [answer]));

    [Theory]
    [InlineData("refusal")]
    [InlineData("max_tokens")]
    [InlineData(null)]
    public void Abnormal_stop_keeps_raw_text(string? stopReason) =>
        Assert.Null(CleanupResponse.CleanedText(stopReason, ["partial"]));

    [Fact]
    public void Empty_text_keeps_raw_text() => Assert.Null(CleanupResponse.CleanedText("end_turn", []));

    [Fact]
    public void Request_settings_come_from_the_shared_config()
    {
        Assert.Equal("claude-sonnet-5-6", AppConstants.Cleanup.Model);
        Assert.Equal("low", AppConstants.Cleanup.Effort);
        Assert.Equal("server-side-fallback-2026-07-01", AppConstants.Cleanup.FallbackBeta);
        Assert.Equal(4096, AppConstants.Cleanup.MaxTokens);
        Assert.Equal(TimeSpan.FromSeconds(7), AppConstants.Cleanup.FinishTimeout);
    }
}
