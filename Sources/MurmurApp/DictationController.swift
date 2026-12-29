import AppKit
import MurmurCore
import MurmurServices
import Observation
import os

/// Runs one dictation at a time: hotkey -> mic -> Deepgram -> Claude cleanup -> paste or clipboard.
/// Owns the one `DictationState` the overlay and menu render.
@MainActor
@Observable
final class DictationController {
    private(set) var state: DictationState = .idle {
        didSet { hotkeys?.isRecording = state.isRecording }
    }
    /// Most recent mic levels (0...1), oldest first, for the voice bar.
    private(set) var levels = DictationController.silentLevels
    private(set) var isHotkeyActive = false

    private static let silentLevels = [Float](repeating: 0, count: AppConstants.Overlay.voiceBarCount)

    @ObservationIgnored private let settingsStore: SettingsStore
    @ObservationIgnored private let historyStore: HistoryStore
    // runs after each paste: the syncs, in the background
    @ObservationIgnored private let afterDelivery: @MainActor () -> Void
    @ObservationIgnored private let micGain = MicGain()
    @ObservationIgnored private let audio = AudioCapture()
    @ObservationIgnored private var gesture = HotkeyGesture()
    @ObservationIgnored private var active: ActiveDictation?
    // audio blocks of the current recording, logged on stop: 0 means the mic delivered nothing
    @ObservationIgnored private var capturedBlocks = 0
    // when the first block began: turns deepgram's word times into times of day
    @ObservationIgnored private var audioStart = Date.now
    // blocks that hit full scale: a high share means the mic boost distorts the voice
    @ObservationIgnored private var clippedBlocks = 0
    @ObservationIgnored private var errorResetTask: Task<Void, Never>?
    @ObservationIgnored private var hotkeys: HotkeyMonitor?
    @ObservationIgnored private var accessibilityObserver: (any NSObjectProtocol)?
    @ObservationIgnored private let logger = Logger(subsystem: Log.subsystem, category: "dictation")

    init(settingsStore: SettingsStore, historyStore: HistoryStore, afterDelivery: @escaping @MainActor () -> Void) {
        self.settingsStore = settingsStore
        self.historyStore = historyStore
        self.afterDelivery = afterDelivery
    }

    /// Called once at launch: undo a mic boost a crash left behind, ask for permissions,
    /// start listening for the dictation key.
    func activate() {
        micGain.restorePendingFromLastRun()
        Task { _ = await Permissions.requestMicrophone() }
        enableHotkey()
        accessibilityObserver = DistributedNotificationCenter.default().addObserver(
            forName: Permissions.accessibilityChangedNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in await self?.retryHotkeyAfterAccessibilityChange() }
        }
    }

    /// Installs the dictation key listener, prompting for Accessibility if it's missing.
    func enableHotkey() {
        startHotkey()
        if !isHotkeyActive {
            Permissions.promptForAccessibility()
        }
    }

    private func startHotkey() {
        let monitor = hotkeys ?? HotkeyMonitor { [weak self] event in self?.handle(event) }
        monitor.hotkey = settingsStore.settings.hotkey
        hotkeys = monitor
        isHotkeyActive = monitor.start()
    }

    /// Makes `hotkey` the dictation key, right away.
    func changeHotkey(to hotkey: Hotkey) {
        cancel()
        settingsStore.settings.hotkey = hotkey
        hotkeys?.hotkey = hotkey
        logger.notice("dictation key changed to key code \(hotkey.keyCode)")
    }

    /// Waits for the next single key and makes it the dictation key. `completion` gets the outcome
    /// (also a rejection or a cancel), so the caller can say what happened.
    func recordHotkey(completion: @escaping @MainActor (HotkeyRecording) -> Void) {
        guard let hotkeys, isHotkeyActive else {
            completion(.cancelled)
            return
        }
        cancel()
        hotkeys.record { [weak self] result in
            if case .recorded(let hotkey) = result {
                self?.changeHotkey(to: hotkey)
            }
            completion(result)
        }
    }

    func cancelHotkeyRecording() {
        hotkeys?.cancelRecording()
    }

    // the user just flipped some app's accessibility switch; if it was ours, start listening for the key
    // right away instead of waiting for a click in the menu
    private func retryHotkeyAfterAccessibilityChange() async {
        guard !isHotkeyActive else { return }
        // the trust flag lags the notification slightly
        try? await Task.sleep(for: .seconds(AppConstants.Hotkey.accessibilitySettleDelay))
        guard Permissions.isAccessibilityTrusted else { return }
        startHotkey()
    }

    /// Called on quit: never leave the mic boosted or a socket open.
    func shutdown() {
        cancel()
    }

    private func handle(_ event: HotkeyMonitor.Event) {
        let action: HotkeyAction =
            switch event {
            case .hotkeyDown(let time): gesture.hotkeyDown(at: time)
            case .hotkeyUp(let time): gesture.hotkeyUp(at: time)
            case .space: gesture.spaceDown()
            case .otherKey: gesture.otherKeyDown()
            }
        perform(action)
    }

    /// What an edit page asks for; `false` when it wasn't done.
    func handle(_ request: PageRequest) async -> Bool {
        switch request.action {
        case .start: await startLocked(on: request.page)
        case .finish: await finishLocked(on: request.page)
        case .cancel: await cancelRecording(on: request.page)
        }
    }

    /// `page` is ready and asks for a dictation: record hands free until the next press
    /// of the dictation key or until the page ends it. `false` when that page isn't in front or something is already being recorded.
    private func startLocked(on page: EditedPage) async -> Bool {
        // without the key there would be no way to stop it
        guard isHotkeyActive, let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
            await EditPage.inFront(pid: pid)?.page == page,
            gesture.startLocked() == .start
        else { return false }
        start()
        guard state.isRecording else { return false }
        perform(.lock)
        return true
    }

    /// Ends the locked dictation spoken over `page`, like a press of the dictation key.
    /// `false` when none is running or it belongs somewhere else.
    private func finishLocked(on page: EditedPage) async -> Bool {
        guard await isActive(on: page), gesture.stopLocked() == .stop else { return false }
        stop()
        return true
    }

    /// Throws away what is being recorded over `page` (its Discard button).
    /// `false` when nothing is, or it belongs somewhere else.
    private func cancelRecording(on page: EditedPage) async -> Bool {
        guard await isActive(on: page), state.isRecording else { return false }
        cancel()
        return true
    }

    private func isActive(on page: EditedPage) async -> Bool {
        guard let asked = active, await asked.editPage.value?.page == page else { return false }
        // another dictation can have begun while the page was looked up
        return active?.startedAt == asked.startedAt
    }

    private func perform(_ action: HotkeyAction) {
        switch action {
        case .start: start()
        case .lock: state = state.applying(.lock)
        case .stop: stop()
        case .cancel: cancel()
        case .none: break
        }
    }

    private func start() {
        guard state.applying(.start) != state else {
            // still finishing the previous dictation
            gesture.reset()
            return
        }
        guard let apiKey = Keychain.read(account: AppConstants.Keychain.deepgramAccount), !apiKey.isEmpty else {
            fail(.missingDeepgramKey)
            return
        }
        guard Permissions.isMicrophoneAuthorized else {
            fail(.microphoneDenied)
            return
        }
        do {
            try begin(apiKey: apiKey)
        } catch {
            fail(error)
        }
    }

    private func begin(apiKey: String) throws(DictationError) {
        errorResetTask?.cancel()
        let settings = settingsStore.settings
        let stream = DeepgramStream(apiKey: apiKey, language: settings.language)
        let session = CleanupSession(
            cleaner: makeCleaner(settings: settings),
            vocabulary: settings.vocabulary,
            appName: NSWorkspace.shared.frontmostApplication?.localizedName
        )
        let chosenDevice = settings.inputDeviceUID.flatMap(CoreAudioDevice.device(withUID:))
        if settings.isMicBoostEnabled, let device = chosenDevice ?? CoreAudioDevice.defaultInput() {
            micGain.boost(device: device)
        }
        capturedBlocks = 0
        clippedBlocks = 0
        try audio.start(device: chosenDevice) { [weak self] pcm, measure in
            stream.send(pcm)
            Task { @MainActor in self?.record(measure) }
        }
        let setup = Task { await connect(stream, session: session, settings: settings) }
        let forwarding = Task {
            var words: [SpokenWord] = []
            for await result in stream.results {
                words += result.words
                await session.add(result)
            }
            return words
        }
        active = ActiveDictation(
            stream: stream,
            session: session,
            setup: setup,
            forwarding: forwarding,
            editPage: findEditPage(),
            startedAt: .now
        )
        levels = Self.silentLevels
        state = state.applying(.start)
    }

    // looked up at the start, so the dictation still belongs to that page after switching windows
    private func findEditPage() -> Task<EditPage?, Never> {
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        return Task {
            guard let pid, let page = await EditPage.inFront(pid: pid) else { return nil }
            await page.started()
            return page
        }
    }

    // the mic is already running: its audio waits in the stream while the screen is read
    private func connect(_ stream: DeepgramStream, session: CleanupSession, settings: Settings) async {
        let screen =
            settings.isScreenContextEnabled
            ? await ScreenReader.context(vocabulary: settings.vocabulary, language: settings.language) : .empty
        await session.useScreen(screen.text)
        await stream.start(keyterms: settings.vocabulary + screen.terms)
    }

    private func makeCleaner(settings: Settings) -> (any ChunkCleaner)? {
        guard settings.isCleanupEnabled, settings.cleanup.hasWork else { return nil }
        let api = makeAPICleaner(options: settings.cleanup)
        guard settings.isSubscriptionEnabled,
            let subscription = SubscriptionCleaner(options: settings.cleanup, fallback: api)
        else { return api }
        Task { await subscription.prepare() }
        return subscription
    }

    private func makeAPICleaner(options: CleanupOptions) -> ClaudeCleaner? {
        guard let key = Keychain.read(account: AppConstants.Keychain.anthropicAccount), !key.isEmpty else {
            logger.info("cleanup is on but no claude key is set")
            return nil
        }
        return ClaudeCleaner(apiKey: key, options: options)
    }

}

// how a dictation ends
extension DictationController {
    private func stop() {
        guard state.isRecording else { return }
        state = state.applying(.stop)
        stopCapture()
        guard let active else {
            state = .idle
            return
        }
        self.active = nil
        let speakingSeconds = (ContinuousClock.now - active.startedAt) / .seconds(1)
        let blocks = capturedBlocks
        let clipped = clippedBlocks
        logger.notice("recording stopped after \(speakingSeconds) s: \(blocks) audio blocks, \(clipped) clipped")
        Task { await deliver(active, speakingSeconds: speakingSeconds) }
    }

    private func deliver(_ dictation: ActiveDictation, speakingSeconds: Double) async {
        // a very short dictation can stop before deepgram has even connected
        await dictation.setup.value
        do {
            try await dictation.stream.finish()
        } catch {
            await dictation.session.cancel()
            await dictation.editPage.value?.cancelled()
            fail(error)
            return
        }
        // every segment has reached the session once forwarding ends with the stream
        let words = await dictation.forwarding.value
        let transcript = await dictation.session.finish()
        guard !transcript.text.isEmpty else {
            await dictation.editPage.value?.cancelled()
            fail(.nothingHeard)
            return
        }
        let isHandedOver =
            await dictation.editPage.value?.deliver(text: transcript.text, words: words, audioStart: audioStart)
            ?? false
        // the board didn't take it (or it's a normal dictation): paste, so speech is never lost
        let outcome = isHandedOver ? .pasted : await TextInserter.insert(transcript.text)
        state = .idle
        historyStore.record(
            transcript,
            speakingSeconds: speakingSeconds,
            appName: NSWorkspace.shared.frontmostApplication?.localizedName,
            keepsText: settingsStore.settings.isHistoryEnabled
        )
        afterDelivery()
        if outcome == .copiedToClipboard {
            await Notifier.post(title: UserMessages.copiedTitle, body: UserMessages.copiedBody)
        }
    }

    private func cancel() {
        stopCapture()
        if let active {
            Task {
                await active.stream.cancel()
                await active.session.cancel()
                await active.editPage.value?.cancelled()
            }
        }
        active = nil
        gesture.reset()
        state = state.isRecording ? state.applying(.cancel) : state
    }

    private func stopCapture() {
        audio.stop()
        micGain.restore()
        levels = Self.silentLevels
    }

    private func fail(_ error: DictationError) {
        // only the error case name (e.g. nothingHeard), never text, so it's safe in the clear
        logger.error("dictation failed: \(String(describing: error), privacy: .public)")
        cancel()
        state = .failed(error)
        errorResetTask?.cancel()
        errorResetTask = Task {
            try? await Task.sleep(for: .seconds(AppConstants.Overlay.errorDisplayDuration))
            guard !Task.isCancelled, case .failed = state else { return }
            state = .idle
        }
    }

    private func record(_ measure: AudioBlockMeasure) {
        guard state.isRecording else { return }
        if capturedBlocks == 0 {
            audioStart = .now - measure.duration
        }
        capturedBlocks += 1
        if measure.isClipped {
            clippedBlocks += 1
        }
        levels.removeFirst()
        levels.append(measure.level)
    }
}

/// The pieces of the one dictation in progress, created and torn down together.
private struct ActiveDictation {
    let stream: DeepgramStream
    let session: CleanupSession
    /// Reads the screen, then connects Deepgram.
    let setup: Task<Void, Never>
    /// Moves Deepgram's segments into the cleanup session; ends when the stream ends,
    /// and collects when each word was said.
    let forwarding: Task<[SpokenWord], Never>
    /// The hero edit page this was started on, which gets the text instead of a paste.
    let editPage: Task<EditPage?, Never>
    let startedAt: ContinuousClock.Instant
}
