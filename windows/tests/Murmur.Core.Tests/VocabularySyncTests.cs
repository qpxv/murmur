using System.Text.Json;

namespace Murmur.Core.Tests;

public class VocabularySyncTests
{
    [Fact]
    public void Never_synced_pushes_nothing() =>
        Assert.Equal(VocabularySync.Changes.None, VocabularySync.ChangesSince(["Claude", "Murmur"], synced: null));

    [Fact]
    public void Finds_added_and_removed_terms() =>
        Assert.Equal(
            new VocabularySync.Changes(["Neon", "Deepgram"], ["Murmur"]),
            VocabularySync.ChangesSince(["Claude", "Neon", "Deepgram"], ["Claude", "Murmur"]));

    [Fact]
    public void Unchanged_list_has_no_changes() =>
        Assert.Equal(VocabularySync.Changes.None, VocabularySync.ChangesSince(["Claude", "cmux"], ["Claude", "cmux"]));

    [Fact]
    public void Case_change_is_a_remove_and_an_add() =>
        Assert.Equal(new VocabularySync.Changes(["Cmux"], ["cmux"]), VocabularySync.ChangesSince(["Cmux"], ["cmux"]));

    [Fact]
    public void Empty_database_is_seeded_with_this_devices_list() =>
        Assert.Equal(new VocabularySync.Outcome(["Claude", "Murmur"], IsSeed: true), VocabularySync.OutcomeOf(["Claude", "Murmur"], []));

    [Fact]
    public void Filled_database_replaces_the_list_without_removed_terms()
    {
        NeonSql.VocabularyRow[] remote =
        [
            new("Claude", IsRemoved: false),
            new("Murmur", IsRemoved: true),
            new("Neon", IsRemoved: false),
        ];
        Assert.Equal(new VocabularySync.Outcome(["Claude", "Neon"], IsSeed: false), VocabularySync.OutcomeOf(["Haiku"], remote));
    }

    [Fact]
    public void Every_term_removed_means_an_empty_list_not_a_seed() =>
        Assert.Equal(
            new VocabularySync.Outcome([], IsSeed: false),
            VocabularySync.OutcomeOf(["Haiku"], [new NeonSql.VocabularyRow("Murmur", IsRemoved: true)]));

    [Fact]
    public void Push_removes_before_upserting_and_keys_on_lowercase()
    {
        using var json = JsonDocument.Parse(NeonSql.VocabularyPushBody(new VocabularySync.Changes(["Cmux"], ["cmux"])));
        var queries = json.RootElement.GetProperty("queries").EnumerateArray().ToList();
        Assert.Equal(3, queries.Count);
        Assert.Contains("create table if not exists murmur_vocabulary", queries[0].GetProperty("query").GetString(), StringComparison.Ordinal);
        var removal = queries[1].GetProperty("query").GetString();
        Assert.Contains("set is_removed = true", removal, StringComparison.Ordinal);
        Assert.Contains("where term_key = lower($1::text)", removal, StringComparison.Ordinal);
        Assert.Equal(["cmux"], queries[1].GetProperty("params").EnumerateArray().Select(param => param.GetString()));
        var upsert = queries[2].GetProperty("query").GetString();
        Assert.Contains("on conflict (term_key) do update", upsert, StringComparison.Ordinal);
        Assert.Contains("is_removed = false", upsert, StringComparison.Ordinal);
        Assert.Equal(["Cmux"], queries[2].GetProperty("params").EnumerateArray().Select(param => param.GetString()));
    }

    [Fact]
    public void Push_without_changes_only_makes_sure_the_table_exists()
    {
        using var json = JsonDocument.Parse(NeonSql.VocabularyPushBody(VocabularySync.Changes.None));
        Assert.Equal(1, json.RootElement.GetProperty("queries").GetArrayLength());
    }

    [Fact]
    public void Fetch_reads_terms_in_the_order_they_changed()
    {
        using var json = JsonDocument.Parse(NeonSql.VocabularyFetchBody());
        var query = json.RootElement.GetProperty("query").GetString();
        Assert.Contains("select term, is_removed from murmur_vocabulary", query, StringComparison.Ordinal);
        Assert.Contains("order by changed_at", query, StringComparison.Ordinal);
    }

    [Fact]
    public void Parses_flags_as_text_or_bool() =>
        Assert.Equal(
            [
                new NeonSql.VocabularyRow("Claude", IsRemoved: false),
                new NeonSql.VocabularyRow("Murmur", IsRemoved: true),
                new NeonSql.VocabularyRow("Neon", IsRemoved: false),
                new NeonSql.VocabularyRow("Opus", IsRemoved: true),
            ],
            NeonSql.VocabularyRows("""{"fields":[],"rows":[["Claude","f"],["Murmur",true],["Neon","false"],["Opus","t"]]}"""));

    [Fact]
    public void Skips_unreadable_term_rows() =>
        Assert.Equal(
            [new NeonSql.VocabularyRow("Lena", IsRemoved: false)],
            NeonSql.VocabularyRows("""{"rows":[[null,"f"],["",false],["Haiku",1],["Sonnet"],["Lena","f"]]}"""));

    [Fact]
    public void Vocabulary_error_body_is_not_a_result() =>
        Assert.Null(NeonSql.VocabularyRows("""{"message":"relation \"murmur_vocabulary\" does not exist","code":"42P01"}"""));
}
