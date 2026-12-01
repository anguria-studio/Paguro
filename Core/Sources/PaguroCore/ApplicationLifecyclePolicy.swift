/// Activation states that the macOS adapter can apply to the application.
///
/// This value stays free of AppKit so lifecycle decisions can be tested in
/// PaguroCore. The app delegate maps the result to an AppKit activation policy.
public enum ApplicationActivationState: Equatable, Sendable {
    case regular
    case accessory
}

/// The two launch requests that the adapter can still owe after the system
/// has started a regular application.
///
/// A regular application is already the front application by the time its
/// scene produces the first window, and that window is already key. Repeating
/// either request is not free: an activation request enters the macOS 14
/// cooperative activation exchange, where the application that launched Paguro
/// can win the front back, and an order request competes with the ordering
/// AppKit performs for the same window.
public struct InitialWindowActivation: Equatable, Sendable {
    public let activatesApplication: Bool
    public let ordersWindowForward: Bool

    public init(activatesApplication: Bool, ordersWindowForward: Bool) {
        self.activatesApplication = activatesApplication
        self.ordersWindowForward = ordersWindowForward
    }
}

/// How Paguro asks for the front when a person acts on it from elsewhere.
public enum ApplicationActivationRequest: Equatable, Sendable {
    /// Paguro already owns the front. Only its window needs to come forward.
    case none
    /// Paguro asks the system for the front.
    case cooperative
    /// Paguro takes the front from the application that owns it.
    case takeFront
}

/// Pure rules for application activation and shutdown.
public enum ApplicationLifecyclePolicy {
    /// A login-item launch stays out of the Dock until a window is requested.
    public static func activationAtLaunch(
        launchedAsLoginItem: Bool,
        keepsDockIconVisible: Bool
    ) -> ApplicationActivationState {
        if launchedAsLoginItem && !keepsDockIconVisible {
            return .accessory
        }
        return .regular
    }

    /// A visible main window always requires regular activation.
    public static func activationBeforeShowingMainWindow() -> ApplicationActivationState {
        .regular
    }

    /// A request that arrives during launch waits until the launch windows are
    /// settled. A login launch would close the window again.
    public static func canShowRequestedMainWindow(
        hasConfiguredLaunchWindows: Bool,
        isSettlingLoginLaunch: Bool,
        isTerminating: Bool
    ) -> Bool {
        hasConfiguredLaunchWindows && !isSettlingLoginLaunch && !isTerminating
    }

    /// Asks only for what the launch state still lacks.
    ///
    /// The system activates a regular application at launch and AppKit makes
    /// its first window key. Asking again for either one competes with the work
    /// the system already did, so each request survives only while its result
    /// is missing.
    public static func initialWindowActivation(
        isApplicationActive: Bool,
        isMainWindowKey: Bool
    ) -> InitialWindowActivation {
        InitialWindowActivation(
            activatesApplication: !isApplicationActive,
            ordersWindowForward: !isMainWindowKey
        )
    }

    /// Tells whether the launch activation has finished.
    ///
    /// A window that never takes the front — the island's non-activating panel
    /// — must wait for this point. An order request that arrives earlier joins
    /// the ordering AppKit performs for the launch activation, and the main
    /// window can stay behind the application that started Paguro.
    ///
    /// A regular launch finishes once the application has become active and
    /// AppKit has made the initial main window main. A login launch shows no
    /// window at all, so it finishes as soon as its settling pass is over.
    public static func hasLaunchActivationSettled(
        launchState: ApplicationActivationState,
        hasActivatedSinceLaunch: Bool,
        isAwaitingInitialWindowActivation: Bool,
        isSettlingLoginLaunch: Bool,
        hasMainWindow: Bool
    ) -> Bool {
        switch launchState {
        case .regular:
            return hasActivatedSinceLaunch
                && !isAwaitingInitialWindowActivation
                && hasMainWindow
        case .accessory:
            return !isSettlingLoginLaunch
        }
    }

    /// A person acting on Paguro from elsewhere must reach a front window.
    ///
    /// This request is not the launch request: no system activation is under
    /// way, so Paguro must name the application that holds the front and take
    /// it. With no other front application, the plain request is enough.
    public static func activationRequestForUserAction(
        isApplicationActive: Bool,
        hasOtherFrontApplication: Bool
    ) -> ApplicationActivationRequest {
        if isApplicationActive {
            return .none
        }
        return hasOtherFrontApplication ? .takeFront : .cooperative
    }

    /// Tells whether an activation must bring the main window back.
    ///
    /// Command-Tab activates the process but issues no reopen request, so a
    /// closed main window leaves that activation without a visible result. The
    /// Dock sends a reopen request instead, and both paths end in the same
    /// restore work, which repeats safely.
    ///
    /// A request that Paguro made for itself must not restore the window. Such
    /// a request always precedes a window that Paguro is about to show, and the
    /// restored main window would appear in front of it.
    ///
    /// An accessory application has no Dock icon and no Command-Tab entry, so
    /// it keeps its windows closed until a person asks for one.
    public static func restoresMainWindowOnActivation(
        state: ApplicationActivationState,
        isSelfInitiated: Bool,
        visibleMainWindowCount: Int
    ) -> Bool {
        state == .regular && !isSelfInitiated && visibleMainWindowCount == 0
    }

    /// After the final main window closes, keep a requested Dock icon or return
    /// to menu-bar-only operation.
    public static func activationAfterClosingMainWindow(
        visibleMainWindowCount: Int,
        keepsDockIconVisible: Bool
    ) -> ApplicationActivationState {
        if visibleMainWindowCount > 0 || keepsDockIconVisible {
            return .regular
        }
        return .accessory
    }
}

/// Makes repeated termination requests share one shutdown operation.
public struct ApplicationShutdownState: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case running
        case stopping
        case stopped
    }

    public private(set) var phase: Phase = .running

    public init() {}

    /// Returns true only for the caller that must start shutdown work.
    public mutating func begin() -> Bool {
        guard phase == .running else { return false }
        phase = .stopping
        return true
    }

    public mutating func finish() {
        guard phase == .stopping else { return }
        phase = .stopped
    }
}
