import PaguroCore
import SwiftData
import SwiftUI

struct IncomingLinkSheet: View {
    let presentationID: UUID

    @Environment(AppState.self) private var appState
    @Query private var services: [ServiceInstance]
    @State private var address = ""
    @State private var hasInvalidAddress = false
    @State private var selectedAccountID: UUID?
    @FocusState private var addressIsFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            // A lock can arrive while AppKit is still animating the sheet away.
            if !appState.isLocked, let presentation = appState.incomingLinks.presentation,
               presentation.id == presentationID {
                switch presentation.content {
                case .entry:
                    entry
                case let .review(url):
                    review(url)
                }
            }
        }
        .frame(width: 480)
        .background(IncomingLinkSheetWindow())
        .paguroSheetAppearance()
        .animation(nil, value: appState.isLocked)
    }

    private var entry: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Open Link")
                .font(.title2.weight(.semibold))
            TextField("Website address", text: $address, prompt: Text("https://example.com"))
                .textFieldStyle(.roundedBorder)
                .focused($addressIsFocused)
                .onChange(of: address) { hasInvalidAddress = false }
            if hasInvalidAddress {
                Text("Enter a valid HTTP or HTTPS address without a username or password.")
                    .font(.paguroCaption)
                    .foregroundStyle(.red)
            }
            actions(title: "Open Link", disabled: address.isEmpty) {
                if !appState.incomingLinks.submit(address, presentationID: presentationID) {
                    hasInvalidAddress = true
                    addressIsFocused = true
                }
            }
        }
        .padding(24)
        .onAppear { addressIsFocused = true }
    }

    private func review(_ url: URL) -> some View {
        let choices = WorkspaceStore.incomingLinkChoices(for: url, services: services)
        let selectedChoice = choices.first { $0.id == selectedAccountID }

        return VStack(alignment: .leading, spacing: 16) {
            Text(choices.isEmpty ? "No matching account" : "Choose an account")
                .font(.title2.weight(.semibold))
            Text(verbatim: IncomingLinkPolicy.addressString(for: url) ?? url.absoluteString)
                .font(.paguroBody)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)
            if !choices.isEmpty {
                List(choices, selection: $selectedAccountID) { choice in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(choice.label)
                        Text(choice.workspaceNames.joined(separator: ", "))
                            .font(.paguroCaption)
                            .foregroundStyle(.secondary)
                        if let warning = callWarning(for: choice.id) {
                            Text(warning)
                                .font(.paguroCaption)
                                .foregroundStyle(.orange)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .tag(choice.id)
                }
                .listStyle(.bordered)
                .frame(height: listHeight(for: choices))
            }
            actions(
                title: choices.isEmpty ? unmatchedTitle(for: url) : "Open Link",
                disabled: !choices.isEmpty && selectedChoice == nil
            ) {
                appState.incomingLinks.confirm(
                    selectedChoice?.id,
                    presentationID: presentationID,
                    displayedChoices: choices
                )
            }
        }
        .padding(24)
        .onChange(of: choices) { selectedAccountID = nil }
    }

    private func unmatchedTitle(for url: URL) -> String {
        DefaultBrowser.isPaguro(for: url) ? "Open in Paguro Window" : "Open in Default Browser"
    }

    private func callWarning(for accountID: UUID) -> LocalizedStringKey? {
        if appState.webViewPool.isCapturingMedia(accountID) {
            return "Camera or microphone in use. Opening a link can end a call."
        }
        guard appState.incomingLinks.presentation?.accountInCall == accountID else { return nil }
        return "Opening this link can end the current call."
    }

    private func listHeight(for choices: [IncomingLinkChoice]) -> CGFloat {
        let calls = choices.count { callWarning(for: $0.id) != nil }
        return min(CGFloat(choices.count * 47 + calls * 19 + 8), 220)
    }

    private func actions(title: String, disabled: Bool, open: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Spacer()
            Button("Cancel") { appState.incomingLinks.cancel(presentationID: presentationID) }
                .keyboardShortcut(.cancelAction)
            Button(title, action: open)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(disabled)
        }
    }
}

/// The link is disposable. Its sheet must allow Command-Q to reach AppDelegate.
struct IncomingLinkSheetWindow: NSViewRepresentable {
    func makeNSView(context: Context) -> SheetView { SheetView() }
    func updateNSView(_ view: SheetView, context: Context) {}

    final class SheetView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.preventsApplicationTerminationWhenModal = false
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
