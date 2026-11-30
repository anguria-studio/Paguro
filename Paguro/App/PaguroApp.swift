import SwiftUI
import SwiftData
import PaguroCore
#if DIRECT_DISTRIBUTION
import Sparkle
#endif

@main
struct PaguroApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var appModel: AppModel

    private var appState: AppState { appModel.appState }

    #if DIRECT_DISTRIBUTION
    /// Owns the Sparkle updater for the app's lifetime: drives the
    /// "Check for Updates…" command and runs scheduled background checks.
    private let updaterController: SPUStandardUpdaterController
    #endif

    init() {
        let appModel = AppModel()
        _appModel = State(initialValue: appModel)
        #if DIRECT_DISTRIBUTION
        updaterController = SPUStandardUpdaterController(
            startingUpdater: AppCapabilities.selfUpdatesSupported,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
        #endif
        appModel.connect(to: appDelegate)
        appDelegate.incomingLinkServicesProvider = IncomingLinkServicesProvider {
            [weak appState = appModel.appState] url in
            appState?.receiveIncomingLink(url)
        }
    }

    var body: some Scene {
        Window("Paguro", id: "main") {
            ContentView()
                .environment(appState)
                .environment(appModel)
                .modelContainer(appState.modelContainer)
                .preferredColorScheme(appState.appearanceColorScheme)
                .modifier(MainWindowOpener(appDelegate: appDelegate))
                .onDisappear {
                    appModel.saveWindowState()
                }
        }
        .defaultSize(width: 1100, height: 700)
        .windowStyle(.hiddenTitleBar)
        .commands {
            // The custom credits keep the upstream source link visible.
            CommandGroup(replacing: .appInfo) {
                Button("About Paguro") {
                    NSApplication.shared.orderFrontStandardAboutPanel(
                        options: [.credits: Self.aboutCredits]
                    )
                }
            }

            #if DIRECT_DISTRIBUTION
            CommandGroup(after: .appInfo) {
                CheckForUpdatesView(updater: updaterController.updater)
            }
            #endif

            CommandGroup(replacing: .newItem) {
                Button("Add Service…") {
                    appState.showAddService = true
                }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(appState.isLocked)

                Button("Add Workspace…") {
                    appState.showAddSpace = true
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])

                Button("Open Link…") {
                    appState.beginOpeningLink()
                }
                .keyboardShortcut("o", modifiers: .command)
                .disabled(appState.isLocked)

                Button("Quick Switcher") {
                    appState.showQuickSwitcher.toggle()
                }
                .keyboardShortcut("k", modifiers: .command)

                Button("Open Notifications") {
                    appModel.openNotifications()
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(!appModel.canOpenNotifications)

                Divider()

                Button(appState.doNotDisturb ? "Turn Off Do Not Disturb" : "Do Not Disturb") {
                    appState.doNotDisturb.toggle()
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])

                Button("Lock Now") {
                    appState.lock()
                }
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(!appState.appLockEnabled)

                Button(MicrophoneMutePresentation.menuTitle(
                    activeCount: appState.webViewPool.activeMicrophoneCount
                )) {
                    appState.mediaPermissions.muteActiveMicrophones()
                }
                .keyboardShortcut("m", modifiers: [.command, .shift])
                .disabled(appState.webViewPool.activeMicrophoneCount == 0)
            }

            KeyboardShortcutCommands(
                selectedServiceID: Binding(
                    get: { appState.selectedServiceID },
                    set: {
                        appState.showAddService = false
                        appState.selectedServiceID = $0
                    }
                ),
                selectedSpaceID: Binding(
                    get: { appState.selectedSpaceID },
                    set: { appState.selectedSpaceID = $0 }
                ),
                getServicesForSpace: { spaceID in
                    servicesForSpace(spaceID)
                },
                getSpaces: {
                    allSpaces()
                }
            )

            CommandGroup(after: .toolbar) {
                Button("Back") {
                    appState.goBackInActiveService()
                }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(!appState.webViewState.canGoBack)

                Button("Forward") {
                    appState.goForwardInActiveService()
                }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(!appState.webViewState.canGoForward)

                Button("Reload") {
                    appState.reloadActiveService()
                }
                .keyboardShortcut("r", modifiers: .command)

                Divider()

                Button("Zoom In") {
                    appState.adjustActiveServiceZoom(by: 1.1)
                }
                .keyboardShortcut("=", modifiers: .command)

                Button("Zoom Out") {
                    appState.adjustActiveServiceZoom(by: 1.0 / 1.1)
                }
                .keyboardShortcut("-", modifiers: .command)

                Button("Actual Size") {
                    appState.resetActiveServiceZoom()
                }
                .keyboardShortcut("0", modifiers: .command)

                Divider()

                Button("Find…") {
                    appState.findInPageVisible = true
                }
                .keyboardShortcut("f", modifiers: .command)
            }
        }

        // "Dock only" removes the menu-bar item. When the user drags the item
        // off the menu bar, the preference follows: Paguro keeps the Dock icon
        // so the app stays reachable.
        MenuBarExtra(isInserted: Binding(
            get: { appModel.presenceController.mode.showsMenuBarItem },
            set: { inserted in
                let mode = appModel.presenceController.mode
                if !inserted, mode != .dock {
                    appModel.setPresenceMode(.dock)
                } else if inserted, mode == .dock {
                    appModel.setPresenceMode(.both)
                }
            }
        )) {
            MenuBarView()
                .environment(appState)
                .environment(appModel)
                .modelContainer(appState.modelContainer)
                .modifier(MainWindowOpener(appDelegate: appDelegate))
        } label: {
            MenuBarIconLabel(appState: appState)
                .modelContainer(appState.modelContainer)
        }
        .menuBarExtraStyle(.window)

        Settings {
            #if DIRECT_DISTRIBUTION
            SettingsView(updater: updaterController.updater)
                .environment(appState)
                .environment(appModel)
                .modelContainer(appState.modelContainer)
                .preferredColorScheme(appState.appearanceColorScheme)
            #else
            SettingsView()
                .environment(appState)
                .environment(appModel)
                .modelContainer(appState.modelContainer)
                .preferredColorScheme(appState.appearanceColorScheme)
            #endif
        }
    }

    @MainActor
    private func servicesForSpace(_ spaceID: UUID) -> [ServiceInstance] {
        // Route through AppState's implementation, which guards against
        // dangling links (reading `link.space`/`.service` on a deleted model
        // traps). This is called from keyboard shortcuts, so an unguarded copy
        // could crash on a keystroke.
        appState.servicesForSpace(spaceID)
    }

    @MainActor
    private func allSpaces() -> [Space] {
        let context = appState.modelContainer.mainContext
        let descriptor = FetchDescriptor<Space>(sortBy: [SortDescriptor(\.sortOrder)])
        do {
            return try context.fetch(descriptor)
        } catch {
            AppLogger.dataStore.error("Failed to fetch spaces: \(error.localizedDescription)")
            return []
        }
    }

    /// The size of the About panel credits.
    ///
    /// It keeps the readable floor that the rest of the app uses. AppKit takes
    /// a number here, so this cannot read the SwiftUI token directly.
    private static let aboutCreditsSize: CGFloat = 12

    /// Creates the credits text for the About panel.
    private static var aboutCredits: NSAttributedString {
        let centred = NSMutableParagraphStyle()
        centred.alignment = .center

        let credits = NSMutableAttributedString(
            string: "A native workspace for the web services that you use.\n\n",
            attributes: [
                .font: NSFont.systemFont(ofSize: aboutCreditsSize),
                .foregroundColor: NSColor.secondaryLabelColor,
                .paragraphStyle: centred
            ]
        )
        credits.append(
            NSAttributedString(
                string: "Based on Chorus",
                attributes: [
                    .font: NSFont.systemFont(ofSize: aboutCreditsSize),
                    .foregroundColor: NSColor.linkColor,
                    .link: UpstreamProjectLink.url,
                    .paragraphStyle: centred
                ]
            )
        )
        return credits
    }
}

/// Gives `AppDelegate` a way to open the main window scene.
///
/// AppKit can order an existing window forward on its own, but only SwiftUI
/// can build the window of a scene that the user closed. This modifier passes
/// the scene action to the delegate, so an external request — a notification
/// click, an island click, or the menu-bar window — reaches a visible window in
/// every window state.
///
/// The assignment repeats without harm, and both the main window and the
/// menu-bar window carry it. The menu-bar copy covers a login-item launch,
/// which closes the main window right after the launch and leaves the main
/// scene with no view that could make the assignment.
private struct MainWindowOpener: ViewModifier {
    let appDelegate: AppDelegate

    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.onAppear {
            appDelegate.openMainWindow = { openWindow(id: "main") }
        }
    }
}

// MARK: - Sparkle auto-update ("Check for Updates…" menu command)
//
// The direct distribution project enables updates. Development builds omit them.

#if DIRECT_DISTRIBUTION

/// Publishes whether the updater can currently check for updates, so the menu
/// item can enable/disable itself reactively.
@MainActor
final class CheckForUpdatesViewModel: ObservableObject {
    @Published var canCheckForUpdates = false
    @Published var automaticallyChecksForUpdates = false

    init(updater: SPUUpdater) {
        updater.publisher(for: \.canCheckForUpdates)
            .assign(to: &$canCheckForUpdates)
        updater.publisher(for: \.automaticallyChecksForUpdates)
            .assign(to: &$automaticallyChecksForUpdates)
    }
}

/// The "Check for Updates…" menu command. The intermediate view exists so the
/// disabled state binds correctly (a known SwiftUI menu quirk).
struct CheckForUpdatesView: View {
    @ObservedObject private var viewModel: CheckForUpdatesViewModel
    private let updater: SPUUpdater

    init(updater: SPUUpdater) {
        self.updater = updater
        self.viewModel = CheckForUpdatesViewModel(updater: updater)
    }

    var body: some View {
        Button("Check for Updates…", action: updater.checkForUpdates)
            .disabled(!viewModel.canCheckForUpdates)
    }
}
struct UpdateSettingsView: View {
    @StateObject private var model: CheckForUpdatesViewModel
    private let updater: SPUUpdater

    init(updater: SPUUpdater) {
        self.updater = updater
        _model = StateObject(wrappedValue: CheckForUpdatesViewModel(updater: updater))
    }

    var body: some View {
        Toggle("Automatically check for updates", isOn: Binding(
            get: { model.automaticallyChecksForUpdates },
            set: { updater.automaticallyChecksForUpdates = $0 }
        ))
        CheckForUpdatesView(updater: updater)
    }
}
#endif
