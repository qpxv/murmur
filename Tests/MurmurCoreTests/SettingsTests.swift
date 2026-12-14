import Foundation
import MurmurCore
import Testing

struct SettingsTests {
    @Test func roundTripsThroughJSON() throws {
        var settings = Settings.defaults
        settings.isMicBoostEnabled = false
        settings.inputDeviceUID = "BuiltInMicrophoneDevice"
        settings.vocabulary = ["Murmur"]
        settings.syncedVocabulary = ["Murmur", "Neon"]
        settings.overlayPosition = .topRight
        settings.isCleanupEnabled = false
        settings.cleanup.style = .casual
        settings.cleanup.removesStutters = false
        settings.typingWordsPerMinute = 65
        settings.isHistoryEnabled = false
        settings.syncDeviceName = "Mia's Mac"
        settings.hotkey = Hotkey(keyCode: Hotkey.KeyCode.rightOption)
        settings.language = .german
        settings.isScreenContextEnabled = false
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(Settings.self, from: data) == settings)
    }

    @Test func missingKeysFallBackToDefaults() throws {
        let saved = Data(#"{"isMicBoostEnabled": false}"#.utf8)
        let settings = try JSONDecoder().decode(Settings.self, from: saved)
        var expected = Settings.defaults
        expected.isMicBoostEnabled = false
        #expect(settings == expected)
        #expect(settings.hotkey == Hotkey(keyCode: Hotkey.KeyCode.rightShift))
        #expect(settings.language == .english)
        #expect(settings.isScreenContextEnabled)
        #expect(settings.syncedVocabulary == nil)
    }

    @Test func savedFnStaysFnAfterTheDefaultChanged() throws {
        let saved = Data(#"{"hotkey": {"keyCode": 63}}"#.utf8)
        #expect(try JSONDecoder().decode(Settings.self, from: saved).hotkey == .function)
    }

    @Test func addsTrimmedNewTerm() {
        var settings = Settings.defaults
        settings.vocabulary = ["Claude"]
        let wasAdded = settings.addVocabularyTerm("  Murmur \n")
        #expect(wasAdded)
        #expect(settings.vocabulary == ["Claude", "Murmur"])
    }

    @Test func rejectsDuplicateIgnoringCase() {
        var settings = Settings.defaults
        settings.vocabulary = ["Claude Code"]
        let wasAdded = settings.addVocabularyTerm("claude code")
        #expect(!wasAdded)
        #expect(settings.vocabulary == ["Claude Code"])
    }

    @Test func rejectsBlankTerm() {
        var settings = Settings.defaults
        settings.vocabulary = []
        let wasAdded = settings.addVocabularyTerm("   ")
        #expect(!wasAdded)
        #expect(settings.vocabulary.isEmpty)
    }
}
