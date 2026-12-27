import AppKit
import ApplicationServices
import Carbon.HIToolbox
import MurmurCore
import os

/// The page being edited in the front browser window, when there is one: dictations started there go
/// straight to the board (a hero) or the local relay (a review on localhost) instead of being pasted. Logs status and timing, never the text or the secret.
public struct EditPage: Sendable {
    private static let successStatus = 200
    private static let logger = Logger(subsystem: Log.subsystem, category: "edit")

    /// Identifies this dictation in every message about it.
    private let dictation = UUID()
    public let page: EditedPage
    /// Only the board needs one.
    private let secret: String?
    private let browser: pid_t

    /// The edit page in front right now, or `nil` when the front window is anything else or the
    /// board's secret isn't set up. Reads one window title off the main thread (a hung app answers late).
    @concurrent
    public static func inFront(pid: pid_t) async -> Self? {
        guard let title = frontWindowTitle(pid: pid),
            let page = EditHandoff.page(fromWindowTitle: title)
        else { return nil }
        switch page.kind {
        case .review:
            return Self(page: page, secret: nil, browser: pid)
        case .hero:
            guard let secret = Keychain.read(account: AppConstants.Keychain.heroEditAccount), !secret.isEmpty
            else { return nil }
            return Self(page: page, secret: secret, browser: pid)
        }
    }

    private init(page: EditedPage, secret: String?, browser: pid_t) {
        self.page = page
        self.secret = secret
        self.browser = browser
    }

    /// Tells the receiver (a send that is counting down waits) and the page that the microphone is on.
    public func started() async {
        signal(kVK_F19)
        await post("started") { try EditHandoff.startedBody(hero: page.name, dictation: dictation) }
    }

    public func cancelled() async {
        await post("cancelled") { try EditHandoff.cancelledBody(hero: page.name, dictation: dictation) }
        signal(kVK_F20)
    }

    /// Hands the dictation over. `false` when it didn't arrive, so the caller can paste it instead.
    public func deliver(text: String, words: [SpokenWord], audioStart: Date) async -> Bool {
        let hasArrived = await post("spoken") {
            try EditHandoff.spokenBody(
                hero: page.name,
                dictation: dictation,
                text: text,
                words: words,
                audioStart: audioStart
            )
        }
        signal(kVK_F20)
        return hasArrived
    }

    @discardableResult
    private func post(_ label: String, body: () throws -> Data) async -> Bool {
        guard let url = URL(string: page.kind.voiceURL) else { return false }
        let started = ContinuousClock.now
        do {
            var request = URLRequest(url: url, timeoutInterval: AppConstants.EditHandoff.requestTimeout)
            request.httpMethod = "POST"
            request.httpBody = try body()
            request.setValue("application/json", forHTTPHeaderField: "content-type")
            if let secret {
                request.setValue("Bearer \(secret)", forHTTPHeaderField: "authorization")
            }
            let (_, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let duration = Int((ContinuousClock.now - started) / .milliseconds(1))
            Self.logger.notice("\(label, privacy: .public) \(status) in \(duration) ms")
            return status == Self.successStatus
        } catch {
            Self.logger.error("\(label, privacy: .public) failed: \(error.localizedDescription)")
            return false
        }
    }

    // a key no keyboard here has, straight to the browser: the page asks for the words when it
    // arrives, so it never has to poll
    private func signal(_ keyCode: Int) {
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(keyCode), keyDown: isDown)
            // the dictation key can still be held
            event?.flags = []
            event?.postToPid(browser)
        }
    }

    private static func frontWindowTitle(pid: pid_t) -> String? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, AppConstants.EditHandoff.titleTimeout)
        guard let window = attribute(app, kAXFocusedWindowAttribute),
            CFGetTypeID(window) == AXUIElementGetTypeID()
        else { return nil }
        return attribute(unsafeDowncast(window, to: AXUIElement.self), kAXTitleAttribute) as? String
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(element, name as CFString, &value)
        return value
    }
}
