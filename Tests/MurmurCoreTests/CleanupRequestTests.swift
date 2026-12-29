import Foundation
import MurmurCore
import Testing

struct CleanupRequestTests {
    @Test func userMessageWrapsEveryPart() {
        let message = CleanupPrompt.userMessage(
            transcript: "open clock code",
            previous: "earlier words",
            next: "later words",
            context: CleanupContext(
                vocabulary: ["Claude Code", " ", "cmux"],
                appName: "Ghostty",
                screen: "Mia\nsee blogr.ai"
            )
        )
        #expect(
            message == """
                <vocabulary>Claude Code, cmux</vocabulary>
                <app>Ghostty</app>
                <screen>
                Mia
                see blogr.ai
                </screen>
                <previous>earlier words</previous>
                <transcript>
                open clock code
                </transcript>
                <next>later words</next>
                """
        )
    }

    @Test func userMessageLeavesOutEmptyParts() {
        let message = CleanupPrompt.userMessage(
            transcript: "hi",
            previous: "",
            next: "",
            context: CleanupContext(vocabulary: [], appName: nil, screen: "")
        )
        #expect(message == "<transcript>\nhi\n</transcript>")
    }

    @Test func requestBodyCarriesModelEffortAndFallbacks() throws {
        let body = try AnthropicMessages.cleanupRequestBody(system: "be tidy", userMessage: "hi")
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["model"] as? String == "claude-sonnet-5-6")
        #expect(json["fallbacks"] as? String == "default")
        #expect((json["output_config"] as? [String: String])?["effort"] == "low")
        #expect(json["max_tokens"] as? Int == AppConstants.Cleanup.maxTokens)
        #expect(json["system"] as? String == "be tidy")
        #expect(json["thinking"] == nil)
    }

    @Test func endTurnReturnsJoinedTextBlocksOnly() {
        let json = """
            {"content":[{"type":"thinking","thinking":""},
             {"type":"text","text":"<cleaned> Open Claude"},{"type":"text","text":" Code. </cleaned>"}],
             "stop_reason":"end_turn"}
            """
        #expect(AnthropicMessages.cleanedText(from: Data(json.utf8)) == "Open Claude Code.")
    }

    @Test func thoughtsAroundTheTagsNeverReachTheText() {
        let json = """
            {"content":[{"type":"text","text":"Wait, <cleaned>but, Yeah</cleaned> no. "},
             {"type":"text","text":"<cleaned>but, yeah</cleaned> done"}],
             "stop_reason":"end_turn"}
            """
        #expect(AnthropicMessages.cleanedText(from: Data(json.utf8)) == "but, yeah")
    }

    @Test(arguments: ["but, yeah", "<cleaned>but, yeah", "<cleaned> </cleaned>"])
    func answerWithoutTaggedTextKeepsRawText(answer: String) {
        let json = """
            {"content":[{"type":"text","text":"\(answer)"}],"stop_reason":"end_turn"}
            """
        #expect(AnthropicMessages.cleanedText(from: Data(json.utf8)) == nil)
    }

    @Test(arguments: ["refusal", "max_tokens"])
    func abnormalStopKeepsRawText(stopReason: String) {
        let json = """
            {"content":[{"type":"text","text":"partial"}],"stop_reason":"\(stopReason)"}
            """
        #expect(AnthropicMessages.cleanedText(from: Data(json.utf8)) == nil)
        #expect(AnthropicMessages.outcome(from: Data(json.utf8)) == stopReason)
    }

    @Test func emptyTextKeepsRawText() {
        let json = #"{"content":[],"stop_reason":"end_turn"}"#
        #expect(AnthropicMessages.cleanedText(from: Data(json.utf8)) == nil)
    }

    @Test func errorBodyIsReadableForLogsButYieldsNoText() {
        let json = #"{"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#
        #expect(AnthropicMessages.cleanedText(from: Data(json.utf8)) == nil)
        #expect(AnthropicMessages.outcome(from: Data(json.utf8)) == "overloaded_error")
    }
}
