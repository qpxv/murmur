import Foundation
import MurmurCore
import Network
import os

/// Lets an edit page start a dictation once it's ready and end it again, so no key has to be pressed.
/// Reachable from this Mac only, and only the board's pages and the local relay are answered with more than a refusal.
/// Waiting costs nothing: the system wakes it up when a page connects.
@MainActor
public final class EditStartListener {
    private nonisolated static let logger = Logger(subsystem: Log.subsystem, category: "edit")

    private let onRequest: @MainActor (_ request: PageRequest) async -> Bool
    private var listener: NWListener?

    /// `onRequest` gets what a page asks for and says whether it was done.
    public init(onRequest: @escaping @MainActor (_ request: PageRequest) async -> Bool) {
        self.onRequest = onRequest
    }

    public func start() {
        guard listener == nil, let port = NWEndpoint.Port(rawValue: AppConstants.EditHandoff.startPort) else { return }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: port)
        // a relaunch must not wait for the old connections to time out
        parameters.allowLocalEndpointReuse = true
        do {
            let listener = try NWListener(using: parameters)
            listener.stateUpdateHandler = { state in
                guard case .failed(let error) = state else { return }
                Self.logger.error("start listener failed: \(error.localizedDescription, privacy: .public)")
            }
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in self?.receive(on: connection, after: Data()) }
            }
            listener.start(queue: .main)
            self.listener = listener
        } catch {
            Self.logger.error("start listener failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // the head can arrive in pieces
    private func receive(on connection: NWConnection, after earlier: Data) {
        if earlier.isEmpty {
            connection.start(queue: .main)
        }
        let limit = AppConstants.EditHandoff.maxStartRequestBytes
        connection.receive(minimumIncompleteLength: 1, maximumLength: limit) { [weak self] data, _, isDone, error in
            Task { @MainActor in
                guard let self, let data, error == nil else { return connection.cancel() }
                let head = earlier + data
                if EditHandoff.isWholeHead(head) {
                    await self.answer(head, on: connection)
                } else if isDone || head.count >= limit {
                    connection.cancel()
                } else {
                    self.receive(on: connection, after: head)
                }
            }
        }
    }

    private func answer(_ head: Data, on connection: NWConnection) async {
        let request = EditHandoff.pageRequest(head: head)
        var isDone = false
        if let request {
            isDone = await onRequest(request)
        }
        let action = request.map { String(describing: $0.action) } ?? "something else"
        Self.logger.notice("edit page asked for \(action, privacy: .public), done: \(isDone)")
        let response = EditHandoff.response(isDone: isDone)
        connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
    }
}
