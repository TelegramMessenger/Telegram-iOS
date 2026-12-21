import Foundation
import SwiftSignalKit
import ComponentFlow
import AccountContext
import TelegramCore
import TelegramNotices
import TelegramUIPreferences
import CoreListComponentHost
import NewsFeedSupport
import NewsFeedComponents

/// For you's pinch hint (the design of 2026-12-05): a row after the first post in Expanded and the second in Compact
/// (`newsPinchHintRowIndex`) whose card loops the pinch into the other layout. It shows until a pinch switches the feed's
/// mode and for at most three visits (`NewsPinchHintState`), both kept in the account's notices, read here as the screen
/// starts (a local read: the cached feed's first pass already has the row). Like the interests block it is no post: no
/// feed position, not in the skeleton, no read metrics, nothing for ads' placement or the New posts pill.
final class NewsPinchHint {
    static let identity = AnyHashable("pinch-hint")

    private let context: AccountContext
    private(set) var state = NewsPinchHintState()
    private var noticesDisposable: Disposable?
    /// A pinch was stored here and the notice has not read it back yet.
    private var pinchIsBeingStored = false

    /// The row came or went.
    var updated: (() -> Void)?

    init(context: AccountContext) {
        self.context = context
        #if DEBUG
        // A debug build launched with TG_NEWS_PINCH_HINT=1 shows the hint whatever the notices say, through pinches too,
        // and stores nothing: for recording it.
        self.state.isForced = ProcessInfo.processInfo.environment["TG_NEWS_PINCH_HINT"] == "1"
        #endif
        self.noticesDisposable = (ApplicationSpecificNotice.newsPinchHint(engine: context.engine)
        |> deliverOnMainQueue).start(next: { [weak self] notices in
            guard let self else {
                return
            }
            let wasShown = self.state.isShown
            // A pinch stored here holds until the notice reads it back, so an older reading never brings the row back.
            if notices.pinched {
                self.pinchIsBeingStored = false
            }
            self.state.pinched = notices.pinched || self.pinchIsBeingStored
            // As stored: a count written here comes back once stored (the visit it began is latched meanwhile), and Clear
            // Tips' reset shows the hint again.
            self.state.visits = Int(notices.visits)
            if self.state.isShown != wasShown {
                self.updated?()
            }
        })
    }

    deinit {
        self.noticesDisposable?.dispose()
    }

    var isShown: Bool {
        return self.state.isShown
    }

    /// The row is half on screen with For you shown and News on screen: the first time on a visit counts it.
    func seen() {
        guard let count = self.state.seen() else {
            return
        }
        let _ = ApplicationSpecificNotice.setNewsPinchHintVisits(engine: self.context.engine, count: Int32(clamping: count)).startStandalone()
    }

    /// A pinch switched the feed's mode: the hint is gone for good. No update of its own: the pinch's morph pass, which
    /// follows at once, takes the row out.
    func pinched() {
        guard self.state.didPinch() else {
            return
        }
        self.pinchIsBeingStored = true
        let _ = ApplicationSpecificNotice.setNewsPinchHintPinched(engine: self.context.engine).startStandalone()
    }

    /// News left its tab: a third visit's hint goes.
    func endVisit() {
        let wasShown = self.state.isShown
        self.state.endVisit()
        if self.state.isShown != wasShown {
            self.updated?()
        }
    }

    /// The row, in the variant of the feed's mode: the Expanded list's card pinches in, the Compact list's out.
    func item(environment: NewsFeedItemEnvironment) -> CoreListComponentItem {
        let presentationData = environment.presentationData
        let direction: NewsPinchHintDirection = environment.displayMode == .expanded ? .pinchIn : .pinchOut
        let strings = presentationData.strings
        return CoreListComponentItem(identity: NewsPinchHint.identity, component: AnyComponent(NewsPinchHintComponent(
            theme: presentationData.theme,
            typography: NewsFeedTypography(lists: presentationData),
            direction: direction,
            caption: direction == .pinchIn ? strings.News_PinchHint_Collapse : strings.News_PinchHint_Expand,
            reduceMotion: presentationData.reduceMotion
        )))
    }
}
