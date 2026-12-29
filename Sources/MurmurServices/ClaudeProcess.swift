import Foundation
import MurmurCore

/// One running `claude` command that waits for a single message, answers it and is gone.
final class ClaudeProcess: Sendable {
    private let process: Process
    private let input: FileHandle
    private let output: AsyncStream<Data>
    private let outputEnd: AsyncStream<Data>.Continuation

    /// `nil` when the command isn't installed.
    static var executable: URL? {
        AppConstants.Subscription.executablePaths
            .map { URL(filePath: NSString(string: $0).expandingTildeInPath) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    init(executable: URL, arguments: [String]) throws {
        let inputPipe = Pipe()
        let outputPipe = Pipe()
        let (stream, continuation) = AsyncStream.makeStream(of: Data.self)
        process = Process()
        input = inputPipe.fileHandleForWriting
        output = stream
        outputEnd = continuation
        process.executableURL = executable
        process.arguments = arguments
        // an empty folder, so no project's instructions are picked up
        process.currentDirectoryURL = try Self.emptyFolder()
        // only the basics: an api key or a terminal's variables would change how claude runs
        process.environment = ProcessInfo.processInfo.environment.filter {
            ["HOME", "USER", "TMPDIR"].contains($0.key)
        }
        .merging(["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]) { _, new in new }
        process.standardInput = inputPipe
        process.standardOutput = outputPipe
        process.standardError = FileHandle.nullDevice
        // writing to a process that already died must be an error, not a signal that ends murmur
        _ = fcntl(input.fileDescriptor, F_SETNOSIGPIPE, 1)
        outputPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                continuation.finish()
            } else {
                continuation.yield(data)
            }
        }
        try process.run()
    }

    deinit {
        stop()
    }

    /// The cleaned text, or `nil` when it failed, took longer than `timeout` or was cancelled.
    func ask(_ userMessage: String, timeout: TimeInterval) async -> String? {
        let deadline = Task {
            try await Task.sleep(for: .seconds(timeout))
            stop()
        }
        defer {
            deadline.cancel()
            stop()
        }
        return await withTaskCancellationHandler {
            do {
                try input.write(contentsOf: ClaudeCommand.inputLine(userMessage: userMessage))
                try input.close()
            } catch {
                return nil
            }
            return await readAnswer()
        } onCancel: {
            stop()
        }
    }

    func stop() {
        outputEnd.finish()
        if process.isRunning {
            process.terminate()
        }
    }

    private func readAnswer() async -> String? {
        let newline = UInt8(ascii: "\n")
        var buffer = Data()
        for await data in output {
            buffer.append(data)
            while let end = buffer.firstIndex(of: newline) {
                let line = Data(buffer[..<end])
                buffer.removeSubrange(...end)
                switch ClaudeCommand.answer(fromLine: line) {
                case .cleaned(let text): return text
                case .failed: return nil
                case nil: continue
                }
            }
        }
        return nil
    }

    private static func emptyFolder() throws -> URL {
        let folder = URL.applicationSupportDirectory
            .appending(path: Log.subsystem)
            .appending(path: AppConstants.Subscription.folderName)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}
