import Foundation

/// Everything the user can configure. Exists exactly once; the UI binds to it
/// through `SettingsStore`. Start from `Settings.defaults` and change what you need.
public struct Settings: Codable, Equatable, Sendable {
    /// Sets the input device to full volume while recording, so whispering works.
    public var isMicBoostEnabled: Bool
    /// Core Audio UID of the chosen microphone; `nil` follows the system default.
    public var inputDeviceUID: String?
    /// Terms that must be spelled exactly like this (sent to speech-to-text and cleanup).
    public var vocabulary: [String]
    /// The vocabulary as of the last sync with the user's database; `nil` before the first one.
    /// Not shown anywhere: a sync compares against it to know what changed on this device.
    public var syncedVocabulary: [String]?
    /// Where the overlay pill sits on screen.
    public var overlayPosition: OverlayPosition
    /// Let Claude fix misheard words and punctuation before pasting.
    public var isCleanupEnabled: Bool
    /// Clean up on the user's Claude subscription through the `claude` command; the API is the backup.
    public var isSubscriptionEnabled: Bool
    /// Which fixes Claude makes and in what style.
    public var cleanup: CleanupOptions
    /// The user's typing speed, for the "time saved" number on the dashboard.
    public var typingWordsPerMinute: Int
    /// Keep the text of past dictations. Off still counts words and time for the dashboard.
    public var isHistoryEnabled: Bool
    /// How this device is labelled in synced stats; empty uses the computer's name.
    public var syncDeviceName: String
    /// The key that dictates while held.
    public var hotkey: Hotkey
    /// The language the user speaks.
    public var language: DictationLanguage
    /// Read the front window's text at the start of a dictation, so names on screen come out right.
    public var isScreenContextEnabled: Bool

    public static let defaults = Self(
        isMicBoostEnabled: true,
        inputDeviceUID: nil,
        vocabulary: ["Claude", "Claude Code", "Anthropic", "Opus", "Sonnet", "Haiku", "cmux", "SwiftUI"],
        syncedVocabulary: nil,
        overlayPosition: .bottomCenter,
        isCleanupEnabled: true,
        isSubscriptionEnabled: true,
        cleanup: .defaults,
        typingWordsPerMinute: 100,
        isHistoryEnabled: true,
        syncDeviceName: "",
        hotkey: .default,
        language: .english,
        isScreenContextEnabled: true
    )

    private init(
        isMicBoostEnabled: Bool,
        inputDeviceUID: String?,
        vocabulary: [String],
        syncedVocabulary: [String]?,
        overlayPosition: OverlayPosition,
        isCleanupEnabled: Bool,
        isSubscriptionEnabled: Bool,
        cleanup: CleanupOptions,
        typingWordsPerMinute: Int,
        isHistoryEnabled: Bool,
        syncDeviceName: String,
        hotkey: Hotkey,
        language: DictationLanguage,
        isScreenContextEnabled: Bool
    ) {
        self.isMicBoostEnabled = isMicBoostEnabled
        self.inputDeviceUID = inputDeviceUID
        self.vocabulary = vocabulary
        self.syncedVocabulary = syncedVocabulary
        self.overlayPosition = overlayPosition
        self.isCleanupEnabled = isCleanupEnabled
        self.isSubscriptionEnabled = isSubscriptionEnabled
        self.cleanup = cleanup
        self.typingWordsPerMinute = typingWordsPerMinute
        self.isHistoryEnabled = isHistoryEnabled
        self.syncDeviceName = syncDeviceName
        self.hotkey = hotkey
        self.language = language
        self.isScreenContextEnabled = isScreenContextEnabled
    }

    // missing keys fall back to the defaults, so adding a setting never wipes the saved ones
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = Self.defaults
        isMicBoostEnabled =
            try container.decodeIfPresent(Bool.self, forKey: .isMicBoostEnabled) ?? fallback.isMicBoostEnabled
        inputDeviceUID = try container.decodeIfPresent(String.self, forKey: .inputDeviceUID)
        vocabulary = try container.decodeIfPresent([String].self, forKey: .vocabulary) ?? fallback.vocabulary
        syncedVocabulary = try container.decodeIfPresent([String].self, forKey: .syncedVocabulary)
        overlayPosition =
            try container.decodeIfPresent(OverlayPosition.self, forKey: .overlayPosition)
            ?? fallback.overlayPosition
        isCleanupEnabled =
            try container.decodeIfPresent(Bool.self, forKey: .isCleanupEnabled) ?? fallback.isCleanupEnabled
        isSubscriptionEnabled =
            try container.decodeIfPresent(Bool.self, forKey: .isSubscriptionEnabled)
            ?? fallback.isSubscriptionEnabled
        cleanup = try container.decodeIfPresent(CleanupOptions.self, forKey: .cleanup) ?? fallback.cleanup
        typingWordsPerMinute =
            try container.decodeIfPresent(Int.self, forKey: .typingWordsPerMinute)
            ?? fallback.typingWordsPerMinute
        isHistoryEnabled =
            try container.decodeIfPresent(Bool.self, forKey: .isHistoryEnabled) ?? fallback.isHistoryEnabled
        syncDeviceName =
            try container.decodeIfPresent(String.self, forKey: .syncDeviceName) ?? fallback.syncDeviceName
        hotkey = try container.decodeIfPresent(Hotkey.self, forKey: .hotkey) ?? fallback.hotkey
        language = try container.decodeIfPresent(DictationLanguage.self, forKey: .language) ?? fallback.language
        isScreenContextEnabled =
            try container.decodeIfPresent(Bool.self, forKey: .isScreenContextEnabled)
            ?? fallback.isScreenContextEnabled
    }

    /// Adds a vocabulary term unless it's blank or already there (ignoring case).
    /// Returns whether it was added.
    @discardableResult
    public mutating func addVocabularyTerm(_ term: String) -> Bool {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        let isDuplicate = vocabulary.contains { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
        guard !trimmed.isEmpty, !isDuplicate else { return false }
        vocabulary.append(trimmed)
        return true
    }
}
