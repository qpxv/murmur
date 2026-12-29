import Foundation
import MurmurCore

/// Cleans one dictation chunk by chunk while the user is still talking. Segments come in from
/// Deepgram; a closed chunk waits until the next words arrive, then goes to Claude with both
/// the words before and after it as context, so sentences split across chunks still read as
/// one. `finish()` sends what's left, waits a bounded time for the requests in flight and
/// assembles the result.
public actor CleanupSession {
    private struct WaitingChunk {
        let number: Int
        let raw: String
        let previous: String
    }

    private let cleaner: (any ChunkCleaner)?
    // the screen is filled in once read, before deepgram connects, so before the first chunk
    private var context: CleanupContext

    private var chunker = Chunker()
    private var assembler = TranscriptAssembler()
    // closed, but not sent yet: waiting for the words that follow it
    private var waiting: WaitingChunk?
    private var requests: [Task<Void, Never>] = []
    private var inFlight = 0
    private var finishWaiter: CheckedContinuation<Void, Never>?

    /// `cleaner` is `nil` when cleanup is off or there is no way to reach Claude: chunks then stay raw.
    public init(cleaner: (any ChunkCleaner)?, vocabulary: [String], appName: String?) {
        self.cleaner = cleaner
        context = CleanupContext(vocabulary: vocabulary, appName: appName, screen: "")
    }

    /// The screen text Claude gets as context with every chunk.
    public func useScreen(_ text: String) {
        context.screen = text
    }

    public func add(_ result: DeepgramMessages.FinalResult) {
        if !result.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            sendWaiting(followedBy: result.transcript)
        }
        guard let chunk = chunker.add(result.transcript, isPause: result.isPause) else { return }
        hold(chunk)
    }

    public func finish() async -> DictationTranscript {
        if let rest = chunker.flush() {
            sendWaiting(followedBy: rest)
            hold(rest)
        }
        sendWaiting(followedBy: "")
        if inFlight > 0 {
            await waitForRequests()
        }
        requests.forEach { $0.cancel() }
        await cleaner?.close()
        return DictationTranscript(
            text: assembler.text,
            rawText: assembler.rawText,
            wasCleaned: assembler.hasCleanedText
        )
    }

    public func cancel() async {
        requests.forEach { $0.cancel() }
        await cleaner?.close()
        resumeFinishWaiter()
    }

    private func hold(_ raw: String) {
        let previous = assembler.lastRawWords(AppConstants.Cleanup.contextWords)
        let number = assembler.addChunk(raw)
        waiting = WaitingChunk(number: number, raw: raw, previous: previous)
    }

    private func sendWaiting(followedBy next: String) {
        guard let chunk = waiting else { return }
        waiting = nil
        guard let cleaner else { return }
        let message = CleanupPrompt.userMessage(
            transcript: chunk.raw,
            previous: chunk.previous,
            next: Chunker.firstWords(of: next, count: AppConstants.Cleanup.contextWords),
            context: context
        )
        inFlight += 1
        requests.append(
            Task {
                let cleaned = await cleaner.clean(message)
                chunkFinished(chunk.number, cleaned: cleaned)
            }
        )
    }

    private func chunkFinished(_ number: Int, cleaned: String?) {
        if let cleaned {
            assembler.setCleaned(cleaned, forChunk: number)
        }
        inFlight -= 1
        if inFlight == 0 {
            resumeFinishWaiter()
        }
    }

    // waits for every request, but never longer than the finish timeout: whatever isn't back
    // by then is pasted raw
    private func waitForRequests() async {
        await withCheckedContinuation { continuation in
            finishWaiter = continuation
            Task {
                try? await Task.sleep(for: .seconds(AppConstants.Cleanup.finishTimeout))
                self.resumeFinishWaiter()
            }
        }
    }

    private func resumeFinishWaiter() {
        finishWaiter?.resume()
        finishWaiter = nil
    }
}
