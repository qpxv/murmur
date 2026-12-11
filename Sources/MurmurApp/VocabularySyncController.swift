import Foundation
import MurmurCore
import MurmurServices
import Observation

/// Keeps the vocabulary the same on every device through the user's Neon database (the one Stats
/// Sync uses). Event-driven only: at launch, when Vocabulary opens, after each edit and after each
/// dictation. Without a database URL it does nothing and the list stays this Mac's own.
@MainActor
@Observable
final class VocabularySyncController {
    enum Status: Equatable {
        case notConfigured
        case synced
        case failed(NeonSync.Failure)
    }

    private(set) var status: Status = .notConfigured

    @ObservationIgnored private let settingsStore: SettingsStore
    @ObservationIgnored private var isSyncing = false
    // a sync asked for while one runs (an edit, a dictation) runs right after it
    @ObservationIgnored private var isAnotherRunRequested = false

    init(settingsStore: SettingsStore) {
        self.settingsStore = settingsStore
    }

    /// Pushes this Mac's changes, then takes on the shared list. Failures keep the list as it is;
    /// the changes go up on the next sync. Dictation never waits on this.
    func sync() async {
        guard !isSyncing else {
            isAnotherRunRequested = true
            return
        }
        isSyncing = true
        defer { isSyncing = false }
        repeat {
            isAnotherRunRequested = false
            await syncOnce()
        } while isAnotherRunRequested
    }

    private func syncOnce() async {
        guard let sync = NeonSync.fromKeychain() else {
            status = .notConfigured
            return
        }
        let local = settingsStore.settings.vocabulary
        do {
            try await sync.pushVocabulary(
                VocabularySync.changes(local: local, synced: settingsStore.settings.syncedVocabulary)
            )
            let terms: [String]
            switch VocabularySync.outcome(local: local, remote: try await sync.fetchVocabulary()) {
            case .seed(let seeded):
                try await sync.pushVocabulary(VocabularySync.Changes(added: seeded, removed: []))
                terms = seeded
            case .adopt(let shared):
                terms = shared
            }
            // edited while syncing: keep the edit, the next run pushes it
            guard settingsStore.settings.vocabulary == local else {
                isAnotherRunRequested = true
                return
            }
            var settings = settingsStore.settings
            settings.vocabulary = terms
            settings.syncedVocabulary = terms
            settingsStore.settings = settings
            status = .synced
        } catch {
            status = .failed(error)
        }
    }
}
