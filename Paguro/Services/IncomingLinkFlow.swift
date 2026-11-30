import Foundation
import Observation
import PaguroCore

struct IncomingLinkChoice: Equatable, Identifiable {
    let id: UUID
    let label: String
    let workspaceNames: [String]
    let homeURL: URL
}

struct IncomingLinkPresentation: Identifiable {
    enum Content {
        case entry
        case review(URL)
    }

    let id: UUID
    let content: Content
}

/// Coordinates incoming links and keeps deferred requests in memory.
@MainActor
@Observable
final class IncomingLinkFlow {
    private(set) var presentation: IncomingLinkPresentation?
    @ObservationIgnored private var pending: IncomingLinkPresentation.Content?
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private var isLocked = false
    @ObservationIgnored private var hasStopped = false

    private let bringWindowForward: () -> Void
    private let canPresent: () -> Bool
    private let choicesForURL: (URL) -> [IncomingLinkChoice]
    private let openInService: (UUID, URL) -> Void
    let defaultBrowserForURL: (URL) -> URL?
    private let openInBrowser: (URL, URL) -> Void

    init(
        bringWindowForward: @escaping () -> Void,
        canPresent: @escaping () -> Bool,
        choicesForURL: @escaping (URL) -> [IncomingLinkChoice],
        openInService: @escaping (UUID, URL) -> Void,
        defaultBrowserForURL: @escaping (URL) -> URL?,
        openInBrowser: @escaping (URL, URL) -> Void
    ) {
        self.bringWindowForward = bringWindowForward
        self.canPresent = canPresent
        self.choicesForURL = choicesForURL
        self.openInService = openInService
        self.defaultBrowserForURL = defaultBrowserForURL
        self.openInBrowser = openInBrowser
    }

    func start() {
        guard !hasStarted, !hasStopped else { return }
        hasStarted = true
        if pending != nil { bringWindowForward() }
        resume()
    }

    func stop() {
        hasStopped = true
        pending = nil
        presentation = nil
    }

    func setLocked(_ locked: Bool) {
        guard locked != isLocked, !hasStopped else { return }
        isLocked = locked
        if locked {
            // Keep one verified address and discard any unfinished text draft.
            if pending == nil, case let .review(url)? = presentation?.content {
                pending = .review(url)
            }
            presentation = nil
        } else {
            resume()
        }
    }

    func receive(_ url: URL) {
        guard !hasStopped, let url = IncomingLinkPolicy.validatedURL(url.absoluteString) else { return }
        enqueue(.review(url))
    }

    func beginEntry() {
        guard !hasStopped, !isLocked, presentation == nil else { return }
        enqueue(.entry)
    }

    private func enqueue(_ request: IncomingLinkPresentation.Content) {
        pending = request
        if hasStarted { bringWindowForward() }
        resume()
    }

    func resume() {
        guard hasStarted, !hasStopped, !isLocked, presentation == nil,
              let request = pending, canPresent() else { return }

        pending = nil
        switch request {
        case .entry:
            presentation = IncomingLinkPresentation(id: UUID(), content: .entry)
        case let .review(url):
            resolve(url, presentationID: UUID())
        }
    }

    func submit(_ input: String, presentationID: UUID) -> Bool {
        guard matchesPresentation(presentationID), case .entry? = presentation?.content,
              let url = IncomingLinkPolicy.validatedURL(input) else { return false }

        resolve(url, presentationID: presentationID)
        return true
    }

    private func resolve(_ url: URL, presentationID: UUID) {
        let choices = choicesForURL(url)
        if choices.count == 1, let choice = choices.first {
            presentation = nil
            openInService(choice.id, url)
        } else {
            presentation = IncomingLinkPresentation(id: presentationID, content: .review(url))
        }
    }

    func confirm(
        _ choiceID: UUID?,
        presentationID: UUID,
        displayedChoices: [IncomingLinkChoice]
    ) {
        guard matchesPresentation(presentationID), case let .review(url)? = presentation?.content else { return }

        let currentChoices = choicesForURL(url)
        // The account list can change while the user reads the sheet.
        guard currentChoices == displayedChoices else { return }

        if let choiceID, currentChoices.contains(where: { $0.id == choiceID }) {
            presentation = nil
            openInService(choiceID, url)
        } else if choiceID == nil, currentChoices.isEmpty, let browser = defaultBrowserForURL(url) {
            presentation = nil
            openInBrowser(url, browser)
        }
    }

    func cancel(presentationID: UUID) {
        guard presentation?.id == presentationID else { return }
        presentation = nil
    }

    private func matchesPresentation(_ id: UUID) -> Bool {
        !hasStopped && !isLocked && presentation?.id == id
    }
}
