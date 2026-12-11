import Foundation

/// How this device's vocabulary and the shared one in the user's database come together. A sync
/// pushes what changed here since the last sync, then takes the database's list as the new list.
public enum VocabularySync {
    /// Terms added and removed on this device since the last sync.
    public struct Changes: Equatable, Sendable {
        public let added: [String]
        public let removed: [String]

        public init(added: [String], removed: [String]) {
            self.added = added
            self.removed = removed
        }
    }

    /// What the device ends up with after fetching the shared list.
    public enum Outcome: Equatable, Sendable {
        /// The database has no terms yet: this device's list becomes the shared one.
        case seed([String])
        /// The shared list, without removed terms, in the order they were added.
        case adopt([String])
    }

    /// Compared exactly, so a term whose case changed counts as removed and added again.
    /// Never synced means nothing to push: the database's list decides.
    public static func changes(local: [String], synced: [String]?) -> Changes {
        guard let synced else { return Changes(added: [], removed: []) }
        return Changes(
            added: local.filter { !synced.contains($0) },
            removed: synced.filter { !local.contains($0) }
        )
    }

    /// An empty table has nothing to lose, so it's seeded even on a device that synced before
    /// (a new database): adopting it would wipe the list.
    public static func outcome(local: [String], remote: [NeonSQL.VocabularyRow]) -> Outcome {
        guard !remote.isEmpty else { return .seed(local) }
        return .adopt(remote.filter { !$0.isRemoved }.map(\.term))
    }
}
