import Foundation
import Observation
import PaguroCore

struct IncomingLinkChoice: Equatable, Identifiable {
    let id: UUID
    let label: String
    let workspaceNames: [String]
}

struct IncomingLinkPresentation: Identifiable {
    enum Content {
        case entry
        case review(URL)
    }

    let id: UUID
    let content: Content
    var accountInCall: UUID?
}

/// Coordinates incoming links and keeps deferred requests in memory.
@MainActor
@Observable
final class IncomingLinkFlow {
    private(set) var presentation: IncomingLinkPresentation?
    /// Open With has no error route of its own, so the main window reports it.
    private(set) var showsRefusal = false
    @ObservationIgnored private var pending: IncomingLinkPresentation.Content?
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private var isLocked = false
    @ObservationIgnored private var hasStopped = false

    @ObservationIgnored private(set) var callCheck: Task<Void, Never>?
    @ObservationIgnored private var checkingURL: URL?

    private let bringWindowForward: () -> Void
    private let canPresent: (_ ownsSheet: Bool) -> Bool
    private let choicesForURL: (URL) -> [IncomingLinkChoice]
    private let isCapturing: (UUID) -> Bool
    private let hasActiveCall: @MainActor (UUID) async -> Bool
    private let openInService: (UUID, URL) -> Void
    private let openInPaguroWindow: (URL) -> Void

    init(
        bringWindowForward: @escaping () -> Void,
        canPresent: @escaping (_ ownsSheet: Bool) -> Bool,
        choicesForURL: @escaping (URL) -> [IncomingLinkChoice],
        isCapturing: @escaping (UUID) -> Bool,
        hasActiveCall: @escaping @MainActor (UUID) async -> Bool,
        openInService: @escaping (UUID, URL) -> Void,
        openInPaguroWindow: @escaping (URL) -> Void
    ) {
        self.bringWindowForward = bringWindowForward
        self.canPresent = canPresent
        self.choicesForURL = choicesForURL
        self.isCapturing = isCapturing
        self.hasActiveCall = hasActiveCall
        self.openInService = openInService
        self.openInPaguroWindow = openInPaguroWindow
    }

    func start() {
        guard !hasStarted, !hasStopped else { return }
        hasStarted = true
        if pending != nil || showsRefusal { bringWindowForward() }
        resume()
    }

    func stop() {
        hasStopped = true
        cancelCallCheck()
        showsRefusal = false
        pending = nil
        presentation = nil
    }

    func setLocked(_ locked: Bool) {
        guard locked != isLocked, !hasStopped else { return }
        isLocked = locked
        if locked {
            // Keep one verified address and discard any unfinished text draft.
            if pending == nil {
                if let checkingURL {
                    pending = .review(checkingURL)
                } else if case let .review(url)? = presentation?.content {
                    pending = .review(url)
                }
            }
            cancelCallCheck()
            presentation = nil
        } else {
            resume()
        }
    }

    func receive(_ urls: [URL]) {
        guard !hasStopped else { return }
        guard urls.count == 1, let address = urls.first.flatMap(IncomingLinkPolicy.addressString),
              let url = IncomingLinkPolicy.validatedURL(address) else {
            showsRefusal = true
            if hasStarted { bringWindowForward() }
            return
        }
        showsRefusal = false
        enqueue(.review(url))
    }

    func dismissRefusal() {
        showsRefusal = false
    }

    func beginEntry() {
        // A link that waits behind another sheet keeps its place.
        guard !hasStopped, !isLocked, presentation == nil, pending == nil, callCheck == nil else { return }
        enqueue(.entry)
    }

    private func enqueue(_ request: IncomingLinkPresentation.Content) {
        if presentation == nil { cancelCallCheck() }
        pending = request
        if hasStarted { bringWindowForward() }
        resume()
    }

    func resume() {
        guard hasStarted, !hasStopped, !isLocked, presentation == nil,
              callCheck == nil, let request = pending, canPresent(false) else { return }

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
        cancelCallCheck()
        guard !choices.isEmpty else {
            presentation = nil
            openInPaguroWindow(url)
            return
        }
        guard choices.count == 1, let account = choices.first else {
            presentation = IncomingLinkPresentation(id: presentationID, content: .review(url))
            return
        }
        if isCapturing(account.id) {
            presentation = IncomingLinkPresentation(id: presentationID, content: .review(url), accountInCall: account.id)
            return
        }

        // A listen-only call can keep a peer connection open without capturing media.
        checkingURL = url
        callCheck = Task { [weak self, hasActiveCall] in
            guard !Task.isCancelled else { return }
            let connected = await hasActiveCall(account.id)
            guard !Task.isCancelled, let self else { return }
            self.callCheck = nil
            self.checkingURL = nil
            guard self.canPresent(self.presentation?.id == presentationID) else {
                if self.pending == nil { self.pending = .review(url) }
                self.presentation = nil
                return
            }

            let inCall = connected || self.isCapturing(account.id)
            let currentChoices = self.choicesForURL(url)
            if currentChoices.isEmpty {
                self.presentation = nil
                self.openInPaguroWindow(url)
            } else if !inCall && currentChoices == choices {
                self.presentation = nil
                self.openInService(account.id, url)
            } else {
                self.presentation = IncomingLinkPresentation(
                    id: presentationID, content: .review(url), accountInCall: inCall ? account.id : nil
                )
            }
        }
    }

    private func cancelCallCheck() {
        callCheck?.cancel()
        callCheck = nil
        checkingURL = nil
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
        } else if choiceID == nil, currentChoices.isEmpty {
            presentation = nil
            openInPaguroWindow(url)
        }
    }

    func cancel(presentationID: UUID) {
        guard presentation?.id == presentationID else { return }
        cancelCallCheck()
        presentation = nil
    }

    private func matchesPresentation(_ id: UUID) -> Bool {
        !hasStopped && !isLocked && presentation?.id == id
    }
}
