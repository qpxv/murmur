import Foundation
import MurmurCore
import os

/// Cleans chunks through the `claude` command, on the user's Claude subscription. Lives as long as
/// one dictation: a process is started ahead of every chunk, so none of them waits for the launch,
/// and `close()` ends the last unused one, so nothing runs between dictations.
/// The first failure (usage limit, signed out, too slow) hands the rest of the dictation to the API.
public actor SubscriptionCleaner: ChunkCleaner {
    private let executable: URL
    private let arguments: [String]
    private let fallback: ClaudeCleaner?
    private let logger = Logger(subsystem: Log.subsystem, category: "cleanup")

    private var ready: ClaudeProcess?
    private var isClosed = false
    private var hasFailed = false

    /// `nil` when the `claude` command isn't installed.
    public init?(options: CleanupOptions, fallback: ClaudeCleaner?) {
        guard let executable = ClaudeProcess.executable else { return nil }
        self.executable = executable
        self.arguments = ClaudeCommand.arguments(system: CleanupPrompt.system(for: options))
        self.fallback = fallback
    }

    /// Starts the process for the next chunk, unless one is already waiting.
    public func prepare() {
        guard !isClosed, !hasFailed, ready == nil else { return }
        ready = launch()
    }

    public func clean(_ userMessage: String) async -> String? {
        guard !hasFailed, let process = ready ?? launch() else {
            return await fallback?.clean(userMessage)
        }
        ready = nil
        prepare()
        let started = ContinuousClock.now
        let cleaned = await process.ask(userMessage, timeout: AppConstants.Subscription.timeout)
        guard !Task.isCancelled else { return nil }
        let milliseconds = Int((ContinuousClock.now - started) / .milliseconds(1))
        if let cleaned {
            logger.notice("cleanup on the subscription in \(milliseconds) ms")
            return cleaned
        }
        logger.error("cleanup on the subscription failed after \(milliseconds) ms, using the api")
        hasFailed = true
        dropReady()
        return await fallback?.clean(userMessage)
    }

    public func close() {
        isClosed = true
        dropReady()
    }

    private func dropReady() {
        ready?.stop()
        ready = nil
    }

    private func launch() -> ClaudeProcess? {
        do {
            return try ClaudeProcess(executable: executable, arguments: arguments)
        } catch {
            logger.error("claude didn't start: \(error.localizedDescription)")
            return nil
        }
    }
}
