/// Cleans one dictated chunk. Never throws: `nil` means the caller keeps the raw text.
public protocol ChunkCleaner: Sendable {
    func clean(_ userMessage: String) async -> String?
    /// The dictation is over, no more chunks are coming.
    func close() async
}
