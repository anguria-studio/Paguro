import AppKit
import SwiftData
import WebKit
import XCTest
@testable import Paguro

@MainActor
final class IncomingLinkFlowTests: XCTestCase {
    func testBundleOffersOpenWithForBothWebSchemes() throws {
        let types = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]])
        let viewer = types.first { ($0["CFBundleTypeRole"] as? String) == "Viewer" }
        XCTAssertEqual(Set(try XCTUnwrap(viewer?["CFBundleURLSchemes"] as? [String])), ["http", "https"])
    }

    func testPaguroRecognizesItselfAsTheDefaultBrowser() {
        XCTAssertTrue(DefaultBrowser.isPaguro(applicationURL: Bundle.main.bundleURL))
        XCTAssertFalse(DefaultBrowser.isPaguro(applicationURL: URL(filePath: "/Applications/Missing Browser.app")))
        XCTAssertFalse(DefaultBrowser.isPaguro(for: URL(string: "mailto:person@example.com")!))
    }

    func testOpenWithBeforeLaunchWaitsForStart() async throws {
        let routing = RoutingFixture()
        routing.choices = [makeChoice("Personal")]
        let link = try XCTUnwrap(URL(string: "https://github.com/anguria-studio/Paguro"))
        let delegate = AppDelegate()
        delegate.incomingLinks = routing.flow
        delegate.application(NSApplication.shared, open: [link])
        XCTAssertTrue(routing.openedServiceURLs.isEmpty)
        routing.flow.start()
        await routing.flow.callCheck?.value
        XCTAssertEqual(routing.openedServiceURLs, [link])
    }

    func testOpenWithReportsAnythingExceptOneValidWebLink() async throws {
        let link = try XCTUnwrap(URL(string: "https://github.com/anguria-studio/Paguro"))
        for urls in [[link, link], [URL(filePath: "/tmp/example")]] {
            let routing = RoutingFixture()
            routing.choices = [makeChoice("Personal")]
            let delegate = AppDelegate()
            delegate.incomingLinks = routing.flow
            delegate.application(NSApplication.shared, open: urls)
            XCTAssertEqual(routing.windowRequests, 0)
            routing.flow.start()
            XCTAssertTrue(routing.flow.showsRefusal)
            XCTAssertEqual(routing.windowRequests, 1)
            XCTAssertTrue(routing.openedServiceURLs.isEmpty)

            routing.flow.receive([link])
            await routing.flow.callCheck?.value
            XCTAssertFalse(routing.flow.showsRefusal)
            XCTAssertEqual(routing.openedServiceURLs, [link])
        }
    }

    func testOneMatchDuringACallNeedsAChoice() throws {
        let routing = RoutingFixture()
        let account = makeChoice("Work")
        let link = try XCTUnwrap(URL(string: "https://chat.example/thread/12"))
        routing.choices = [account]
        routing.accountsInCall = [account.id]
        routing.flow.start()
        routing.flow.receive([link])

        XCTAssertTrue(routing.openedServiceIDs.isEmpty)
        let review = try XCTUnwrap(routing.flow.presentation)
        routing.flow.confirm(account.id, presentationID: review.id, displayedChoices: [account])
        XCTAssertEqual(routing.openedServiceURLs, [link])
    }

    func testLockDuringCallCheckDefersTheLinkUntilUnlock() async throws {
        let routing = RoutingFixture()
        let link = try XCTUnwrap(URL(string: "https://chat.example/thread/1"))
        routing.choices = [makeChoice("Work")]
        routing.callProbe = { [unowned routing] _ in
            routing.flow.setLocked(true)
            return false
        }
        routing.flow.start()
        routing.flow.receive([link])
        await routing.flow.callCheck?.value
        XCTAssertTrue(routing.openedServiceURLs.isEmpty)
        XCTAssertNil(routing.flow.presentation)

        routing.callProbe = { _ in false }
        routing.flow.setLocked(false)
        await routing.flow.callCheck?.value
        XCTAssertEqual(routing.openedServiceURLs, [link])
    }

    func testReplacementLinkWinsDuringCallCheck() async throws {
        let routing = RoutingFixture()
        let first = try XCTUnwrap(URL(string: "https://chat.example/thread/1"))
        let latest = try XCTUnwrap(URL(string: "https://chat.example/thread/2"))
        routing.choices = [makeChoice("Work")]
        routing.callProbe = { [unowned routing] _ in
            routing.callProbe = { _ in false }
            routing.flow.receive([latest])
            return false
        }
        routing.flow.start()
        routing.flow.receive([first])
        await routing.flow.callCheck?.value
        await routing.flow.callCheck?.value
        XCTAssertEqual(routing.openedServiceURLs, [latest])
    }

    func testWindowBlockedDuringCallCheckWaitsForResume() async throws {
        let routing = RoutingFixture()
        let link = try XCTUnwrap(URL(string: "https://chat.example/thread/1"))
        routing.choices = [makeChoice("Work")]
        routing.callProbe = { [unowned routing] _ in
            routing.windowIsReady = false
            return false
        }
        routing.flow.start()
        routing.flow.receive([link])
        await routing.flow.callCheck?.value
        XCTAssertTrue(routing.openedServiceURLs.isEmpty)

        routing.windowIsReady = true
        routing.callProbe = { _ in false }
        routing.flow.resume()
        await routing.flow.callCheck?.value
        XCTAssertEqual(routing.openedServiceURLs, [link])
    }

    func testChangedAccountDuringCallCheckRequiresAChoice() async throws {
        let routing = RoutingFixture()
        let link = try XCTUnwrap(URL(string: "https://chat.example/thread/1"))
        let other = makeChoice("Personal")
        routing.choices = [makeChoice("Work")]
        routing.callProbe = { [unowned routing] _ in
            routing.choices = [other]
            return false
        }
        routing.flow.start()
        routing.flow.receive([link])
        await routing.flow.callCheck?.value
        XCTAssertTrue(routing.openedServiceIDs.isEmpty)
        let review = try XCTUnwrap(routing.flow.presentation)
        routing.flow.confirm(other.id, presentationID: review.id, displayedChoices: [other])
        XCTAssertEqual(routing.openedServiceIDs, [other.id])
    }

    func testOpenLinkDoesNotReplaceAWaitingLink() async throws {
        let routing = RoutingFixture()
        let link = try XCTUnwrap(URL(string: "https://chat.example/thread/12"))
        routing.choices = [makeChoice("Work")]
        routing.windowIsReady = false
        routing.flow.start()
        routing.flow.receive([link])
        routing.flow.beginEntry()

        routing.windowIsReady = true
        routing.flow.resume()
        await routing.flow.callCheck?.value
        XCTAssertEqual(routing.openedServiceURLs, [link])
        XCTAssertNil(routing.flow.presentation)
    }

    func testIncomingSheetLetsTheApplicationQuit() {
        let window = NSWindow(contentRect: .zero, styleMask: .titled, backing: .buffered, defer: false)
        window.preventsApplicationTerminationWhenModal = true
        window.contentView = IncomingLinkSheetWindow.SheetView()
        XCTAssertFalse(window.preventsApplicationTerminationWhenModal)
    }

    func testOneMatchLoadsTheFullAddressThroughTheChosenAccount() async throws {
        let routing = RoutingFixture()
        let account = makeChoice("Work")
        let deepLink = try XCTUnwrap(URL(string: "https://chat.example/thread%2F12?q=a%2Bb#new"))
        routing.choices = [account]
        routing.flow.start()

        routing.flow.receive([deepLink])
        await routing.flow.callCheck?.value

        XCTAssertEqual(routing.openedServiceIDs, [account.id])
        XCTAssertEqual(routing.openedServiceURLs.map(\.absoluteString), [deepLink.absoluteString])
        XCTAssertTrue(routing.isolatedWindowURLs.isEmpty)
        XCTAssertNil(routing.flow.presentation)
    }

    func testEntryValidatesBeforeOpeningTheSameAccountChooser() throws {
        let routing = RoutingFixture()
        let work = makeChoice("Work")
        let personal = makeChoice("Personal")
        routing.choices = [personal, work]
        routing.flow.start()
        routing.flow.beginEntry()
        let entry = try XCTUnwrap(routing.flow.presentation)

        XCTAssertFalse(routing.flow.submit("file:///private", presentationID: entry.id))
        XCTAssertFalse(routing.flow.submit("https://name:secret@chat.example", presentationID: entry.id))
        XCTAssertTrue(routing.openedServiceIDs.isEmpty)
        XCTAssertTrue(routing.isolatedWindowURLs.isEmpty)

        let address = "https://chat.example/thread?item=17#reply"
        XCTAssertTrue(routing.flow.submit(address, presentationID: entry.id))
        let review = try XCTUnwrap(routing.flow.presentation)
        XCTAssertEqual(review.id, entry.id)
        XCTAssertTrue(routing.openedServiceIDs.isEmpty)
        routing.flow.confirm(work.id, presentationID: review.id, displayedChoices: [personal, work])

        XCTAssertEqual(routing.openedServiceIDs, [work.id])
        XCTAssertEqual(routing.openedServiceURLs.map(\.absoluteString), [address])
    }

    func testUnmatchedDeliveryAndFirstRunEntryOpenDirectlyInPaguro() throws {
        let routing = RoutingFixture()
        let url = try XCTUnwrap(URL(string: "https://chat.example/thread?a=b#reply"))
        routing.flow.start()
        routing.flow.receive([url])
        XCTAssertNil(routing.flow.presentation)
        XCTAssertEqual(routing.isolatedWindowURLs, [url])

        routing.flow.beginEntry()
        let entry = try XCTUnwrap(routing.flow.presentation)
        XCTAssertTrue(routing.flow.submit(url.absoluteString, presentationID: entry.id))
        XCTAssertNil(routing.flow.presentation)
        XCTAssertEqual(routing.isolatedWindowURLs, [url, url])
        XCTAssertTrue(routing.openedServiceIDs.isEmpty)
    }

    func testChangedAccountsRequireAChoiceFromTheRefreshedList() throws {
        let routing = RoutingFixture()
        let work = makeChoice("Work")
        let personal = makeChoice("Personal")
        let url = try XCTUnwrap(URL(string: "https://chat.example/thread/12"))
        routing.choices = [personal, work]
        routing.flow.start()
        routing.flow.receive([url])
        let review = try XCTUnwrap(routing.flow.presentation)
        routing.choices = [work]

        routing.flow.confirm(personal.id, presentationID: review.id, displayedChoices: [personal, work])
        routing.flow.confirm(work.id, presentationID: review.id, displayedChoices: [personal, work])

        XCTAssertTrue(routing.openedServiceIDs.isEmpty)
        XCTAssertEqual(routing.flow.presentation?.id, review.id)
        routing.flow.confirm(work.id, presentationID: review.id, displayedChoices: [work])
        XCTAssertEqual(routing.openedServiceIDs, [work.id])
    }

    func testLatestValidRequestWaitsForStartWindowAndUnlock() async throws {
        let routing = RoutingFixture()
        routing.windowIsReady = false
        routing.choices = [makeChoice("Work")]
        let earlier = try XCTUnwrap(URL(string: "https://chat.example/thread/1"))
        let latest = try XCTUnwrap(URL(string: "https://chat.example/thread/2"))
        let unsafe = try XCTUnwrap(URL(string: "https://user@chat.example/thread/3"))
        routing.flow.setLocked(true)

        routing.flow.receive([earlier])
        routing.flow.receive([latest])
        routing.flow.receive([unsafe])
        XCTAssertEqual(routing.windowRequests, 0)
        routing.flow.start()
        XCTAssertEqual(routing.windowRequests, 1)
        routing.flow.setLocked(false)
        XCTAssertNil(routing.flow.presentation)
        XCTAssertTrue(routing.openedServiceIDs.isEmpty)

        routing.windowIsReady = true
        routing.flow.resume()
        await routing.flow.callCheck?.value
        XCTAssertEqual(routing.openedServiceURLs, [latest])
    }

    func testLockClearsTheReviewAndRejectsItsOldConfirmation() throws {
        let routing = RoutingFixture()
        let url = try XCTUnwrap(URL(string: "https://chat.example/thread/12"))
        routing.choices = [makeChoice("Work"), makeChoice("Personal")]
        routing.flow.start()
        routing.flow.receive([url])
        let old = try XCTUnwrap(routing.flow.presentation)

        routing.flow.setLocked(true)
        XCTAssertNil(routing.flow.presentation)
        routing.flow.confirm(routing.choices[0].id, presentationID: old.id, displayedChoices: routing.choices)
        XCTAssertTrue(routing.openedServiceURLs.isEmpty)

        routing.flow.setLocked(false)
        let resumed = try XCTUnwrap(routing.flow.presentation)
        XCTAssertNotEqual(resumed.id, old.id)
        routing.flow.confirm(routing.choices[0].id, presentationID: resumed.id, displayedChoices: routing.choices)
        XCTAssertEqual(routing.openedServiceURLs, [url])
    }

    func testSecondRequestWaitsForTheFirstReviewToClose() throws {
        let routing = RoutingFixture()
        let first = try XCTUnwrap(URL(string: "https://chat.example/thread/1"))
        let second = try XCTUnwrap(URL(string: "https://chat.example/thread/2"))
        routing.choices = [makeChoice("Work"), makeChoice("Personal")]
        routing.flow.start()
        routing.flow.receive([first])
        let firstReview = try XCTUnwrap(routing.flow.presentation)

        routing.flow.receive([second])
        XCTAssertEqual(routing.flow.presentation?.id, firstReview.id)
        routing.windowIsReady = false
        routing.flow.cancel(presentationID: firstReview.id)
        routing.flow.resume()
        XCTAssertNil(routing.flow.presentation)

        routing.windowIsReady = true
        routing.flow.resume()
        let secondReview = try XCTUnwrap(routing.flow.presentation)
        routing.flow.cancel(presentationID: firstReview.id)
        routing.flow.confirm(routing.choices[0].id, presentationID: secondReview.id, displayedChoices: routing.choices)
        XCTAssertEqual(routing.openedServiceURLs, [second])
    }

    func testQuitStopsPendingAndFutureRequests() throws {
        let routing = RoutingFixture()
        routing.windowIsReady = false
        routing.flow.start()
        let url = try XCTUnwrap(URL(string: "https://chat.example/thread/12"))
        routing.flow.receive([url])
        routing.flow.stop()

        routing.windowIsReady = true
        routing.flow.resume()
        routing.flow.receive([url])
        routing.flow.beginEntry()

        XCTAssertEqual(routing.windowRequests, 1)
        XCTAssertNil(routing.flow.presentation)
        XCTAssertFalse(routing.flow.showsRefusal)
        XCTAssertTrue(routing.openedServiceIDs.isEmpty)
        XCTAssertTrue(routing.isolatedWindowURLs.isEmpty)
    }

    func testWorkspaceChoiceLabelsKeepSeparateAccountsAndDeduplicateMembership() throws {
        let container = try ModelFixtures.groupingContainer()
        let context = container.mainContext
        let personal = Space(name: "Personal")
        let work = Space(name: "Work")
        let first = ServiceInstance(label: "Chat", url: "https://chat.example/")
        let second = ServiceInstance(label: "Chat", url: "https://chat.example/")
        let unlinked = ServiceInstance(label: "Unlinked", url: "https://chat.example/")
        [personal, work].forEach(context.insert)
        [first, second, unlinked].forEach(context.insert)
        ModelFixtures.link(first, to: personal, sortOrder: 0, in: context)
        ModelFixtures.link(first, to: work, sortOrder: 0, in: context)
        ModelFixtures.link(second, to: work, sortOrder: 1, in: context)
        try context.save()
        let store = WorkspaceStore(context: context, preferencesStore: PreferencesStore(context: context))
        let url = try XCTUnwrap(URL(string: "https://chat.example/thread/12"))

        let choices = store.incomingLinkChoices(for: url)

        XCTAssertEqual(choices.map(\.id), [first.id, second.id])
        XCTAssertEqual(choices.map(\.workspaceNames), [["Personal", "Work (1 of 2)"], ["Work (2 of 2)"]])
    }

    #if DEBUG
    func testAppStateLoadsExactIncomingAddressInChosenWebKitStore() async throws {
        let preparedStore = try makeIsolatedStore()
        let context = preparedStore.container.mainContext
        let personal = Space(name: "Personal")
        let work = Space(name: "Work")
        let home = "http://localhost:8137/"
        let first = ServiceInstance(label: "Chat", url: home)
        let second = ServiceInstance(label: "Chat", url: home)
        [personal, work].forEach(context.insert)
        [first, second].forEach(context.insert)
        ModelFixtures.link(first, to: personal, sortOrder: 0, in: context)
        ModelFixtures.link(second, to: work, sortOrder: 0, in: context)
        try context.save()

        let state = makeState(preparedStore)
        let pool = state.webViewPool
        let dataStores = state.dataStoreManager
        defer { pool.shutdown() }

        state.selectedSpaceID = personal.id
        state.selectedServiceID = first.id
        let window = AvailableLinkWindow(
            contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false
        )
        state.incomingLinkWindowDidBecomeAvailable(window)
        // Start only the incoming routing path to keep permissions and preload out of the fixture.
        state.incomingLinks.start()
        let address = "http://localhost:8137/thread|12%2F34?filter[]=a%2Bb#/room/#new"
        let link = NSURL(absoluteURLWithDataRepresentation: Data(address.utf8), relativeTo: nil) as URL
        let delegate = AppDelegate()
        delegate.incomingLinks = state.incomingLinks
        delegate.application(NSApplication.shared, open: [link])
        let review = try XCTUnwrap(state.incomingLinks.presentation)
        XCTAssertEqual(state.selectedServiceID, first.id)

        let requested = expectation(description: "The chosen account requests the incoming address")
        let workView = pool.webView(for: second)
        let capture = IncomingNavigationCapture { url in
            guard url?.path.hasPrefix("/thread") == true else { return }
            XCTAssertEqual(url?.dataRepresentation, Data(address.utf8))
            requested.fulfill()
        }
        workView.navigationDelegate = capture
        state.incomingLinks.confirm(
            second.id, presentationID: review.id,
            displayedChoices: state.workspaceStore.incomingLinkChoices(for: link)
        )

        XCTAssertEqual(state.selectedSpaceID, work.id)
        XCTAssertEqual(state.selectedServiceID, second.id)
        XCTAssertEqual(pool.activeServiceID, second.id)
        XCTAssertTrue(pool.liveWebView(for: second.id) === workView)
        XCTAssertTrue(workView.configuration.websiteDataStore === dataStores.dataStore(forIdentifier: second.dataStoreIdentifier))
        XCTAssertFalse(workView.configuration.websiteDataStore === dataStores.dataStore(forIdentifier: first.dataStoreIdentifier))
        await fulfillment(of: [requested], timeout: 10)
        withExtendedLifetime((window, capture)) {}
    }

    func testAppLockClosesBrowserWindowsAndBlocksOpeningUntilUnlock() throws {
        let state = makeState(try makeIsolatedStore())
        state.appLockEnabled = true
        let address = try XCTUnwrap(URL(string: "http://127.0.0.1/"))
        let app = NSApplication.shared
        let originalWindows = Set(app.windows)
        func visibleBrowsers() -> [NSWindow] {
            app.windows.filter { !originalWindows.contains($0) && $0.isVisible && $0.contentView is WKWebView }
        }
        defer {
            state.isLocked = false
            visibleBrowsers().forEach { $0.close() }
            state.webViewPool.shutdown()
        }

        let main = AvailableLinkWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        state.incomingLinkWindowDidBecomeAvailable(main)
        state.incomingLinks.start()
        state.incomingLinks.receive([address])
        state.incomingLinks.receive([address])
        let stores = visibleBrowsers().compactMap { ($0.contentView as? WKWebView)?.configuration.websiteDataStore }
        XCTAssertEqual(stores.count, 2)
        XCTAssertTrue(stores.allSatisfy { !$0.isPersistent })
        XCTAssertEqual(Set(stores.map(ObjectIdentifier.init)).count, 2)
        withExtendedLifetime(main) {}
        state.lock()
        XCTAssertTrue(visibleBrowsers().isEmpty)
        InAppBrowserWindow.open(address)
        XCTAssertTrue(visibleBrowsers().isEmpty)
        state.isLocked = false
        InAppBrowserWindow.open(address)
        XCTAssertEqual(visibleBrowsers().count, 1)
    }

    func testSingleAccountWithAConnectedPeerAndNoCaptureRequiresConfirmation() async throws {
        let store = try makeIsolatedStore()
        let context = store.container.mainContext
        let space = Space(name: "Personal")
        let service = ServiceInstance(label: "Chat", url: "http://localhost:8137/")
        context.insert(space)
        context.insert(service)
        ModelFixtures.link(service, to: space, sortOrder: 0, in: context)
        try context.save()
        let state = makeState(store)
        defer { state.webViewPool.shutdown() }
        _ = state.webViewPool.webView(for: service)
        state.webViewPool.callDetectionProbe = { id in id == service.id }
        XCTAssertFalse(state.webViewPool.isCapturingMedia(service.id))
        let window = AvailableLinkWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        state.incomingLinkWindowDidBecomeAvailable(window)
        state.incomingLinks.start()
        state.incomingLinks.receive([try XCTUnwrap(URL(string: service.url + "thread"))])
        await state.incomingLinks.callCheck?.value
        XCTAssertEqual(state.incomingLinks.presentation?.accountInCall, service.id)
        withExtendedLifetime(window) {}
    }

    private func makeState(_ preparedStore: StoreLoader.PreparedStore) -> AppState {
        let dataStores = DataStoreManager(arguments: [FirstRunPreviewConfiguration.launchArgument])
        let scripts = UserScriptManager()
        let badgeManager = BadgeManager()
        let blocker = ContentBlockerManager()
        let pool = WebViewPool(dataStoreManager: dataStores, userScriptManager: scripts, contentBlocker: blocker)
        return AppState(
            dataStoreManager: dataStores,
            userScriptManager: scripts,
            badgeManager: badgeManager,
            notificationManager: NotificationManager(badgeManager: badgeManager),
            transientBadgeFetcher: TransientBadgeFetcher(badgeManager: badgeManager, dataStoreManager: dataStores),
            contentBlocker: blocker,
            webViewPool: pool,
            networkMonitor: NetworkMonitor(monitorsPath: false),
            preparedStore: preparedStore
        )
    }

    private func makeIsolatedStore() throws -> StoreLoader.PreparedStore {
        let schema = ModelFixtures.storeSchema
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        let identifier = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: identifier))
        addTeardownBlock { UserDefaults(suiteName: identifier)?.removePersistentDomain(forName: identifier) }
        return StoreLoader.PreparedStore(
            container: container, outcome: .openedClean,
            url: FileManager.default.temporaryDirectory.appending(path: identifier).appending(path: "default.store"),
            wasDamaged: false, defaults: defaults, allowsPersistentReclamation: false
        )
    }

    private final class AvailableLinkWindow: NSWindow {
        override var isVisible: Bool { true }
    }

    private final class IncomingNavigationCapture: NSObject, WKNavigationDelegate {
        let receive: (URL?) -> Void

        init(receive: @escaping (URL?) -> Void) {
            self.receive = receive
        }

        @MainActor
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            receive(action.request.url)
            return .cancel
        }
    }
    #endif

    private func makeChoice(_ workspace: String) -> IncomingLinkChoice {
        IncomingLinkChoice(
            id: UUID(),
            label: "Chat",
            workspaceNames: [workspace]
        )
    }

    private final class RoutingFixture {
        var choices: [IncomingLinkChoice] = []
        var windowIsReady = true
        var windowRequests = 0
        var openedServiceIDs: [UUID] = []
        var openedServiceURLs: [URL] = []
        var isolatedWindowURLs: [URL] = []
        var callProbe: @MainActor (UUID) async -> Bool = { _ in false }
        var accountsInCall: Set<UUID> = []

        @MainActor lazy var flow = IncomingLinkFlow(
            bringWindowForward: { [unowned self] in self.windowRequests += 1 },
            canPresent: { [unowned self] _ in self.windowIsReady },
            choicesForURL: { [unowned self] _ in self.choices },
            isCapturing: { [unowned self] in self.accountsInCall.contains($0) },
            hasActiveCall: { [unowned self] id in await self.callProbe(id) },
            openInService: { [unowned self] id, url in
                self.openedServiceIDs.append(id)
                self.openedServiceURLs.append(url)
            },
            openInPaguroWindow: { [unowned self] in self.isolatedWindowURLs.append($0) }
        )
    }
}
