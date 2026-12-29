import Foundation

/// Wire format for cleaning one chunk through the `claude` command line tool, which runs on the
/// user's Claude subscription instead of the paid API. One process answers exactly one message.
public enum ClaudeCommand {
    /// Text in, text out: no tools, no user settings or hooks, nothing saved to disk.
    public static func arguments(system: String) -> [String] {
        [
            "-p",
            "--model", AppConstants.Subscription.model,
            "--effort", AppConstants.Cleanup.effort,
            "--tools", "",
            "--permission-prompts", "none",
            "--setting-sources", "",
            "--strict-mcp-config",
            "--disable-slash-commands",
            "--no-session-persistence",
            "--system-prompt", system,
            "--input-format", "stream-json",
            "--output-format", "stream-json",
            "--verbose",
        ]
    }

    /// The one line written to the process's input.
    public static func inputLine(userMessage: String) throws -> Data {
        let input = Input(type: "user", message: Input.Message(role: "user", content: userMessage))
        return try JSONEncoder().encode(input) + Data("\n".utf8)
    }

    /// What one line of output means. `nil` for the lines before the answer.
    public static func answer(fromLine line: Data) -> Answer? {
        guard let event = try? JSONDecoder().decode(Event.self, from: line), event.type == "result" else { return nil }
        guard let outcome = try? JSONDecoder().decode(Outcome.self, from: line),
            !outcome.isError, outcome.stopReason == "end_turn",
            let text = AnthropicMessages.taggedText(in: outcome.result)
        else { return .failed }
        return .cleaned(text)
    }

    public enum Answer: Equatable, Sendable {
        case cleaned(String)
        /// Usage limit reached, signed out, refused or no tagged text.
        case failed
    }
}

private struct Input: Encodable {
    struct Message: Encodable {
        let role: String
        let content: String
    }

    let type: String
    let message: Message
}

private struct Event: Decodable {
    let type: String
}

private struct Outcome: Decodable {
    let result: String
    let isError: Bool
    let stopReason: String

    private enum CodingKeys: String, CodingKey {
        case result
        case isError = "is_error"
        case stopReason = "stop_reason"
    }
}
