import Foundation

/// The wire format between Murmur and the hero edit page of Ben's pipeline board: which hero a
/// browser window is editing, and the messages about a dictation spoken over it.
public enum EditHandoff {
    /// The folder name of the hero a window is editing, read from its title
    /// ("Edit hero: some-slug - Google Chrome"), or `nil` for any other window.
    public static func hero(fromWindowTitle title: String) -> String? {
        guard let prefix = title.range(of: AppConstants.EditHandoff.titlePrefix) else { return nil }
        let name = title[prefix.upperBound...].prefix { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        return name.isEmpty ? nil : String(name)
    }

    private static let headEnd = Data("\r\n\r\n".utf8)

    public static func isWholeHead(_ data: Data) -> Bool {
        data.range(of: headEnd) != nil
    }

    /// The hero whose edit page asks for a dictation, or `nil` when the request is anything else.
    /// A browser always names the page's origin on a POST, so no other website can turn the microphone on.
    public static func heroToStart(requestHead: Data) -> String? {
        guard let end = requestHead.range(of: headEnd) else { return nil }
        let lines =
            String(bytes: requestHead[..<end.lowerBound], encoding: .utf8)?.components(separatedBy: "\r\n") ?? []
        let origins = lines.dropFirst().filter { $0.lowercased().hasPrefix("origin:") }
        guard let request = lines.first?.split(separator: " "), request.first == "POST",
            let path = request.dropFirst().first, path.hasPrefix(AppConstants.EditHandoff.startPath),
            origins.count == 1, let origin = origins.first?.dropFirst("origin:".count),
            origin.trimmingCharacters(in: .whitespaces) == AppConstants.EditHandoff.boardOrigin
        else { return nil }
        let hero = path.dropFirst(AppConstants.EditHandoff.startPath.count)
        let isName = !hero.isEmpty && hero.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        return isName ? String(hero) : nil
    }

    public static func startResponse(hasStarted: Bool) -> Data {
        let head = [
            hasStarted ? "HTTP/1.1 200 OK" : "HTTP/1.1 409 Conflict",
            "Access-Control-Allow-Origin: \(AppConstants.EditHandoff.boardOrigin)",
            "Content-Length: 0",
            "Connection: close",
        ]
        return Data(head.joined(separator: "\r\n").utf8) + headEnd
    }

    /// The microphone is on: a pending send waits for what is said now.
    public static func startedBody(hero: String, dictation: UUID) throws -> Data {
        try encode(Message(event: .started, hero: hero, dictation: dictation))
    }

    /// Nothing came out of it (cancelled, nothing heard): a send that was waiting goes on.
    public static func cancelledBody(hero: String, dictation: UUID) throws -> Data {
        try encode(Message(event: .cancelled, hero: hero, dictation: dictation))
    }

    /// The finished dictation. `audioStart` turns the word times into times of day, which the
    /// edit page's own clock (same Mac) can be compared with.
    public static func spokenBody(
        hero: String,
        dictation: UUID,
        text: String,
        words: [SpokenWord],
        audioStart: Date
    ) throws -> Data {
        let start = audioStart.timeIntervalSince1970
        return try encode(
            Message(
                event: .spoken,
                hero: hero,
                dictation: dictation,
                text: text,
                words: words.map {
                    TimedWord(text: $0.text, start: milliseconds(start + $0.start), end: milliseconds(start + $0.end))
                }
            )
        )
    }

    private static func milliseconds(_ seconds: Double) -> Int {
        Int((seconds * AppConstants.EditHandoff.millisecondsPerSecond).rounded())
    }

    private static func encode(_ message: Message) throws -> Data {
        try JSONEncoder().encode(message)
    }
}

private struct Message: Encodable {
    enum Event: String, Encodable {
        case started
        case cancelled
        case spoken
    }

    let event: Event
    let hero: String
    let dictation: UUID
    var text: String?
    var words: [TimedWord]?
}

private struct TimedWord: Encodable {
    let text: String
    /// Milliseconds since 1970, like JavaScript's `Date.now()`.
    let start: Int
    let end: Int
}
