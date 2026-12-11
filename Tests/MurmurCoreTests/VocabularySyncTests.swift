import Foundation
import MurmurCore
import Testing

struct VocabularySyncTests {
    @Test func neverSyncedPushesNothing() {
        let changes = VocabularySync.changes(local: ["Claude", "Murmur"], synced: nil)
        #expect(changes == VocabularySync.Changes(added: [], removed: []))
    }

    @Test func findsAddedAndRemovedTerms() {
        let changes = VocabularySync.changes(local: ["Claude", "Neon", "Deepgram"], synced: ["Claude", "Murmur"])
        #expect(changes == VocabularySync.Changes(added: ["Neon", "Deepgram"], removed: ["Murmur"]))
    }

    @Test func unchangedListHasNoChanges() {
        let changes = VocabularySync.changes(local: ["Claude", "cmux"], synced: ["Claude", "cmux"])
        #expect(changes == VocabularySync.Changes(added: [], removed: []))
    }

    @Test func caseChangeIsARemoveAndAnAdd() {
        let changes = VocabularySync.changes(local: ["Cmux"], synced: ["cmux"])
        #expect(changes == VocabularySync.Changes(added: ["Cmux"], removed: ["cmux"]))
    }

    @Test func emptyDatabaseIsSeededWithThisDevicesList() {
        let outcome = VocabularySync.outcome(local: ["Claude", "Murmur"], remote: [])
        #expect(outcome == .seed(["Claude", "Murmur"]))
    }

    @Test func filledDatabaseReplacesTheListWithoutRemovedTerms() {
        let remote = [
            NeonSQL.VocabularyRow(term: "Claude", isRemoved: false),
            NeonSQL.VocabularyRow(term: "Murmur", isRemoved: true),
            NeonSQL.VocabularyRow(term: "Neon", isRemoved: false),
        ]
        let outcome = VocabularySync.outcome(local: ["Haiku"], remote: remote)
        #expect(outcome == .adopt(["Claude", "Neon"]))
    }

    @Test func everyTermRemovedMeansAnEmptyListNotASeed() {
        let remote = [NeonSQL.VocabularyRow(term: "Murmur", isRemoved: true)]
        #expect(VocabularySync.outcome(local: ["Haiku"], remote: remote) == .adopt([]))
    }

    @Test func pushRemovesBeforeUpsertingAndKeysOnLowercase() throws {
        let changes = VocabularySync.Changes(added: ["Cmux"], removed: ["cmux"])
        let queries = try Self.queries(NeonSQL.vocabularyPushBody(changes))
        #expect(queries.count == 3)
        #expect((queries[0]["query"] as? String)?.contains("create table if not exists murmur_vocabulary") == true)
        let removal = try #require(queries[1]["query"] as? String)
        #expect(removal.contains("set is_removed = true"))
        #expect(removal.contains("where term_key = lower($1::text)"))
        #expect(queries[1]["params"] as? [String] == ["cmux"])
        let upsert = try #require(queries[2]["query"] as? String)
        #expect(upsert.contains("on conflict (term_key) do update"))
        #expect(upsert.contains("is_removed = false"))
        #expect(queries[2]["params"] as? [String] == ["Cmux"])
    }

    @Test func pushWithoutChangesOnlyMakesSureTheTableExists() throws {
        let queries = try Self.queries(NeonSQL.vocabularyPushBody(VocabularySync.Changes(added: [], removed: [])))
        #expect(queries.count == 1)
    }

    @Test func fetchReadsTermsInTheOrderTheyChanged() throws {
        let body = try NeonSQL.vocabularyFetchBody()
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        let query = try #require(json["query"] as? String)
        #expect(query.contains("select term, is_removed from murmur_vocabulary"))
        #expect(query.contains("order by changed_at"))
    }

    @Test func parsesFlagsAsTextOrBool() {
        let json = #"{"fields":[],"rows":[["Claude","f"],["Murmur",true],["Neon","false"],["Opus","t"]]}"#
        #expect(
            NeonSQL.vocabularyRows(from: Data(json.utf8)) == [
                NeonSQL.VocabularyRow(term: "Claude", isRemoved: false),
                NeonSQL.VocabularyRow(term: "Murmur", isRemoved: true),
                NeonSQL.VocabularyRow(term: "Neon", isRemoved: false),
                NeonSQL.VocabularyRow(term: "Opus", isRemoved: true),
            ]
        )
    }

    @Test func skipsUnreadableTermRows() {
        let json = #"{"rows":[[null,"f"],["",false],["Haiku",1],["Sonnet"],["Lena","f"]]}"#
        let rows = NeonSQL.vocabularyRows(from: Data(json.utf8))
        #expect(rows == [NeonSQL.VocabularyRow(term: "Lena", isRemoved: false)])
    }

    @Test func vocabularyErrorBodyIsNotAResult() {
        let json = #"{"message":"relation \"murmur_vocabulary\" does not exist","code":"42P01"}"#
        #expect(NeonSQL.vocabularyRows(from: Data(json.utf8)) == nil)
    }

    private static func queries(_ body: Data) throws -> [[String: Any]] {
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        return try #require(json["queries"] as? [[String: Any]])
    }
}
