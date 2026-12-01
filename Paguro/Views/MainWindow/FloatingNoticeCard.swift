import PaguroCore
import SwiftUI

/// One in-window notice.
///
/// The card is the shape of every notice inside the window. It reports a fact,
/// it can carry up to two buttons, and it either leaves on its own or waits for
/// the user. The one exception is the store error, which keeps the full-width
/// `NoticeStrip`, which reports a storage failure or recovery outcome.
struct FloatingNotice: Identifiable {
    enum ID: Hashable {
        /// The pool released a background service to stay inside its limit.
        case capacityEviction
        /// The web view cannot use a passkey for sign-in.
        case passkeyUnavailable
        /// A backup holds more workspaces and services than the store.
        case backupOffer
        /// The Mac has no network connection.
        case offline
        /// Paguro muted the microphones that were capturing.
        case microphoneFeedback
        /// Another app sent a link that Paguro cannot open.
        case linkRefused
    }

    /// When the notice leaves the screen.
    enum Dismissal: Equatable {
        /// The notice reports a fact and then goes. `seconds` is the card's own
        /// timer. A `nil` value leaves the removal to the rule that raised the
        /// notice, which already owns a schedule of its own.
        case transient(seconds: Int?)
        /// The notice waits for the user, or for the state that raised it to
        /// end. The stack never holds it back for a notice that leaves on its
        /// own, because the user would then never reach its buttons.
        case untilActed
    }

    let id: ID
    let systemImage: String
    /// The tone of the notice. A card has no lower rule like the strip, so the
    /// symbol tile tint is the one place the tone can show.
    var severity: NoticeSeverity = .info
    let title: String
    /// The explanation under the title, or `nil` when the title says everything.
    var message: String?
    /// At most two buttons under the text, in reading order. Put the action that
    /// Paguro suggests last, where macOS places a default button.
    var actions: [FloatingNoticeAction] = []
    var dismissal: Dismissal = .transient(seconds: nil)
    /// Removes the notice. The owner of the state does the removal, so the card
    /// stays free of the rule that produced it. The close button and a drag to
    /// the right both call it.
    let dismiss: () -> Void

    /// What VoiceOver reads for the notice itself.
    var spokenText: String {
        guard let message else { return title }
        return "\(title). \(message)"
    }
}

/// One button on a floating notice card.
struct FloatingNoticeAction: Identifiable {
    /// A card carries at most two buttons and never repeats a title, so the
    /// title is also the identity.
    var id: String { title }
    let title: String
    let perform: () -> Void
}

/// A notification-style card above the window content.
///
/// It copies the shape of a macOS notification banner: a tinted symbol tile, a
/// short title, a secondary explanation, up to two buttons, a close button that
/// stays quiet until the pointer arrives, and a drag to the right that dismisses
/// the card. The content below keeps its keyboard focus and its clicks, because
/// the card takes no focus and covers only its own frame.
struct FloatingNoticeCard: View {
    let notice: FloatingNotice
    /// The width the stack gives this card. The swipe rule needs it for its
    /// distance threshold and for the opacity while the card leaves.
    let cardWidth: CGFloat

    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @State private var closeButtonIsHovering = false

    /// Horizontal movement of the drag in progress.
    ///
    /// The state belongs to one card. A card that leaves takes its drag with
    /// it, so the next card starts at its own place.
    @State private var dragX: CGFloat = 0

    /// The direction of the current drag, or `nil` before it starts.
    @State private var isHorizontalDrag: Bool?

    /// The longest explanation the card shows. A longer text is cut, so one
    /// notice cannot grow into a page-sized panel.
    private static let messageLineLimit = 4
    private static let symbolTileSize: CGFloat = 26

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: PaguroRadius.surface, style: .continuous)
    }

    var body: some View {
        card
            .offset(x: dragOffset)
            .opacity(dragOpacity)
            // The drag has priority over the controls inside the card. It
            // starts only after a short movement, so a click still reaches the
            // close button and the page below keeps every click outside the
            // card frame.
            .highPriorityGesture(swipeGesture)
            // A notice can leave while a drag runs, for example when its own
            // time ends. A card that takes the place of that notice must start
            // without the movement of the drag before it.
            .onChange(of: notice.id) { resetDrag() }
            .onAppear {
                // The card carries no sound and takes no focus, so VoiceOver
                // needs the announcement to report it.
                AccessibilityNotification.Announcement(notice.spokenText).post()
            }
            // A notice that leaves on its own and owns no other schedule keeps
            // its time here, beside the card that the time belongs to.
            .task(id: notice.id) {
                guard case .transient(let seconds) = notice.dismissal,
                      let seconds else { return }
                try? await Task.sleep(for: .seconds(seconds))
                guard !Task.isCancelled else { return }
                notice.dismiss()
            }
    }

    private var card: some View {
        HStack(alignment: .top, spacing: 10) {
            symbolTile

            VStack(alignment: .leading, spacing: 8) {
                text

                if !notice.actions.isEmpty {
                    actionRow
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            closeButton
        }
        .padding(12)
        .background { surface }
        .overlay { shape.strokeBorder(borderColor, lineWidth: borderWidth) }
        .clipShape(shape)
        // The complete card surface answers the pointer, so a drag that starts
        // on the card never reaches the web page below it.
        .contentShape(shape)
        .shadow(color: shadowColor, radius: 12, y: 4)
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(notice.title)
                .font(.system(size: PaguroTypeSize.body, weight: .semibold))
                .foregroundStyle(PaguroColor.Text.primary)

            if let message = notice.message {
                Text(message)
                    .font(.system(size: PaguroTypeSize.body))
                    .foregroundStyle(PaguroColor.Text.secondary)
                    .lineLimit(Self.messageLineLimit)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // VoiceOver reads the title and the explanation as one notice. The
        // buttons and the close button stay separate elements after it, so each
        // keeps its own label and its own action.
        .accessibilityElement(children: .combine)
        .accessibilityLabel(notice.spokenText)
        // The drag is a pointer action. VoiceOver reaches the same result
        // through this action and through the close button.
        .accessibilityAction(named: "Dismiss") { notice.dismiss() }
    }

    /// The buttons of the notice, at the trailing end under the text.
    ///
    /// They keep the quiet bordered control of the shell. A card reports
    /// something; it does not shout with an accent-filled button over a page
    /// that Paguro does not own.
    private var actionRow: some View {
        HStack(spacing: 8) {
            ForEach(notice.actions) { action in
                Button(action.title) { action.perform() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .font(.paguroCaption)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    /// Moves the card to the right and dismisses it.
    ///
    /// The card uses the drag rule of the notification island cards, because
    /// both shapes copy the same macOS notification behavior.
    private var swipeGesture: some Gesture {
        DragGesture(
            minimumDistance: CGFloat(NotificationIslandSwipeRule.minimumDistance)
        )
        .onChanged { value in
            changeDrag(translation: value.translation)
        }
        .onEnded { value in
            endDrag(translation: value.translation, velocity: value.velocity)
        }
    }

    /// Follows the pointer while the drag stays horizontal.
    ///
    /// The first movement gives the direction. A vertical drag leaves the card
    /// still, so a movement over the page does not move the notice.
    private func changeDrag(translation: CGSize) {
        if isHorizontalDrag == nil {
            isHorizontalDrag = NotificationIslandSwipeRule.isHorizontal(
                translationX: Double(translation.width),
                translationY: Double(translation.height)
            )
        }
        guard isHorizontalDrag == true else { return }
        dragX = translation.width
    }

    /// Dismisses the card, or returns it to its place.
    private func endDrag(translation: CGSize, velocity: CGSize) {
        let wasHorizontal = isHorizontalDrag == true
        isHorizontalDrag = nil
        guard wasHorizontal else {
            dragX = 0
            return
        }
        let width = Double(cardWidth)
        guard NotificationIslandSwipeRule.shouldDismiss(
            dragX: Double(translation.width),
            velocityX: Double(velocity.width),
            cardWidth: width
        ) else {
            withAnimation(returnAnimation) {
                dragX = 0
            }
            return
        }
        // Reduce Motion removes the travel. The card then leaves with the fade
        // of the stack.
        if !reduceMotion {
            withAnimation(.easeOut(duration: 0.18)) {
                dragX = CGFloat(
                    NotificationIslandSwipeRule.releaseOffset(cardWidth: width)
                )
            }
        }
        // The same action as the close button. The owner of the state removes
        // the notice, and the stack ends the movement with its transition.
        notice.dismiss()
    }

    private func resetDrag() {
        isHorizontalDrag = nil
        dragX = 0
    }

    private var returnAnimation: Animation {
        reduceMotion
            ? .easeOut(duration: 0.18)
            : .spring(duration: 0.35, bounce: 0.2)
    }

    /// Gives the horizontal card position during a drag.
    private var dragOffset: CGFloat {
        CGFloat(
            NotificationIslandSwipeRule.displayOffset(
                dragX: Double(dragX),
                cardWidth: Double(cardWidth),
                reduceMotion: reduceMotion
            )
        )
    }

    /// Gives the card opacity during a drag.
    private var dragOpacity: Double {
        NotificationIslandSwipeRule.displayOpacity(
            offset: Double(dragOffset),
            cardWidth: Double(cardWidth),
            reduceMotion: reduceMotion
        )
    }

    /// The symbol, in the tint of the severity.
    ///
    /// The strip carries its severity in a lower rule as well. A card has no
    /// rule, so the tile is the one place the tone shows. An informational card
    /// keeps the accent tint, and a warning takes the warning tint.
    private var symbolTile: some View {
        let tint = notice.severity.tint
        return RoundedRectangle(cornerRadius: PaguroRadius.icon, style: .continuous)
            .fill(tint.opacity(0.16))
            .frame(width: Self.symbolTileSize, height: Self.symbolTileSize)
            .overlay {
                Image(systemName: notice.systemImage)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .accessibilityHidden(true)
    }

    private var closeButton: some View {
        Button(action: notice.dismiss) {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(PaguroColor.Text.secondary)
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // A macOS notification keeps its close control quiet until the pointer
        // arrives. It stays visible, because a control that disappears also
        // disappears for keyboard focus.
        .opacity(closeButtonIsHovering ? 1 : 0.5)
        .onHover { closeButtonIsHovering = $0 }
        .help("Dismiss")
        .accessibilityLabel("Dismiss notice")
    }

    /// The card surface for the running system and the user's settings.
    ///
    /// Reduce Transparency wins over every glass form, because the card sits
    /// above a web page that Paguro does not control.
    @ViewBuilder
    private var surface: some View {
        if appState.liquidGlassStyle == .off {
            shape.fill(PaguroColor.Solid.card)
        } else if reduceTransparency {
            shape.fill(Color(nsColor: .windowBackgroundColor))
        } else if #available(macOS 26, *), appState.liquidGlassStyle != .off {
            glassSurface
        } else {
            materialSurface
        }
    }

    @available(macOS 26, *)
    @ViewBuilder
    private var glassSurface: some View {
        let tint = PaguroColor.Fill.glassTint(intensity: appState.liquidGlassIntensity)
        switch appState.liquidGlassStyle {
        case .system, .clear:
            Rectangle().fill(.clear).glassEffect(.regular, in: shape)
        case .off, .regular:
            Rectangle().fill(.clear).glassEffect(.regular.tint(tint), in: shape)
        }
    }

    private var materialSurface: some View {
        ZStack {
            shape.fill(.regularMaterial)
            shape.fill(
                PaguroColor.Fill.shellMaterialTint(intensity: appState.liquidGlassIntensity)
            )
        }
    }

    /// A hairline separates the card from a bright page. Increase Contrast
    /// makes it a full border, because the shadow alone can disappear over a
    /// busy page.
    private var borderColor: Color {
        colorSchemeContrast == .increased ? PaguroColor.shellBorder : PaguroColor.hairline
    }

    private var borderWidth: CGFloat {
        colorSchemeContrast == .increased ? 1 : 0.5
    }

    private var shadowColor: Color {
        .black.opacity(colorScheme == .dark ? 0.44 : 0.18)
    }
}

/// The top-trailing host for the floating notice cards.
///
/// It owns the order of the cards and their movement. The newest card takes the
/// top place, like a macOS notification, and the older cards move down.
/// `FloatingNoticeStackRule` decides which cards fit.
struct FloatingNoticeStack: View {
    let notices: [FloatingNotice]
    /// The width of the content below, which the card must not exceed.
    let availableWidth: CGFloat
    /// The gap above the first card. `ContentView` reads it from
    /// `FloatingNoticeLayout`, because the chrome above the cards belongs to the
    /// window layout and not to this stack.
    let topInset: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var order: [FloatingNotice.ID] = []

    private var cardWidth: CGFloat {
        CGFloat(FloatingNoticeLayout.width(availableWidth: Double(availableWidth)))
    }

    /// The visible cards, newest first.
    private var orderedNotices: [FloatingNotice] {
        let newestFirst = order.compactMap { id in notices.first { $0.id == id } }
        let visible = Set(
            FloatingNoticeStackRule.visible(
                newestFirst: newestFirst.map(\.id),
                staysUntilActed: Set(
                    newestFirst.filter { $0.dismissal == .untilActed }.map(\.id)
                )
            )
        )
        return newestFirst.filter { visible.contains($0.id) }
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: CGFloat(FloatingNoticeLayout.cardSpacing)) {
            ForEach(orderedNotices) { notice in
                FloatingNoticeCard(notice: notice, cardWidth: cardWidth)
                    .frame(width: cardWidth)
                    .transition(transition)
            }
        }
        .padding(.top, topInset)
        .padding(.horizontal, CGFloat(FloatingNoticeLayout.edgeInset))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .animation(motion, value: order)
        .animation(motion, value: topInset)
        .onAppear { updateOrder() }
        .onChange(of: notices.map(\.id)) { updateOrder() }
    }

    /// Puts a new notice at the top and drops the notices that are gone.
    private func updateOrder() {
        let current = notices.map(\.id)
        let kept = order.filter(current.contains)
        let added = current.filter { !kept.contains($0) }
        order = added.reversed() + kept
    }

    private var transition: AnyTransition {
        // Reduce Motion removes the travel and keeps the change readable.
        reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity)
    }

    private var motion: Animation {
        reduceMotion ? .easeOut(duration: 0.2) : .easeOut(duration: 0.28)
    }
}
