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
        #expect(EditHandoff.page(fromWindowTitle: title) == EditedPage(kind: .hero, name: hero))
    }

    @Test func readsAReviewOnLocalhostFromTheWindowTitle() {
        let page = EditHandoff.page(fromWindowTitle: "Edit page: k3f9a2 - Google Chrome")
        #expect(page == EditedPage(kind: .review, name: "k3f9a2"))
    }

    @Test func theRelayCanAskForADictationOverAReview() {
        let request = head("POST /dictate/k3f9a2 HTTP/1.1", origin: "http://localhost:4410")
        #expect(EditHandoff.pageToStart(requestHead: request) == EditedPage(kind: .review, name: "k3f9a2"))
    }

    @Test(arguments: ["", "Pipeline - Google Chrome", "Edit hero: ", "Edit hero mia", "Edit page: "])
    func otherWindowsAreNotEditPages(title: String) {
        #expect(EditHandoff.page(fromWindowTitle: title) == nil)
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

    private func head(_ request: String, origin: String?) -> Data {
        let lines = [request, "Host: 127.0.0.1", origin.map { "Origin: \($0)" }].compactMap(\.self)
        return Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
    }

    @Test func theBoardsPageCanAskForADictation() {
        let request = head("POST /dictate/mia-studio-b HTTP/1.1", origin: "https://winzerdesign-board.vercel.app")
        #expect(EditHandoff.pageToStart(requestHead: request) == EditedPage(kind: .hero, name: "mia-studio-b"))
    }

    @Test(arguments: [
        "https://example.com", "http://winzerdesign-board.vercel.app", "https://winzerdesign-board.vercel.app.evil.com",
        "null", "http://localhost:3000", "http://localhost:44100", nil,
    ])
    func noOtherPageCanAskForADictation(origin: String?) {
        #expect(EditHandoff.pageToStart(requestHead: head("POST /dictate/mia HTTP/1.1", origin: origin)) == nil)
    }

    @Test(arguments: [
        "GET /dictate/mia HTTP/1.1", "POST /dictate/ HTTP/1.1", "POST /other/mia HTTP/1.1",
        "POST /dictate/mia/noah HTTP/1.1", "POST", "",
    ])
    func otherRequestsStartNothing(request: String) {
        let request = head(request, origin: "https://winzerdesign-board.vercel.app")
        #expect(EditHandoff.pageToStart(requestHead: request) == nil)
    }

    @Test func aHeadStillArrivingIsNotWhole() {
        #expect(!EditHandoff.isWholeHead(Data("POST /dictate/mia HTTP/1.1\r\nOrigin: ".utf8)))
    }
}
