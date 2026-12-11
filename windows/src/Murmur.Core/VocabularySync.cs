namespace Murmur.Core;

/// <summary>
/// How this device's vocabulary and the shared one in the user's database come together. A sync
/// pushes what changed here since the last sync, then takes the database's list as the new list.
/// Same rules as the Mac's <c>VocabularySync.swift</c>.
/// </summary>
public static class VocabularySync
{
    /// <summary>Terms added and removed on this device since the last sync.</summary>
    public sealed record Changes(IReadOnlyList<string> Added, IReadOnlyList<string> Removed)
    {
        public static Changes None { get; } = new([], []);

        // records compare lists by reference; changes compare by content
        public bool Equals(Changes? other) =>
            other is not null && Added.SequenceEqual(other.Added) && Removed.SequenceEqual(other.Removed);

        public override int GetHashCode() => HashCode.Combine(Added.Count, Removed.Count);
    }

    /// <summary>What the device ends up with after fetching the shared list.</summary>
    /// <param name="Terms">The new list.</param>
    /// <param name="IsSeed">The database had no terms yet: <paramref name="Terms"/> still has to go up.</param>
    public sealed record Outcome(IReadOnlyList<string> Terms, bool IsSeed)
    {
        public bool Equals(Outcome? other) => other is not null && IsSeed == other.IsSeed && Terms.SequenceEqual(other.Terms);

        public override int GetHashCode() => HashCode.Combine(Terms.Count, IsSeed);
    }

    /// <summary>
    /// Compared exactly, so a term whose case changed counts as removed and added again. Never synced
    /// means nothing to push: the database's list decides.
    /// </summary>
    public static Changes ChangesSince(IReadOnlyList<string> local, IReadOnlyList<string>? synced) =>
        synced is null
            ? Changes.None
            : new Changes([.. local.Where(term => !synced.Contains(term))], [.. synced.Where(term => !local.Contains(term))]);

    /// <summary>
    /// An empty table has nothing to lose, so it's seeded even on a device that synced before (a new
    /// database): adopting it would wipe the list.
    /// </summary>
    public static Outcome OutcomeOf(IReadOnlyList<string> local, IReadOnlyList<NeonSql.VocabularyRow> remote) =>
        remote.Count == 0
            ? new Outcome(local, IsSeed: true)
            : new Outcome([.. remote.Where(row => !row.IsRemoved).Select(row => row.Term)], IsSeed: false);
}
