import Foundation

/// A page a dictation can be spoken over instead of being pasted.
public struct EditedPage: Equatable, Sendable {
    public enum Kind: CaseIterable, Sendable {
        /// A hero in the editor of Ben's pipeline board, named by its folder.
        case hero
        /// A site on localhost in the free mode of the page comments, named by a random id.
        case review

        var titlePrefix: String {
            switch self {
            case .hero: AppConstants.EditHandoff.titlePrefix
            case .review: AppConstants.EditHandoff.reviewTitlePrefix
            }
        }

        var origin: String {
            switch self {
            case .hero: AppConstants.EditHandoff.boardOrigin
            case .review: AppConstants.EditHandoff.relayOrigin
            }
        }

        /// Where the dictation goes.
        public var voiceURL: String {
            switch self {
            case .hero: AppConstants.EditHandoff.url
            case .review: AppConstants.EditHandoff.relayURL
            }
        }
    }

    public let kind: Kind
    public let name: String

    public init(kind: Kind, name: String) {
        self.kind = kind
        self.name = name
    }
}

/// What an edit page asks Murmur for.
public struct PageRequest: Equatable, Sendable {
    public enum Action: CaseIterable, Sendable {
        case start
        case finish
        case cancel

        var path: String {
            switch self {
            case .start: AppConstants.EditHandoff.startPath
            case .finish: AppConstants.EditHandoff.finishPath
            case .cancel: AppConstants.EditHandoff.cancelPath
            }
        }
    }

    public let action: Action
    public let page: EditedPage

    public init(action: Action, page: EditedPage) {
        self.action = action
        self.page = page
    }
}

/// The wire format between Murmur and the pages in `EditedPage`: which one a browser window shows,
/// and the messages about a dictation spoken over it.
public enum EditHandoff {
    /// The page a window is editing, read from its title ("Edit hero: some-slug - Google Chrome"),
    /// or `nil` for any other window.
    public static func page(fromWindowTitle title: String) -> EditedPage? {
        EditedPage.Kind.allCases.lazy.compactMap { kind -> EditedPage? in
            guard let prefix = title.range(of: kind.titlePrefix) else { return nil }
            let name = title[prefix.upperBound...].prefix(while: isNameCharacter)
            return name.isEmpty ? nil : EditedPage(kind: kind, name: String(name))
        }.first
    }

    private static func isNameCharacter(_ character: Character) -> Bool {
        character.isASCII && (character.isLetter || character.isNumber || character == "-")
    }

    private static let headEnd = Data("\r\n\r\n".utf8)

    public static func isWholeHead(_ data: Data) -> Bool {
        data.range(of: headEnd) != nil
    }

    /// What a page asks for, or `nil` when the request is anything else.
    /// A browser always names the page's origin on a POST, so no other website can turn the microphone on or off.
    public static func pageRequest(head requestHead: Data) -> PageRequest? {
        guard let end = requestHead.range(of: headEnd) else { return nil }
        let lines =
            String(bytes: requestHead[..<end.lowerBound], encoding: .utf8)?.components(separatedBy: "\r\n") ?? []
        let origins = lines.dropFirst().filter { $0.lowercased().hasPrefix("origin:") }
        guard let request = lines.first?.split(separator: " "), request.first == "POST",
            let path = request.dropFirst().first,
            let action = PageRequest.Action.allCases.first(where: { path.hasPrefix($0.path) }),
            origins.count == 1, let origin = origins.first?.dropFirst("origin:".count),
            let kind = EditedPage.Kind.allCases.first(where: {
                $0.origin == origin.trimmingCharacters(in: .whitespaces)
            })
        else { return nil }
        let name = path.dropFirst(action.path.count)
        let isName = !name.isEmpty && name.allSatisfy(isNameCharacter)
        return isName ? PageRequest(action: action, page: EditedPage(kind: kind, name: String(name))) : nil
    }

    // only the board's page asks from the browser; the relay asks on behalf of a page on localhost
    public static func response(isDone: Bool) -> Data {
        let head = [
            isDone ? "HTTP/1.1 200 OK" : "HTTP/1.1 409 Conflict",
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
