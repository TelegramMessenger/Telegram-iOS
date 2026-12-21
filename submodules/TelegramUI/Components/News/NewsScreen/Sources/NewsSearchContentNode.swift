import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import AccountContext
import TelegramCore
import TelegramPresentationData
import SearchUI
import ComponentFlow
import CoreList
import CoreListComponentHost
import LottieComponent
import MultilineTextComponent
import NewsFeedSupport
import NewsFeedComponents

/// How many posts one search asks for. `feed.getForYou` has no offset, so this is the whole result.
private let newsSearchLimit: Int32 = 50
/// Typing pauses this long before the query goes to the server.
private let newsSearchDelay: Double = 0.3

/// News search: the server's For you search (`feed.getForYou` with a query), one page per query, as feed rows.
final class NewsSearchContentNode: SearchDisplayControllerContentNode {
    private enum Results {
        case posts(entries: [EngineFeedEntry], messages: [EngineMessage.Id: EngineMessage])
        case failed
    }

    private let context: AccountContext
    private var presentationData: PresentationData
    private let itemEnvironment: (NewsFeedListView) -> NewsFeedItemEnvironment?
    private let listView = NewsFeedListView()

    private var query = ""
    /// The last answer, for the query it was for: shown until the next query's answer arrives.
    private var results: (query: String, results: Results)?
    private let searchDisposable = MetaDisposable()
    private let isSearchingPromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    private var validLayout: (layout: ContainerViewLayout, navigationBarHeight: CGFloat)?
    /// A query with no posts: the chat list search's empty state (`ChatListSearchListPaneNode`), the duck reading over
    /// "No Results" and "There were no results for …", centred between the search bar and the keyboard.
    private let emptyResultsAnimation = ComponentView<Empty>()
    private let emptyResultsTitle = ComponentView<Empty>()
    private let emptyResultsText = ComponentView<Empty>()
    /// A drag of the results began.
    var willBeginDragging: (() -> Void)?

    override var isSearching: Signal<Bool, NoError> {
        return self.isSearchingPromise.get()
    }

    init(context: AccountContext, presentationData: PresentationData, itemEnvironment: @escaping (NewsFeedListView) -> NewsFeedItemEnvironment?) {
        self.context = context
        self.presentationData = presentationData
        self.itemEnvironment = itemEnvironment

        super.init()

        self.listView.reduceMotion = presentationData.reduceMotion
        self.view.addSubview(self.listView)
        self.listView.onWillBeginDragging = { [weak self] in
            self?.dismissInput?()
            self?.willBeginDragging?()
        }
        self.listView.readMetrics = NewsReadMetrics(engine: context.engine, surface: .search, recommendation: { [weak self] messageId in
            return self?.recommendation(for: messageId)
        })
    }

    /// The recommendation a result came with: the search's answer.
    func recommendation(for messageId: EngineMessage.Id) -> EngineFeedRecommendation? {
        guard let current = self.results, case let .posts(entries, _) = current.results else {
            return nil
        }
        for entry in entries {
            if let recommendation = entry.recommendations?.first(where: { $0.messageId == messageId }) {
                return recommendation
            }
        }
        return nil
    }

    /// News is on screen and the app in the foreground: the results' reads count.
    func setReadMetricsActive(_ isActive: Bool) {
        self.listView.readMetrics?.setState(isActive: isActive, isShown: true)
    }

    /// The search is closing: its results' reads end and are sent now. Not when this node goes away: an accessibility
    /// client (VoiceOver, a UI test driver) keeps a closed search's views, this node included, in UIKit's element cache
    /// until the next navigation.
    func endReadMetrics() {
        self.listView.readMetrics = nil
    }

    deinit {
        self.searchDisposable.dispose()
    }

    override func updatePresentationData(_ presentationData: PresentationData) {
        self.presentationData = presentationData
        self.listView.reduceMotion = presentationData.reduceMotion
        self.updateResults(scrollToTop: false)
    }

    override func searchTextUpdated(text: String) {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query != self.query else {
            return
        }
        self.query = query
        self.search()
    }

    private func search() {
        let query = self.query
        if query.isEmpty {
            self.searchDisposable.set(nil)
            self.isSearchingPromise.set(false)
            self.results = nil
            self.updateResults(scrollToTop: false)
            return
        }
        self.isSearchingPromise.set(true)
        let engine = self.context.engine
        // The delay comes before the request, so a query replaced while typing is never sent.
        let signal: Signal<Results, NoError> = (Signal<[EngineFeedEntry]?, NoError>.complete()
        |> delay(newsSearchDelay, queue: .mainQueue())
        |> then(engine.feed.searchForYouPosts(query: query, limit: newsSearchLimit)))
        |> mapToSignal { entries -> Signal<Results, NoError> in
            guard let entries else {
                return .single(.failed)
            }
            if entries.isEmpty {
                return .single(.posts(entries: [], messages: [:]))
            }
            // Kept live, so a post edited or deleted meanwhile updates its row.
            return newsFeedMessages(engine: engine, ids: .single(entries.flatMap(\.messageIds)))
            |> map { loaded -> Results in
                return .posts(entries: entries, messages: loaded.messages)
            }
        }
        self.searchDisposable.set((signal
        |> deliverOnMainQueue).start(next: { [weak self] results in
            guard let self, self.query == query else {
                return
            }
            let isNewQuery = self.results?.query != query
            self.results = (query, results)
            self.isSearchingPromise.set(false)
            self.updateResults(scrollToTop: isNewQuery)
        }))
    }

    override func containerLayoutUpdated(_ layout: ContainerViewLayout, navigationBarHeight: CGFloat, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, navigationBarHeight: navigationBarHeight, transition: transition)
        self.validLayout = (layout, navigationBarHeight)
        transition.updateFrame(view: self.listView, frame: CGRect(origin: CGPoint(), size: layout.size))
        self.updateResults(scrollToTop: false, transition: CoreListTransition(transition))
    }

    override func scrollToTop() {
        self.listView.scrollToTop()
    }

    /// Show more on one of the results: the rows are laid out again on `transition`, the post growing on screen only
    /// and the window first widened so the rows under it slide down (`NewsFeedListView.prepareTextExpansion`).
    func textExpansionChanged(identity: AnyHashable, expands: Bool, transition: CoreListTransition) {
        if expands {
            self.listView.prepareTextExpansion(identity: identity, duration: transition.duration)
        }
        self.updateResults(scrollToTop: false, transition: transition)
    }

    private func updateResults(scrollToTop: Bool, transition: CoreListTransition = .immediate) {
        guard let (layout, navigationBarHeight) = self.validLayout else {
            return
        }
        let insets = UIEdgeInsets(top: navigationBarHeight, left: layout.safeInsets.left, bottom: layout.insets(options: [.input]).bottom, right: layout.safeInsets.right)
        let strings = self.presentationData.strings

        var items: [CoreListComponentItem] = []
        if !self.query.isEmpty, let (resultsQuery, results) = self.results {
            switch results {
            case let .posts(entries, messages):
                if let environment = self.itemEnvironment(self.listView) {
                    // CoreList rejects a repeated identity with a precondition failure; never hand it one.
                    var usedIdentities = Set<AnyHashable>()
                    for entry in newsResolvedEntries(entries, availableMessageIds: Set(messages.keys)) {
                        // Highlighted: the query these results answer (the field may hold a newer one, still waiting).
                        if let item = newsPostItem(entry: entry, messages: messages, environment: environment, searchQuery: resultsQuery), usedIdentities.insert(item.identity).inserted {
                            items.append(item)
                        }
                    }
                }
            case .failed:
                items.append(newsStatusItem(presentationData: self.presentationData, text: strings.News_Error_Text, actionTitle: strings.News_Error_Retry, action: { [weak self] in
                    self?.search()
                }))
            }
        }
        let scrollTo = scrollToTop && !items.isEmpty ? CoreListScrollTarget(index: 0, pointOffset: 0.0) : nil
        self.listView.update(size: layout.size, insets: insets, items: items, scrollTo: scrollTo, anchorMode: .automatic, transition: transition)

        // As the posts, the last answer's state stays until the next query's answer arrives.
        var emptyQuery: String?
        if !self.query.isEmpty, let (query, results) = self.results, case .posts = results, items.isEmpty {
            emptyQuery = query
        }
        self.updateEmptyResults(query: emptyQuery, size: layout.size, insets: insets)
    }

    /// The chat list search's empty state for `query`, or none (`nil`): its sizes and spacing, the sticker played once as
    /// it appears and again on a tap, everything fading in and out.
    private func updateEmptyResults(query: String?, size: CGSize, insets: UIEdgeInsets) {
        let fadeTransition = ComponentTransition(animation: .curve(duration: 0.2, curve: .easeInOut))
        guard let query else {
            for view in [self.emptyResultsAnimation.view, self.emptyResultsTitle.view, self.emptyResultsText.view] {
                if let view, view.superview != nil {
                    fadeTransition.setAlpha(view: view, alpha: 0.0, completion: { [weak view] completed in
                        if completed {
                            view?.removeFromSuperview()
                        }
                    })
                }
            }
            return
        }
        let theme = self.presentationData.theme
        let strings = self.presentationData.strings
        let padding: CGFloat = 16.0
        let textWidth = size.width - insets.left - insets.right - padding * 2.0
        let animationSize = CGSize(width: 148.0, height: 148.0)
        let animationSpacing: CGFloat = 8.0
        let textSpacing: CGFloat = 8.0

        let titleSize = self.emptyResultsTitle.update(
            transition: .immediate,
            component: AnyComponent(MultilineTextComponent(
                text: .plain(NSAttributedString(string: strings.ChatList_Search_NoResults, font: Font.semibold(NewsFeedTypography(lists: self.presentationData).fontSize(17.0)), textColor: theme.list.freeTextColor)),
                horizontalAlignment: .center,
                maximumNumberOfLines: 0
            )),
            environment: {},
            containerSize: CGSize(width: textWidth, height: size.height)
        )
        let textSize = self.emptyResultsText.update(
            transition: .immediate,
            component: AnyComponent(MultilineTextComponent(
                text: .plain(NSAttributedString(string: strings.ChatList_Search_NoResultsQueryDescription(query).string, font: Font.regular(NewsFeedTypography(lists: self.presentationData).fontSize(15.0)), textColor: theme.list.freeTextColor)),
                horizontalAlignment: .center,
                maximumNumberOfLines: 0,
                lineSpacing: 0.2
            )),
            environment: {},
            containerSize: CGSize(width: textWidth, height: size.height)
        )
        let _ = self.emptyResultsAnimation.update(
            transition: .immediate,
            component: AnyComponent(LottieComponent(
                content: LottieComponent.AppBundleContent(name: "ChatListNoResults")
            )),
            environment: {},
            containerSize: animationSize
        )

        let totalHeight = animationSize.height + animationSpacing + titleSize.height + textSpacing + textSize.height
        let animationY = insets.top + floorToScreenPixels((size.height - insets.top - insets.bottom - totalHeight) / 2.0)
        let animationFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((size.width - animationSize.width) / 2.0), y: animationY), size: animationSize)
        let titleFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((size.width - titleSize.width) / 2.0), y: animationFrame.maxY + animationSpacing), size: titleSize)
        let textFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((size.width - textSize.width) / 2.0), y: titleFrame.maxY + textSpacing), size: textSize)

        for (componentView, frame) in [(self.emptyResultsAnimation, animationFrame), (self.emptyResultsTitle, titleFrame), (self.emptyResultsText, textFrame)] {
            guard let view = componentView.view else {
                continue
            }
            let appears = view.superview == nil || view.alpha < 1.0
            if view.superview == nil {
                view.alpha = 0.0
                self.view.addSubview(view)
                if let animationView = view as? LottieComponent.View {
                    animationView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.emptyResultsAnimationTapped)))
                }
            }
            view.frame = frame
            if appears {
                fadeTransition.setAlpha(view: view, alpha: 1.0)
                (view as? LottieComponent.View)?.playOnce()
            }
        }
    }

    @objc private func emptyResultsAnimationTapped() {
        if let view = self.emptyResultsAnimation.view as? LottieComponent.View, !view.isPlaying {
            view.playOnce()
        }
    }
}
