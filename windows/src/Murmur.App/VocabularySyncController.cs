using Murmur.Core;
using Murmur.Services;

namespace Murmur.App;

/// <summary>
/// Keeps the vocabulary the same on every device through the user's Neon database (the one Stats
/// Sync uses). Event-driven only: at launch, when Vocabulary opens, after each edit and after each
/// dictation. Without a database URL it does nothing and the list stays this PC's own. UI thread only.
/// </summary>
public sealed class VocabularySyncController(SettingsStore settings)
{
    private bool _isSyncing;
    // a sync asked for while one runs (an edit, a dictation) runs right after it
    private bool _isAnotherRunRequested;

    /// <summary>How the last sync went.</summary>
    public SyncStatus Status { get; private set; } = SyncStatus.NotConfigured;

    /// <summary>Raised after each sync (a new list arrives through the settings store).</summary>
    public event EventHandler? Changed;

    /// <summary>
    /// Pushes this PC's changes, then takes on the shared list. Failures keep the list as it is; the
    /// changes go up on the next sync. Dictation never waits on this.
    /// </summary>
    public async Task SyncAsync()
    {
        if (_isSyncing)
        {
            _isAnotherRunRequested = true;
            return;
        }
        _isSyncing = true;
        try
        {
            do
            {
                _isAnotherRunRequested = false;
                SetStatus(await SyncOnceAsync());
            }
            while (_isAnotherRunRequested);
        }
        finally
        {
            _isSyncing = false;
        }
    }

    private async Task<SyncStatus> SyncOnceAsync()
    {
        if (NeonSync.FromCredentials() is not { } sync)
        {
            return SyncStatus.NotConfigured;
        }
        var local = settings.Current.Vocabulary;
        if (await sync.PushVocabularyAsync(VocabularySync.ChangesSince(local, settings.Current.SyncedVocabulary)) is { } pushFailure)
        {
            return new SyncStatus.FailedStatus(pushFailure);
        }
        var (rows, fetchFailure) = await sync.FetchVocabularyAsync();
        if (rows is null)
        {
            return new SyncStatus.FailedStatus(fetchFailure ?? SyncFailure.UnreadableResponse);
        }
        var outcome = VocabularySync.OutcomeOf(local, rows);
        if (outcome.IsSeed && await sync.PushVocabularyAsync(new VocabularySync.Changes(outcome.Terms, [])) is { } seedFailure)
        {
            return new SyncStatus.FailedStatus(seedFailure);
        }
        // edited while syncing: keep the edit, the next run pushes it
        if (!settings.Current.Vocabulary.SequenceEqual(local))
        {
            _isAnotherRunRequested = true;
            return Status;
        }
        settings.Update(current => current with { Vocabulary = outcome.Terms, SyncedVocabulary = outcome.Terms });
        return new SyncStatus.SyncedStatus(DateTimeOffset.Now);
    }

    private void SetStatus(SyncStatus status)
    {
        Status = status;
        Changed?.Invoke(this, EventArgs.Empty);
    }
}
