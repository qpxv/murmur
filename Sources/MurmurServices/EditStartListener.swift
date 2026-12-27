import Foundation
import MurmurCore
import Network
import os

/// Lets an edit page ask for a dictation once it's ready, so no key has to be pressed.
/// Reachable from this Mac only, and only the board's pages and the local relay are answered with more than a refusal.
/// Waiting costs nothing: the system wakes it up when a page connects.
@MainActor
public final class EditStartListener {
    private nonisolated static let logger = Logger(subsystem: Log.subsystem, category: "edit")

    private let onRequest: @MainActor (_ page: EditedPage) async -> Bool
    private var listener: NWListener?

    /// `onRequest` gets the page that asks and says whether a dictation started.
    public init(onRequest: @escaping @MainActor (_ page: EditedPage) async -> Bool) {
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
        var hasStarted = false
        if let page = EditHandoff.pageToStart(requestHead: head) {
            hasStarted = await onRequest(page)
        }
        Self.logger.notice("edit page asked for a dictation, started: \(hasStarted)")
        let response = EditHandoff.startResponse(hasStarted: hasStarted)
        connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
    }
}
