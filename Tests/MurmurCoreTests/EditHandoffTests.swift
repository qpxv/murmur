import Foundation
import MurmurCore
import Testing

struct EditHandoffTests {
    @Test(arguments: [
        ("Edit hero: mia-studio", "mia-studio"),
        ("Edit hero: mia-studio-b - Google Chrome", "mia-studio-b"),
        ("Edit hero: noah7 \u{2013} Google Chrome \u{2013} Ben", "noah7"),
    ])
    func readsTheHeroFromTheWindowTitle(title: String, hero: String) {
        #expect(EditHandoff.hero(fromWindowTitle: title) == hero)
    }

    @Test(arguments: ["", "Pipeline - Google Chrome", "Edit hero: ", "Edit hero mia"])
    func otherWindowsAreNotEditPages(title: String) {
        #expect(EditHandoff.hero(fromWindowTitle: title) == nil)
    }

    @Test func spokenWordsCarryTimesOfDay() throws {
        let dictation = UUID()
        let body = try EditHandoff.spokenBody(
            hero: "mia-studio",
            dictation: dictation,
            text: "Move this up.",
            words: [SpokenWord(text: "Move", start: 0.25, end: 0.5)],
            audioStart: Date(timeIntervalSince1970: 1_000)
        )
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["event"] as? String == "spoken")
        #expect(json["hero"] as? String == "mia-studio")
        #expect(json["dictation"] as? String == dictation.uuidString)
        #expect(json["text"] as? String == "Move this up.")
        let word = try #require((json["words"] as? [[String: Any]])?.first)
        #expect(word["text"] as? String == "Move")
        #expect(word["start"] as? Int == 1_000_250)
        #expect(word["end"] as? Int == 1_000_500)
    }

    @Test func startedCarriesNoText() throws {
        let body = try EditHandoff.startedBody(hero: "mia-studio", dictation: UUID())
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(Set(json.keys) == ["event", "hero", "dictation"])
    }
}
