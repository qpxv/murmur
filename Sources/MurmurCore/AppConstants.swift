import Foundation

/// Single source of truth for every tunable number and identifier in the app.
/// Anything a second file needs goes here instead of being repeated.
public enum AppConstants {
    public enum Hotkey {
        /// An unlocked press shorter than this is treated as accidental and discarded.
        public static let minimumHold: TimeInterval = 0.3
        /// Wait after the system's "accessibility changed" broadcast before re-checking trust.
        public static let accessibilitySettleDelay: TimeInterval = 0.5
    }

    public enum Audio {
        /// What Deepgram receives: 16 kHz mono 16-bit PCM, plenty for speech.
        public static let sampleRate: Double = 16_000
        public static let channelCount: UInt32 = 1
        /// Frames per captured block at the hardware rate (~20 ms at 48 kHz): keeps latency and
        /// the voice bar responsive.
        public static let blockFrames: UInt32 = 1_024
        /// Loudness (dBFS) that maps to an empty / full voice bar.
        public static let silenceFloorDecibels: Float = -55
        public static let fullScaleDecibels: Float = -10
        /// A sample this close to full scale (1.0) counts as clipping.
        public static let clippingThreshold: Float = 0.99
        /// UID prefix of the private aggregate device core audio creates for a process's own
        /// audio engine; it shows up in the device list but isn't a microphone.
        public static let privateAggregateUIDPrefix = "CADefaultDeviceAggregate"
    }

    // the values live in shared/config.json, which the windows app reads too
    public enum Deepgram {
        private static let shared = SharedFiles.config.deepgram
        public static let listenURL = shared.listenURL
        public static let model = shared.model
        /// Deepgram's language codes for each `DictationLanguage`.
        public static let englishLanguageCode = shared.languages.english
        public static let germanLanguageCode = shared.languages.german
        /// How long to wait for the last words after asking Deepgram to finalize.
        public static let finalizeTimeout: TimeInterval = shared.finalizeTimeoutSeconds
    }

    // the values live in shared/config.json, which the windows app reads too
    public enum Cleanup {
        private static let shared = SharedFiles.config.cleanup
        public static let messagesURL = shared.messagesURL
        public static let model = shared.model
        public static let apiVersion = shared.apiVersion
        /// Enables `fallbacks: "default"`: a refused request is rerouted inside the same call.
        public static let fallbackBeta = shared.fallbackBeta
        /// Thinking can't be turned off on this model; low effort keeps it short.
        public static let effort = shared.effort
        /// Generous: thinking counts against it, and a 150-word chunk needs ~250 tokens of text.
        public static let maxTokens = shared.maxTokens
        /// A chunk closes at the next pause once it has this many words...
        public static let minChunkWords = shared.minChunkWords
        /// ...or right away at this many, pause or not.
        public static let maxChunkWords = shared.maxChunkWords
        /// Words of the previous chunk sent along as read-only context.
        public static let contextWords = shared.contextWords
        /// Per request. Chunks cleaned while you speak have time; the wait after stopping is capped below.
        public static let requestTimeout: TimeInterval = shared.requestTimeoutSeconds
        /// After you stop, how long to wait for cleanup before pasting raw text for unfinished chunks.
        public static let finishTimeout: TimeInterval = shared.finishTimeoutSeconds
    }

    /// Cleanup through the `claude` command on the user's subscription. Mac only: the windows
    /// laptop has no claude login, so this isn't in shared/config.json.
    public enum Subscription {
        public static let model = "claude-opus-5-6"
        public static let modelName = "Claude Opus 5.6"
        public static let executablePaths = [
            "/opt/homebrew/bin/claude", "~/.local/bin/claude", "/usr/local/bin/claude",
        ]
        /// The command runs in this empty folder inside Application Support.
        public static let folderName = "claude"
        /// Then the api takes over. Leaves it enough of `Cleanup.finishTimeout` to still answer.
        public static let timeout: TimeInterval = 4
    }

    // the values live in shared/config.json, which the windows app reads too
    public enum Screen {
        private static let shared = SharedFiles.config.screen
        /// Screen text sent to Claude is cut off after this many characters.
        public static let maxCharacters = shared.maxCharacters
        /// At most this many names from the screen are boosted in Deepgram.
        public static let maxKeyterms = shared.maxKeyterms
        /// Accessibility elements visited per read: a huge page stops here.
        public static let maxElements = shared.maxElements
        /// The read gives up after this long, so Deepgram never waits on a slow app.
        public static let readTimeout: TimeInterval = shared.readTimeoutSeconds
    }

    // the table names live in shared/config.json, which the windows app reads too
    public enum Sync {
        private static let shared = SharedFiles.config.sync
        /// Holds one row per dictation from every device: numbers only, never text.
        public static let dictationsTable = shared.dictationsTable
        /// Holds every device's vocabulary terms, removed ones kept as markers.
        public static let vocabularyTable = shared.vocabularyTable
        /// Neon's HTTPS SQL endpoint lives at this path on the database host.
        public static let endpointPath = "/sql"
        public static let connectionHeader = "Neon-Connection-String"
        public static let arrayModeHeader = "Neon-Array-Mode"
        public static let databaseSchemes: Set<String> = ["postgres", "postgresql"]
        public static let requestTimeout: TimeInterval = 15
    }

    public enum EditHandoff {
        /// The start of the edit page's title; the hero's folder name follows it.
        /// Same text as EDIT_TITLE_PREFIX in the websites repo (telegram-bot/shared/hero-edit.js).
        public static let titlePrefix = "Edit hero: "
        public static let boardOrigin = "https://winzerdesign-board.vercel.app"
        public static let url = boardOrigin + "/api/edit/voice"
        /// The same for a page review on localhost (free mode of the page comments); a random id follows it.
        /// Both match website-generator/scripts/lib/page-review-types.ts and page-review.mjs in the websites repo.
        public static let reviewTitlePrefix = "Edit page: "
        public static let relayOrigin = "http://localhost:4410"
        public static let relayURL = "http://127.0.0.1:4410/voice"
        /// Where an edit page asks for a dictation, on this Mac only: `POST /dictate/<name>`, for its
        /// end: `POST /finish/<name>`, and to throw it away: `POST /cancel/<name>`. Same port and paths as in the websites repo (board/lib/murmur.ts
        /// and website-generator/scripts/lib/page-review.mjs).
        public static let startPort: UInt16 = 47_831
        public static let startPath = "/dictate/"
        public static let finishPath = "/finish/"
        public static let cancelPath = "/cancel/"
        public static let maxStartRequestBytes = 16_384
        public static let requestTimeout: TimeInterval = 15
        /// How long a window may take to say its title.
        public static let titleTimeout: Float = 0.5
        public static let millisecondsPerSecond: Double = 1_000
    }

    public enum Paste {
        /// Time the target app gets to read the pasteboard before the old clipboard returns.
        public static let clipboardRestoreDelay: TimeInterval = 0.8
        /// Time a Chromium app gets to build its accessibility tree after Murmur first asks for it.
        public static let accessibilityWarmupDelay: TimeInterval = 0.25
    }

    public enum Overlay {
        /// How long an error stays visible in the pill before it returns to idle.
        public static let errorDisplayDuration: TimeInterval = 3
        /// Number of bars in the voice bar, and therefore how many recent levels are kept.
        public static let voiceBarCount = 14
    }

    public enum Storage {
        public static let settingsKey = "settings.v1"
        public static let pendingMicRestoreKey = "micGain.pendingRestore.v1"
    }

    public enum Keychain {
        public static let deepgramAccount = "deepgram-api-key"
        public static let anthropicAccount = "anthropic-api-key"
        public static let neonAccount = "neon-database-url"
        public static let heroEditAccount = "hero-edit-secret"
    }
}
