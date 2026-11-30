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

    func testOpenWithBeforeLaunchRoutesOnlyOneValidWebLink() throws {
        let routing = RoutingFixture()
        routing.choices = [try makeChoice("Personal")]
        let link = try XCTUnwrap(URL(string: "https://github.com/anguria-studio/Paguro"))
        let delegate = AppDelegate()
        delegate.incomingLinks = routing.flow
        delegate.application(NSApplication.shared, open: [link, link])
        delegate.application(NSApplication.shared, open: [URL(filePath: "/tmp/example")])
        routing.flow.start()
        XCTAssertTrue(routing.openedServiceURLs.isEmpty)
        XCTAssertEqual(routing.windowRequests, 0)

        let cold = RoutingFixture()
        cold.choices = routing.choices
        delegate.incomingLinks = cold.flow
        delegate.application(NSApplication.shared, open: [link])
        XCTAssertTrue(cold.openedServiceURLs.isEmpty)
        cold.flow.start()
        XCTAssertEqual(cold.openedServiceURLs, [link])
    }

    func testUnmatchedLinkStaysOpenIfNoOtherDefaultBrowserIsAvailable() throws {
        let routing = RoutingFixture()
        let link = try XCTUnwrap(URL(string: "http://example.org/article"))
        routing.flow.start()
        routing.flow.receive(link)
        let review = try XCTUnwrap(routing.flow.presentation)
        routing.defaultBrowser = nil
        routing.flow.confirm(nil, presentationID: review.id, displayedChoices: [])
        XCTAssertEqual(routing.flow.presentation?.id, review.id)
        XCTAssertTrue(routing.openedBrowserURLs.isEmpty)
    }

    func testIncomingSheetLetsTheApplicationQuit() {
        let window = NSWindow(contentRect: .zero, styleMask: .titled, backing: .buffered, defer: false)
        window.preventsApplicationTerminationWhenModal = true
        window.contentView = IncomingLinkSheetWindow.SheetView()
        XCTAssertFalse(window.preventsApplicationTerminationWhenModal)
    }

    func testOneMatchLoadsTheFullAddressThroughTheChosenAccount() throws {
        let routing = RoutingFixture()
        let account = try makeChoice("Work")
        let deepLink = try XCTUnwrap(URL(string: "https://chat.example/thread%2F12?q=a%2Bb#new"))
        routing.choices = [account]
        routing.flow.start()

        routing.flow.receive(deepLink)

        XCTAssertEqual(routing.openedServiceIDs, [account.id])
        XCTAssertEqual(routing.openedServiceURLs.map(\.absoluteString), [deepLink.absoluteString])
        XCTAssertTrue(routing.openedBrowserURLs.isEmpty)
        XCTAssertNil(routing.flow.presentation)
    }

    func testEntryValidatesBeforeOpeningTheSameAccountChooser() throws {
        let routing = RoutingFixture()
        let work = try makeChoice("Work")
        let personal = try makeChoice("Personal")
        routing.choices = [personal, work]
        routing.flow.start()
        routing.flow.beginEntry()
        let entry = try XCTUnwrap(routing.flow.presentation)

        XCTAssertFalse(routing.flow.submit("file:///private", presentationID: entry.id))
        XCTAssertFalse(routing.flow.submit("https://name:secret@chat.example", presentationID: entry.id))
        XCTAssertTrue(routing.openedServiceIDs.isEmpty)
        XCTAssertTrue(routing.openedBrowserURLs.isEmpty)

        let address = "https://chat.example/thread?item=17#reply"
        XCTAssertTrue(routing.flow.submit(address, presentationID: entry.id))
        let review = try XCTUnwrap(routing.flow.presentation)
        XCTAssertEqual(review.id, entry.id)
        XCTAssertTrue(routing.openedServiceIDs.isEmpty)
        routing.flow.confirm(work.id, presentationID: review.id, displayedChoices: [personal, work])

        XCTAssertEqual(routing.openedServiceIDs, [work.id])
        XCTAssertEqual(routing.openedServiceURLs.map(\.absoluteString), [address])
    }

    func testUnmatchedLinkRequiresAnExplicitBrowserChoice() throws {
        let routing = RoutingFixture()
        let url = try XCTUnwrap(URL(string: "https://chat.example/thread?a=b#reply"))
        routing.flow.start()

        routing.flow.receive(url)
        XCTAssertTrue(routing.openedBrowserURLs.isEmpty)
        let cancelled = try XCTUnwrap(routing.flow.presentation)
        routing.flow.cancel(presentationID: cancelled.id)
        routing.flow.confirm(nil, presentationID: cancelled.id, displayedChoices: [])
        XCTAssertTrue(routing.openedBrowserURLs.isEmpty)

        routing.flow.receive(url)
        let review = try XCTUnwrap(routing.flow.presentation)
        routing.flow.confirm(nil, presentationID: review.id, displayedChoices: [])
        XCTAssertEqual(routing.openedBrowserURLs, [url])
        XCTAssertTrue(routing.openedServiceIDs.isEmpty)
    }

    func testChangedAccountsRequireAChoiceFromTheRefreshedList() throws {
        let routing = RoutingFixture()
        let work = try makeChoice("Work")
        let personal = try makeChoice("Personal")
        let url = try XCTUnwrap(URL(string: "https://chat.example/thread/12"))
        routing.choices = [personal, work]
        routing.flow.start()
        routing.flow.receive(url)
        let review = try XCTUnwrap(routing.flow.presentation)
        routing.choices = [work]

        routing.flow.confirm(personal.id, presentationID: review.id, displayedChoices: [personal, work])
        routing.flow.confirm(work.id, presentationID: review.id, displayedChoices: [personal, work])

        XCTAssertTrue(routing.openedServiceIDs.isEmpty)
        XCTAssertEqual(routing.flow.presentation?.id, review.id)
        routing.flow.confirm(work.id, presentationID: review.id, displayedChoices: [work])
        XCTAssertEqual(routing.openedServiceIDs, [work.id])
    }

    func testLatestValidRequestWaitsForStartWindowAndUnlock() throws {
        let routing = RoutingFixture()
        routing.windowIsReady = false
        routing.choices = [try makeChoice("Work")]
        let earlier = try XCTUnwrap(URL(string: "https://chat.example/thread/1"))
        let latest = try XCTUnwrap(URL(string: "https://chat.example/thread/2"))
        let unsafe = try XCTUnwrap(URL(string: "https://user@chat.example/thread/3"))
        routing.flow.setLocked(true)

        routing.flow.receive(earlier)
        routing.flow.receive(latest)
        routing.flow.receive(unsafe)
        XCTAssertEqual(routing.windowRequests, 0)
        routing.flow.start()
        XCTAssertEqual(routing.windowRequests, 1)
        routing.flow.setLocked(false)
        XCTAssertNil(routing.flow.presentation)
        XCTAssertTrue(routing.openedServiceIDs.isEmpty)

        routing.windowIsReady = true
        routing.flow.resume()
        XCTAssertEqual(routing.openedServiceURLs, [latest])
    }

    func testLockClearsTheReviewAndRejectsItsOldConfirmation() throws {
        let routing = RoutingFixture()
        let url = try XCTUnwrap(URL(string: "https://chat.example/thread/12"))
        routing.flow.start()
        routing.flow.receive(url)
        let old = try XCTUnwrap(routing.flow.presentation)

        routing.flow.setLocked(true)
        XCTAssertNil(routing.flow.presentation)
        routing.flow.confirm(nil, presentationID: old.id, displayedChoices: [])
        XCTAssertTrue(routing.openedBrowserURLs.isEmpty)

        routing.flow.setLocked(false)
        let resumed = try XCTUnwrap(routing.flow.presentation)
        XCTAssertNotEqual(resumed.id, old.id)
        routing.flow.confirm(nil, presentationID: resumed.id, displayedChoices: [])
        XCTAssertEqual(routing.openedBrowserURLs, [url])
    }

    func testSecondRequestWaitsForTheFirstReviewToClose() throws {
        let routing = RoutingFixture()
        let first = try XCTUnwrap(URL(string: "https://chat.example/thread/1"))
        let second = try XCTUnwrap(URL(string: "https://chat.example/thread/2"))
        routing.flow.start()
        routing.flow.receive(first)
        let firstReview = try XCTUnwrap(routing.flow.presentation)

        routing.flow.receive(second)
        XCTAssertEqual(routing.flow.presentation?.id, firstReview.id)
        routing.windowIsReady = false
        routing.flow.cancel(presentationID: firstReview.id)
        routing.flow.resume()
        XCTAssertNil(routing.flow.presentation)

        routing.windowIsReady = true
        routing.flow.resume()
        let secondReview = try XCTUnwrap(routing.flow.presentation)
        routing.flow.cancel(presentationID: firstReview.id)
        routing.flow.confirm(nil, presentationID: secondReview.id, displayedChoices: [])
        XCTAssertEqual(routing.openedBrowserURLs, [second])
    }

    func testQuitStopsPendingAndFutureRequests() throws {
        let routing = RoutingFixture()
        routing.windowIsReady = false
        routing.flow.start()
        let url = try XCTUnwrap(URL(string: "https://chat.example/thread/12"))
        routing.flow.receive(url)
        routing.flow.stop()

        routing.windowIsReady = true
        routing.flow.resume()
        routing.flow.receive(url)
        routing.flow.beginEntry()

        XCTAssertEqual(routing.windowRequests, 1)
        XCTAssertNil(routing.flow.presentation)
        XCTAssertTrue(routing.openedServiceIDs.isEmpty)
        XCTAssertTrue(routing.openedBrowserURLs.isEmpty)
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

        let dataStores = DataStoreManager(arguments: [FirstRunPreviewConfiguration.launchArgument])
        let scripts = UserScriptManager()
        let badgeManager = BadgeManager()
        let blocker = ContentBlockerManager()
        let pool = WebViewPool(dataStoreManager: dataStores, userScriptManager: scripts, contentBlocker: blocker)
        let state = AppState(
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
        defer { pool.shutdown() }

        state.selectedSpaceID = personal.id
        state.selectedServiceID = first.id
        let window = AvailableLinkWindow(
            contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false
        )
        state.incomingLinkWindowDidBecomeAvailable(window)
        // Start only the incoming routing path to keep permissions and preload out of the fixture.
        state.incomingLinks.start()
        let address = "http://localhost:8137/thread%2F12?q=a%2Bb#new"
        let link = try XCTUnwrap(URL(string: address))
        let delegate = AppDelegate()
        delegate.incomingLinks = state.incomingLinks
        delegate.application(NSApplication.shared, open: [link])
        let review = try XCTUnwrap(state.incomingLinks.presentation)
        XCTAssertEqual(state.selectedServiceID, first.id)

        let requested = expectation(description: "The chosen account requests the incoming address")
        let workView = pool.webView(for: second)
        let capture = IncomingNavigationCapture { url in
            guard url?.path.hasPrefix("/thread") == true else { return }
            XCTAssertEqual(url?.absoluteString, address)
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

    private func makeChoice(_ workspace: String) throws -> IncomingLinkChoice {
        IncomingLinkChoice(
            id: UUID(),
            label: "Chat",
            workspaceNames: [workspace],
            homeURL: try XCTUnwrap(URL(string: "https://chat.example"))
        )
    }

    private final class RoutingFixture {
        var choices: [IncomingLinkChoice] = []
        var windowIsReady = true
        var windowRequests = 0
        var openedServiceIDs: [UUID] = []
        var openedServiceURLs: [URL] = []
        var openedBrowserURLs: [URL] = []
        var defaultBrowser: URL? = URL(filePath: "/Applications/Test Browser.app")

        @MainActor lazy var flow = IncomingLinkFlow(
            bringWindowForward: { [unowned self] in self.windowRequests += 1 },
            canPresent: { [unowned self] in self.windowIsReady },
            choicesForURL: { [unowned self] _ in self.choices },
            openInService: { [unowned self] id, url in
                self.openedServiceIDs.append(id)
                self.openedServiceURLs.append(url)
            },
            defaultBrowserForURL: { [unowned self] _ in self.defaultBrowser },
            openInBrowser: { [unowned self] url, browser in
                XCTAssertEqual(browser, self.defaultBrowser)
                self.openedBrowserURLs.append(url)
            }
        )
    }
}
