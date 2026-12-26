import AppKit
import MurmurServices
import SwiftUI

@main
struct MurmurApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("Murmur", systemImage: "waveform") {
            MenuContent(dictation: appDelegate.dictation, settingsStore: appDelegate.settingsStore)
        }
        Window("Murmur", id: MainWindow.id) {
            MainWindow(
                dictation: appDelegate.dictation,
                settingsStore: appDelegate.settingsStore,
                historyStore: appDelegate.historyStore,
                statsSync: appDelegate.statsSync,
                vocabularySync: appDelegate.vocabularySync
            )
        }
        .modelContainer(appDelegate.historyStore.container)
        // opened from the menu bar, never on its own at launch
        .defaultLaunchBehavior(.suppressed)
    }
}

/// Owns the long-lived objects and wires them up at launch.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let settingsStore: SettingsStore
    let historyStore: HistoryStore
    let statsSync: StatsSyncController
    let vocabularySync: VocabularySyncController
    let dictation: DictationController
    private var overlay: OverlayPanelController?
    private var editStart: EditStartListener?

    override init() {
        let settingsStore = SettingsStore()
        let historyStore = HistoryStore()
        let statsSync = StatsSyncController(historyStore: historyStore, settingsStore: settingsStore)
        let vocabularySync = VocabularySyncController(settingsStore: settingsStore)
        self.settingsStore = settingsStore
        self.historyStore = historyStore
        self.statsSync = statsSync
        self.vocabularySync = vocabularySync
        self.dictation = DictationController(settingsStore: settingsStore, historyStore: historyStore) {
            // in the background: the paste already happened, sync never holds it up
            Task { await statsSync.uploadPending() }
            Task { await vocabularySync.sync() }
        }
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        dictation.activate()
        editStart = EditStartListener { [dictation] hero in await dictation.startLocked(onEditPageOf: hero) }
        editStart?.start()
        overlay = OverlayPanelController(dictation: dictation, settingsStore: settingsStore)
        Task { await Notifier.requestAuthorization() }
        // dictations made while offline go up now
        Task { await statsSync.uploadPending() }
        // terms added on another device while this mac was off
        Task { await vocabularySync.sync() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        dictation.shutdown()
    }
}
