import Foundation
import MurmurCore
import Testing

struct ClaudeCommandTests {
    @Test func inputIsOneLineEvenWhenTheMessageHasSeveral() throws {
        let line = try ClaudeCommand.inputLine(userMessage: "first\nsecond")
        let text = try #require(String(bytes: line, encoding: .utf8))
        #expect(text.filter { $0 == "\n" }.count == 1)
        #expect(text.hasSuffix("\n"))
    }

    @Test func resultGivesTheTaggedText() {
        let line =
            #"{"type":"result","is_error":false,"stop_reason":"end_turn","result":"ok <cleaned>Open it.</cleaned>"}"#
        #expect(ClaudeCommand.answer(fromLine: Data(line.utf8)) == .cleaned("Open it."))
    }

    @Test func linesBeforeTheResultAreSkipped() {
        #expect(ClaudeCommand.answer(fromLine: Data(#"{"type":"system","subtype":"init"}"#.utf8)) == nil)
        #expect(ClaudeCommand.answer(fromLine: Data("not json".utf8)) == nil)
    }

    @Test(arguments: [
        #"{"type":"result","is_error":true,"stop_reason":"end_turn","result":"<cleaned>limit reached</cleaned>"}"#,
        #"{"type":"result","is_error":false,"stop_reason":"refusal","result":"<cleaned>half</cleaned>"}"#,
        #"{"type":"result","is_error":false,"stop_reason":"end_turn","result":"no tags"}"#,
        #"{"type":"result","is_error":true}"#,
    ])
    func anythingElseFails(line: String) {
        #expect(ClaudeCommand.answer(fromLine: Data(line.utf8)) == .failed)
    }

    @Test func runsWithoutToolsOrUserSettings() throws {
        let arguments = ClaudeCommand.arguments(system: "be tidy")
        for flag in ["--tools", "--setting-sources"] {
            let index = try #require(arguments.firstIndex(of: flag))
            #expect(arguments[index + 1].isEmpty)
        }
        #expect(arguments.contains("be tidy"))
    }
}
