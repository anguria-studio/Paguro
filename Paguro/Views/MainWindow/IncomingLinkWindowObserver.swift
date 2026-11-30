import AppKit
import SwiftUI

/// Waits for the main window and for any attached sheet to close.
struct IncomingLinkWindowObserver: NSViewRepresentable {
    let appState: AppState

    func makeNSView(context: Context) -> ObserverView {
        ObserverView(appState: appState)
    }

    func updateNSView(_ nsView: ObserverView, context: Context) {}

    static func dismantleNSView(_ view: ObserverView, coordinator: ()) {
        view.detach()
    }

    final class ObserverView: NSView {
        private weak var appState: AppState?
        private weak var observedWindow: NSWindow?

        init(appState: AppState) {
            self.appState = appState
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) is unavailable")
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            detach()
            guard let window else { return }
            observedWindow = window
            let center = NotificationCenter.default
            for event in [
                NSWindow.didBecomeKeyNotification,
                NSWindow.didChangeOcclusionStateNotification,
                NSWindow.didDeminiaturizeNotification,
                NSWindow.didEndSheetNotification,
            ] {
                center.addObserver(self, selector: #selector(windowMayBeReady(_:)), name: event, object: window)
            }
            center.addObserver(
                self, selector: #selector(windowWillClose(_:)), name: NSWindow.willCloseNotification, object: window
            )
            reportWhenReady()
        }

        func detach() {
            NotificationCenter.default.removeObserver(self)
            guard let observedWindow else { return }
            self.observedWindow = nil
            appState?.incomingLinkWindowDidClose(observedWindow)
        }

        @objc private func windowMayBeReady(_ notification: Notification) {
            reportWhenReady()
        }

        @objc private func windowWillClose(_ notification: Notification) {
            guard let observedWindow else { return }
            appState?.incomingLinkWindowDidClose(observedWindow)
        }

        private func reportWhenReady() {
            // AppKit can post these events before finishing the window or sheet transition.
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.observedWindow, window.isVisible else { return }
                self.appState?.incomingLinkWindowDidBecomeAvailable(window)
            }
        }
    }
}
