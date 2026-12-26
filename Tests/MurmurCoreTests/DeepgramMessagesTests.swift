import Foundation
import MurmurCore
import Testing

struct DeepgramMessagesTests {
    @Test func listenURLCarriesAudioFormatAndModel() throws {
        let url = try #require(DeepgramMessages.listenURL(vocabulary: [], language: .english))
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(url.host() == "api.deepgram.com")
        #expect(items.contains(URLQueryItem(name: "model", value: "nova-3")))
        #expect(items.contains(URLQueryItem(name: "encoding", value: "linear16")))
        #expect(items.contains(URLQueryItem(name: "sample_rate", value: "16000")))
        #expect(items.contains(URLQueryItem(name: "channels", value: "1")))
    }

    @Test(arguments: [(DictationLanguage.english, "en"), (.german, "de")])
    func listenURLCarriesChosenLanguage(language: DictationLanguage, code: String) throws {
        let url = try #require(DeepgramMessages.listenURL(vocabulary: ["Claude Code"], language: language))
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(items.filter { $0.name == "language" } == [URLQueryItem(name: "language", value: code)])
        #expect(items.contains(URLQueryItem(name: "keyterm", value: "Claude Code")))
    }

    @Test func eachVocabularyTermBecomesItsOwnKeyterm() throws {
        let url = try #require(
            DeepgramMessages.listenURL(vocabulary: ["Claude Code", " cmux ", ""], language: .english)
        )
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        let keyterms = items.filter { $0.name == "keyterm" }.map(\.value)
        #expect(keyterms == ["Claude Code", "cmux"])
        #expect(url.absoluteString.contains("keyterm=Claude%20Code"))
    }

    @Test func parsesFinalResult() {
        let json = """
            {"type":"Results","is_final":true,"speech_final":true,
             "channel":{"alternatives":[{"transcript":"open Claude Code","confidence":0.98}]}}
            """
        let result = DeepgramMessages.finalResult(from: Data(json.utf8))
        #expect(result?.transcript == "open Claude Code")
        #expect(result?.isPause == true)
        #expect(result?.isFromFinalize == false)
    }

    @Test func finalResultCarriesWhenEachWordWasSaid() {
        let json = """
            {"type":"Results","is_final":true,"channel":{"alternatives":[{"transcript":"Move this.","words":[
              {"word":"move","punctuated_word":"Move","start":0.4,"end":0.6,"confidence":0.9},
              {"word":"this","start":0.6,"end":0.9}]}]}}
            """
        let words = DeepgramMessages.finalResult(from: Data(json.utf8))?.words
        #expect(
            words == [SpokenWord(text: "Move", start: 0.4, end: 0.6), SpokenWord(text: "this", start: 0.6, end: 0.9)]
        )
    }

    @Test func finalWithoutSpeechFinalIsNotAPause() {
        let json = """
            {"type":"Results","is_final":true,"channel":{"alternatives":[{"transcript":"and then"}]}}
            """
        #expect(DeepgramMessages.finalResult(from: Data(json.utf8))?.isPause == false)
    }

    @Test func recognizesFinalizeAnswer() {
        let json = """
            {"type":"Results","is_final":true,"from_finalize":true,
             "channel":{"alternatives":[{"transcript":""}]}}
            """
        let result = DeepgramMessages.finalResult(from: Data(json.utf8))
        #expect(result == DeepgramMessages.FinalResult(transcript: "", isPause: false, isFromFinalize: true))
    }

    @Test func ignoresInterimResults() {
        let json = """
            {"type":"Results","is_final":false,"channel":{"alternatives":[{"transcript":"open clo"}]}}
            """
        #expect(DeepgramMessages.finalResult(from: Data(json.utf8)) == nil)
    }

    @Test func ignoresOtherMessageTypesAndGarbage() {
        let metadata = #"{"type":"Metadata","request_id":"abc"}"#
        #expect(DeepgramMessages.finalResult(from: Data(metadata.utf8)) == nil)
        #expect(DeepgramMessages.finalResult(from: Data("not json".utf8)) == nil)
    }
}
