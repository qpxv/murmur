using System.Globalization;
using System.Text.Json;

namespace Murmur.Core;

/// <summary>
/// Wire format for syncing through Neon's HTTPS SQL endpoint (<c>POST https://&lt;host&gt;/sql</c>, see
/// Neon's serverless driver). Dictations travel as numbers only; the only text is vocabulary terms.
/// Same tables and queries as the Mac's <c>NeonSQL.swift</c>.
/// </summary>
public static class NeonSql
{
    /// <summary>One dictation as stored in the shared table.</summary>
    public sealed record Row(Guid Id, string Device, DateTimeOffset Date, int WordCount, double SpeakingSeconds);

    /// <summary>One vocabulary term as stored in the shared table.</summary>
    public sealed record VocabularyRow(string Term, bool IsRemoved);

    private static readonly string Table = AppConstants.Sync.DictationsTable;

    private static readonly string VocabularyTable = AppConstants.Sync.VocabularyTable;

    private static readonly JsonSerializerOptions Options = new() { PropertyNamingPolicy = JsonNamingPolicy.CamelCase };

    private static readonly Statement CreateTable = new(
        $"""
        create table if not exists {Table} (
          id uuid primary key,
          device text not null,
          dictated_at timestamptz not null,
          word_count integer not null check (word_count >= 0),
          speaking_seconds double precision not null check (speaking_seconds >= 0)
        )
        """,
        []);

    // the key is lower() in postgres on both platforms, so "Ä" and "ä" are one term everywhere
    private static readonly Statement CreateVocabularyTable = new(
        $"""
        create table if not exists {VocabularyTable} (
          term_key text primary key,
          term text not null,
          is_removed boolean not null default false,
          changed_at timestamptz not null default clock_timestamp()
        )
        """,
        []);

    private sealed record Statement(string Query, IReadOnlyList<string> Params);

    private sealed record Batch(IReadOnlyList<Statement> Queries);

    /// <summary>
    /// The HTTPS endpoint for a <c>postgres(ql)://user:password@host/db</c> connection string, or
    /// <c>null</c> when it isn't one.
    /// </summary>
    public static Uri? Endpoint(string connectionString)
    {
        if (!Uri.TryCreate(connectionString.Trim(), UriKind.Absolute, out var url)
            || !AppConstants.Sync.DatabaseSchemes.Contains(url.Scheme)
            || string.IsNullOrEmpty(url.Host))
        {
            return null;
        }
        return new UriBuilder(Uri.UriSchemeHttps, url.Host) { Path = AppConstants.Sync.EndpointPath }.Uri;
    }

    /// <summary>
    /// Creates the table if needed, then inserts the rows, all in one transaction. Rows already
    /// there (same id) are skipped, so uploading twice never counts twice. With no rows it just
    /// makes sure the table exists (a connection test).
    /// </summary>
    public static string UploadBody(IEnumerable<Row> rows)
    {
        var inserts = rows.Select(row => new Statement(
            $"""
            insert into {Table} (id, device, dictated_at, word_count, speaking_seconds)
            values ($1, $2, $3, $4, $5) on conflict (id) do nothing
            """,
            [
                row.Id.ToString().ToUpperInvariant(),
                row.Device,
                // full iso 8601 with the zone ("...Z"): without it postgres would guess the zone
                row.Date.UtcDateTime.ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'", CultureInfo.InvariantCulture),
                row.WordCount.ToString(CultureInfo.InvariantCulture),
                row.SpeakingSeconds.ToString(CultureInfo.InvariantCulture),
            ]));
        return JsonSerializer.Serialize(new Batch([CreateTable, .. inserts]), Options);
    }

    /// <summary>Reads every device's dictations as plain numbers (epoch seconds, words, seconds spoken).</summary>
    public static string FetchBody() => JsonSerializer.Serialize(
        new Statement($"select extract(epoch from dictated_at)::float8, word_count, speaking_seconds from {Table}", []),
        Options);

    /// <summary>
    /// Creates the vocabulary table if needed, then marks removed terms and upserts added ones, in one
    /// transaction. Removals go first, so a term whose case changed ends up present.
    /// <c>clock_timestamp()</c> differs per statement, so the order of a seeded list survives.
    /// </summary>
    public static string VocabularyPushBody(VocabularySync.Changes changes)
    {
        var removals = changes.Removed.Select(term => new Statement(
            $"""
            update {VocabularyTable} set is_removed = true, changed_at = clock_timestamp()
            where term_key = lower($1::text)
            """,
            [term]));
        var upserts = changes.Added.Select(term => new Statement(
            $"""
            insert into {VocabularyTable} (term_key, term, is_removed, changed_at)
            values (lower($1::text), $1, false, clock_timestamp())
            on conflict (term_key) do update
            set term = excluded.term, is_removed = false, changed_at = excluded.changed_at
            """,
            [term]));
        return JsonSerializer.Serialize(new Batch([CreateVocabularyTable, .. removals, .. upserts]), Options);
    }

    /// <summary>Reads every term, removed ones included (an empty table means nobody seeded it yet).</summary>
    public static string VocabularyFetchBody() => JsonSerializer.Serialize(
        new Statement($"select term, is_removed from {VocabularyTable} order by changed_at, term_key", []),
        Options);

    /// <summary>
    /// Parses an array-mode response of <see cref="VocabularyFetchBody"/>. The flag may arrive as a
    /// JSON bool or as postgres text ("t"/"f"); rows that can't be read are skipped. <c>null</c> when
    /// the response isn't a result at all.
    /// </summary>
    public static IReadOnlyList<VocabularyRow>? VocabularyRows(string json)
    {
        try
        {
            using var document = JsonDocument.Parse(json);
            if (document.RootElement.ValueKind != JsonValueKind.Object
                || !document.RootElement.TryGetProperty("rows", out var rows)
                || rows.ValueKind != JsonValueKind.Array)
            {
                return null;
            }
            return [.. rows.EnumerateArray().Select(ToVocabularyRow).OfType<VocabularyRow>()];
        }
        catch (JsonException)
        {
            return null;
        }
    }

    private static VocabularyRow? ToVocabularyRow(JsonElement row)
    {
        if (row.ValueKind != JsonValueKind.Array || row.GetArrayLength() < 2)
        {
            return null;
        }
        var term = row[0];
        if (term.ValueKind != JsonValueKind.String || term.GetString() is not { Length: > 0 } text)
        {
            return null;
        }
        var flag = row[1];
        return flag.ValueKind switch
        {
            JsonValueKind.True => new VocabularyRow(text, IsRemoved: true),
            JsonValueKind.False => new VocabularyRow(text, IsRemoved: false),
            JsonValueKind.String => flag.GetString()?.ToUpperInvariant() switch
            {
                "T" or "TRUE" => new VocabularyRow(text, IsRemoved: true),
                "F" or "FALSE" => new VocabularyRow(text, IsRemoved: false),
                _ => null,
            },
            _ => null,
        };
    }

    /// <summary>
    /// Parses an array-mode response of <see cref="FetchBody"/>. Values may arrive as JSON numbers
    /// or as text; rows that can't be read are skipped. <c>null</c> when the response isn't a result at all.
    /// </summary>
    public static IReadOnlyList<DictationSummary>? Summaries(string json)
    {
        try
        {
            using var document = JsonDocument.Parse(json);
            if (document.RootElement.ValueKind != JsonValueKind.Object
                || !document.RootElement.TryGetProperty("rows", out var rows)
                || rows.ValueKind != JsonValueKind.Array)
            {
                return null;
            }
            return [.. rows.EnumerateArray().Select(Summary).OfType<DictationSummary>()];
        }
        catch (JsonException)
        {
            return null;
        }
    }

    private static DictationSummary? Summary(JsonElement row)
    {
        if (row.ValueKind != JsonValueKind.Array)
        {
            return null;
        }
        var values = row.EnumerateArray().Select(Number).ToList();
        if (values is not [{ } epoch, { } words, { } seconds, ..])
        {
            return null;
        }
        return new DictationSummary(DateTimeOffset.UnixEpoch.AddSeconds(epoch), (int)words, seconds);
    }

    private static double? Number(JsonElement value) => value.ValueKind switch
    {
        JsonValueKind.Number => value.GetDouble(),
        JsonValueKind.String when double.TryParse(value.GetString(), NumberStyles.Float, CultureInfo.InvariantCulture, out var number) => number,
        _ => null,
    };
}
