import Foundation
import UIKit
import Display
import ComponentFlow
import SwiftSignalKit
import ViewControllerComponent
import ResizableSheetComponent
import TelegramPresentationData
import AccountContext
import TelegramCore
import TelegramUIPreferences
import TranslateUI
import MultilineTextComponent
import ListSectionComponent
import ListActionItemComponent
import GlassBarButtonComponent
import BundleIconComponent
import ButtonComponent
import AvatarComponent
import UndoUI
import NewsFeedSupport
import NewsFeedComponents

/// The device's values the sheet shows, read before it is pushed: the sheet slides in by the height of its first layout
/// (`ResizableSheetComponent.animateIn`), so a first layout without its sections slid it in from mid-screen.
struct NewsSettingsSheetData {
    let settings: EngineFeedSettings?
    let interests: EngineInterestCategories?
    let counts: EngineFeedChannelCounts
    let appTranslationSettings: TranslationSettings
}

func newsSettingsSheetData(context: AccountContext) -> Signal<NewsSettingsSheetData, NoError> {
    let engine = context.engine
    return combineLatest(engine.feed.settings(), engine.feed.interestCategories(), engine.feed.channelCounts(), newsAppTranslationSettings(context: context))
    |> map { settings, interests, counts, appTranslationSettings -> NewsSettingsSheetData in
        return NewsSettingsSheetData(settings: settings, interests: interests, counts: counts, appTranslationSettings: appTranslationSettings)
    }
}

/// What the sheet shows: a section only once its values are read (never the defaults).
private struct NewsSettingsSheetState: Equatable {
    var categories: [EngineInterestCategory]
    var selectedInterests: [Int32]?
    var sources: NewsSettingsSources?
    var archivedChannelCount: Int
    var folders: [EngineFeedChannelCounts.Folder]
    var translation: NewsSettingsTranslation?
    var hiddenChannels: NewsHiddenChannelsList
}

/// The interests' chips in a section's card, in rows from the leading edge.
private final class NewsSettingsChipsComponent: Component {
    let context: AccountContext
    let theme: PresentationTheme
    let typography: NewsFeedTypography
    let chips: [NewsChipsBlockComponent.Chip]
    let action: (AnyHashable) -> Void

    init(context: AccountContext, theme: PresentationTheme, typography: NewsFeedTypography, chips: [NewsChipsBlockComponent.Chip], action: @escaping (AnyHashable) -> Void) {
        self.context = context
        self.theme = theme
        self.typography = typography
        self.chips = chips
        self.action = action
    }

    static func ==(lhs: NewsSettingsChipsComponent, rhs: NewsSettingsChipsComponent) -> Bool {
        return lhs.context === rhs.context && lhs.theme === rhs.theme && lhs.typography == rhs.typography && lhs.chips == rhs.chips
    }

    final class View: UIView {
        private var chipViews: [AnyHashable: ComponentView<Empty>] = [:]

        func update(component: NewsSettingsChipsComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            let sideInset: CGFloat = 16.0
            let verticalInset: CGFloat = 12.0
            let spacing: CGFloat = 8.0
            let maxRowWidth = max(1.0, availableSize.width - sideInset * 2.0)

            var validIds = Set<AnyHashable>()
            var x = sideInset
            var y = verticalInset
            var rowHeight: CGFloat = 0.0
            for chip in component.chips {
                validIds.insert(chip.id)
                let view: ComponentView<Empty>
                if let current = self.chipViews[chip.id] {
                    view = current
                } else {
                    view = ComponentView()
                    self.chipViews[chip.id] = view
                }
                let action = component.action
                let size = view.update(
                    transition: transition,
                    component: AnyComponent(NewsChipComponent(context: component.context, theme: component.theme, typography: component.typography, content: chip.content, isSelected: chip.isSelected, action: {
                        action(chip.id)
                    })),
                    environment: {},
                    containerSize: CGSize(width: maxRowWidth, height: component.typography.lineMeasure(34.0))
                )
                if x > sideInset && x + size.width > sideInset + maxRowWidth {
                    x = sideInset
                    y += rowHeight + spacing
                    rowHeight = 0.0
                }
                if let chipView = view.view {
                    if chipView.superview == nil {
                        self.addSubview(chipView)
                    }
                    transition.setFrame(view: chipView, frame: CGRect(origin: CGPoint(x: x, y: y), size: size))
                }
                x += size.width + spacing
                rowHeight = max(rowHeight, size.height)
            }
            for (id, view) in self.chipViews where !validIds.contains(id) {
                view.view?.removeFromSuperview()
                self.chipViews.removeValue(forKey: id)
            }
            return CGSize(width: availableSize.width, height: y + rowHeight + verticalInset)
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, transition: transition)
    }
}

/// A hidden channel's Unhide pill, as the list's other row buttons (a community request's Add).
private final class NewsSettingsUnhideButtonComponent: Component {
    let theme: PresentationTheme
    let title: String
    let action: () -> Void

    init(theme: PresentationTheme, title: String, action: @escaping () -> Void) {
        self.theme = theme
        self.title = title
        self.action = action
    }

    static func ==(lhs: NewsSettingsUnhideButtonComponent, rhs: NewsSettingsUnhideButtonComponent) -> Bool {
        return lhs.theme === rhs.theme && lhs.title == rhs.title
    }

    final class View: UIView {
        private let button = ComponentView<Empty>()

        func update(component: NewsSettingsUnhideButtonComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            let theme = component.theme
            // The row hands its accessory its whole size: the pill is 30 pt tall, as wide as its title.
            let size = self.button.update(
                transition: transition,
                component: AnyComponent(ButtonComponent(
                    background: ButtonComponent.Background(
                        style: .glass,
                        color: theme.list.itemCheckColors.fillColor,
                        foreground: theme.list.itemCheckColors.foregroundColor,
                        pressedColor: theme.list.itemCheckColors.fillColor.withMultipliedAlpha(0.9),
                        cornerRadius: 15.0
                    ),
                    content: AnyComponentWithIdentity(id: "title", component: AnyComponent(ButtonTextContentComponent(
                        text: component.title,
                        badge: 0,
                        textColor: theme.list.itemCheckColors.foregroundColor,
                        fontSize: 15.0,
                        badgeBackground: theme.list.itemCheckColors.foregroundColor,
                        badgeForeground: theme.list.itemCheckColors.fillColor
                    ))),
                    fitToContentWidth: true,
                    action: component.action
                )),
                environment: {},
                containerSize: CGSize(width: min(availableSize.width, 200.0), height: 30.0)
            )
            if let view = self.button.view {
                if view.superview == nil {
                    self.addSubview(view)
                }
                transition.setFrame(view: view, frame: CGRect(origin: CGPoint(), size: size))
            }
            return size
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, transition: transition)
    }
}

/// The sheet's sections: Interests, Show in Added, Translation, Hidden Channels.
private final class NewsSettingsContentComponent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let context: AccountContext
    let theme: PresentationTheme
    let sheetState: NewsSettingsSheetState
    let boundsUpdated: ActionSlot<ResizableSheetComponentEnvironment.BoundsUpdate>
    let toggleInterest: (Int32) -> Void
    let setArchiveIncluded: (Bool) -> Void
    let setFolder: (Int32, Bool) -> Void
    let setTranslationOn: (Bool) -> Void
    let openTranslateTo: () -> Void
    let openDoNotTranslate: () -> Void
    let unhide: (EnginePeer.Id) -> Void
    /// Where the visible area ends and the content does, in the content's coordinates, and whether the user scrolled.
    let visibleAreaChanged: (_ visibleBottom: CGFloat, _ contentBottom: CGFloat, _ isInteractive: Bool) -> Void

    init(
        context: AccountContext,
        theme: PresentationTheme,
        sheetState: NewsSettingsSheetState,
        boundsUpdated: ActionSlot<ResizableSheetComponentEnvironment.BoundsUpdate>,
        toggleInterest: @escaping (Int32) -> Void,
        setArchiveIncluded: @escaping (Bool) -> Void,
        setFolder: @escaping (Int32, Bool) -> Void,
        setTranslationOn: @escaping (Bool) -> Void,
        openTranslateTo: @escaping () -> Void,
        openDoNotTranslate: @escaping () -> Void,
        unhide: @escaping (EnginePeer.Id) -> Void,
        visibleAreaChanged: @escaping (CGFloat, CGFloat, Bool) -> Void
    ) {
        self.context = context
        self.theme = theme
        self.sheetState = sheetState
        self.boundsUpdated = boundsUpdated
        self.toggleInterest = toggleInterest
        self.setArchiveIncluded = setArchiveIncluded
        self.setFolder = setFolder
        self.setTranslationOn = setTranslationOn
        self.openTranslateTo = openTranslateTo
        self.openDoNotTranslate = openDoNotTranslate
        self.unhide = unhide
        self.visibleAreaChanged = visibleAreaChanged
    }

    static func ==(lhs: NewsSettingsContentComponent, rhs: NewsSettingsContentComponent) -> Bool {
        return lhs.context === rhs.context && lhs.theme === rhs.theme && lhs.sheetState == rhs.sheetState
    }

    final class View: UIView {
        private let interestsSection = ComponentView<Empty>()
        private let sourcesSection = ComponentView<Empty>()
        private let translationSection = ComponentView<Empty>()
        private let hiddenSection = ComponentView<Empty>()
        private var component: NewsSettingsContentComponent?
        private var isBoundsConnected = false
        private var visibleBottom: CGFloat?
        private var contentBottom: CGFloat = 0.0

        func update(component: NewsSettingsContentComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<ViewControllerComponentContainer.Environment>, transition: ComponentTransition) -> CGSize {
            let environment = environment[ViewControllerComponentContainer.Environment.self].value
            self.component = component
            if !self.isBoundsConnected {
                self.isBoundsConnected = true
                component.boundsUpdated.connect { [weak self] update in
                    guard let self, let component = self.component else {
                        return
                    }
                    self.visibleBottom = update.contentBounds.maxY
                    component.visibleAreaChanged(update.contentBounds.maxY, self.contentBottom, update.isInteractive)
                }
            }

            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
            let strings = environment.strings
            let theme = component.theme
            let sheetState = component.sheetState
            let sideInset: CGFloat = 16.0 + environment.safeInsets.left
            let sectionWidth = availableSize.width - sideInset - 16.0 - environment.safeInsets.right
            let sectionSpacing: CGFloat = 24.0
            let baseFontSize = presentationData.listsFontSize.baseDisplaySize
            let headerFont = Font.regular(presentationData.listsFontSize.itemListBaseHeaderFontSize)

            let sectionText: (String) -> AnyComponent<Empty> = { text in
                return AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: text, font: headerFont, textColor: theme.list.freeTextColor)),
                    maximumNumberOfLines: 0
                ))
            }
            let titleWithSubtitle: (String, String?) -> AnyComponent<Empty> = { title, subtitle in
                var items: [AnyComponentWithIdentity<Empty>] = [AnyComponentWithIdentity(id: 0, component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: title, font: Font.regular(baseFontSize), textColor: theme.list.itemPrimaryTextColor)),
                    maximumNumberOfLines: 1
                )))]
                if let subtitle {
                    items.append(AnyComponentWithIdentity(id: 1, component: AnyComponent(MultilineTextComponent(
                        text: .plain(NSAttributedString(string: subtitle, font: Font.regular(floor(baseFontSize * 14.0 / 17.0)), textColor: theme.list.itemSecondaryTextColor)),
                        maximumNumberOfLines: 1
                    ))))
                }
                return AnyComponent(VStack(items, alignment: .left, spacing: 2.0))
            }

            var contentHeight: CGFloat = 76.0 + 15.0
            let place: (ComponentView<Empty>, AnyComponent<Empty>?) -> Void = { section, sectionComponent in
                guard let sectionComponent else {
                    if let view = section.view, view.superview != nil {
                        view.removeFromSuperview()
                    }
                    return
                }
                section.parentState = state
                let size = section.update(transition: transition, component: sectionComponent, environment: {}, containerSize: CGSize(width: sectionWidth, height: 100000.0))
                let frame = CGRect(origin: CGPoint(x: sideInset, y: contentHeight), size: size)
                if let view = section.view {
                    if view.superview == nil {
                        self.addSubview(view)
                        view.frame = frame
                        transition.animateAlpha(view: view, from: 0.0, to: 1.0)
                    } else {
                        transition.setFrame(view: view, frame: frame)
                    }
                }
                contentHeight += size.height + sectionSpacing
            }

            // Interests: For you's categories as the interests block's chips.
            var interestsComponent: AnyComponent<Empty>?
            if !sheetState.categories.isEmpty, let selectedInterests = sheetState.selectedInterests {
                let selected = Set(selectedInterests)
                let chips = sheetState.categories.map { category in
                    NewsChipsBlockComponent.Chip(id: AnyHashable(category.id), content: NewsChipContent(category: category), isSelected: selected.contains(category.id))
                }
                interestsComponent = AnyComponent(ListSectionComponent(
                    theme: theme,
                    style: .glass,
                    header: sectionText(strings.News_Settings_Interests_Header),
                    footer: sectionText(strings.News_Settings_Interests_Footer),
                    items: [AnyComponentWithIdentity(id: "chips", component: AnyComponent(NewsSettingsChipsComponent(
                        context: component.context,
                        theme: theme,
                        typography: NewsFeedTypography(lists: presentationData),
                        chips: chips,
                        action: { id in
                            if let id = id.base as? Int32 {
                                component.toggleInterest(id)
                            }
                        }
                    )))]
                ))
            }
            place(self.interestsSection, interestsComponent)

            // Show in Added: the archive, then the folders (on: in `filterIds`; none on: every channel).
            var sourcesComponent: AnyComponent<Empty>?
            if let sources = sheetState.sources {
                var items: [AnyComponentWithIdentity<Empty>] = []
                items.append(AnyComponentWithIdentity(id: "archive", component: AnyComponent(ListActionItemComponent(
                    theme: theme,
                    style: .glass,
                    title: titleWithSubtitle(strings.News_Settings_Added_Archived, strings.News_Settings_ChannelCount(Int32(clamping: sheetState.archivedChannelCount))),
                    accessory: .toggle(ListActionItemComponent.Toggle(style: .regular, isOn: !sources.excludeArchive, action: { isOn in
                        component.setArchiveIncluded(isOn)
                    })),
                    action: nil
                ))))
                let selected = Set(sources.filterIds)
                for folder in sheetState.folders {
                    items.append(AnyComponentWithIdentity(id: AnyHashable(folder.id), component: AnyComponent(ListActionItemComponent(
                        theme: theme,
                        style: .glass,
                        title: titleWithSubtitle(folder.title.text, strings.News_Settings_ChannelCount(Int32(clamping: folder.channelCount))),
                        accessory: .toggle(ListActionItemComponent.Toggle(style: .regular, isOn: selected.contains(folder.id), action: { isOn in
                            component.setFolder(folder.id, isOn)
                        })),
                        action: nil
                    ))))
                }
                sourcesComponent = AnyComponent(ListSectionComponent(
                    theme: theme,
                    style: .glass,
                    header: sectionText(strings.News_Settings_Added_Header),
                    footer: sectionText(strings.News_Settings_Added_Footer),
                    items: items
                ))
            }
            place(self.sourcesSection, sourcesComponent)

            // Translation: on while a target is set; its language and exclusions only then.
            var translationComponent: AnyComponent<Empty>?
            if let translation = sheetState.translation {
                var items: [AnyComponentWithIdentity<Empty>] = []
                items.append(AnyComponentWithIdentity(id: "translate", component: AnyComponent(ListActionItemComponent(
                    theme: theme,
                    style: .glass,
                    title: titleWithSubtitle(strings.News_Settings_Translation_TranslatePosts, nil),
                    accessory: .toggle(ListActionItemComponent.Toggle(style: .regular, isOn: translation.target != nil, action: { isOn in
                        component.setTranslationOn(isOn)
                    })),
                    action: nil
                ))))
                if let target = translation.target {
                    let valueText: (String) -> ListActionItemComponent.Icon = { value in
                        return ListActionItemComponent.Icon(component: AnyComponentWithIdentity(id: 0, component: AnyComponent(MultilineTextComponent(
                            text: .plain(NSAttributedString(string: value, font: Font.regular(baseFontSize), textColor: theme.list.itemSecondaryTextColor)),
                            maximumNumberOfLines: 1
                        ))))
                    }
                    items.append(AnyComponentWithIdentity(id: "translateTo", component: AnyComponent(ListActionItemComponent(
                        theme: theme,
                        style: .glass,
                        title: titleWithSubtitle(strings.News_Translation_TranslateTo_Title, nil),
                        icon: valueText(newsTranslationLanguageName(target, strings: strings)),
                        accessory: .arrow,
                        action: { _ in
                            component.openTranslateTo()
                        }
                    ))))
                    items.append(AnyComponentWithIdentity(id: "doNotTranslate", component: AnyComponent(ListActionItemComponent(
                        theme: theme,
                        style: .glass,
                        title: titleWithSubtitle(strings.DoNotTranslate_Title, nil),
                        icon: valueText(translation.doNotTranslate.joined(separator: ", ")),
                        accessory: .arrow,
                        action: { _ in
                            component.openDoNotTranslate()
                        }
                    ))))
                }
                translationComponent = AnyComponent(ListSectionComponent(
                    theme: theme,
                    style: .glass,
                    header: sectionText(strings.News_Settings_Translation_Header),
                    footer: nil,
                    items: items
                ))
            }
            place(self.translationSection, translationComponent)

            // Hidden Channels: newest first, Unhide at once; gone while there are none.
            var hiddenComponent: AnyComponent<Empty>?
            if sheetState.hiddenChannels.isShown {
                var items: [AnyComponentWithIdentity<Empty>] = []
                for item in sheetState.hiddenChannels.items {
                    let peer = item.peer
                    // The channel's name as a peer list's row has it, and its subscribers when the answer had them.
                    var titleItems: [AnyComponentWithIdentity<Empty>] = [AnyComponentWithIdentity(id: 0, component: AnyComponent(MultilineTextComponent(
                        text: .plain(NSAttributedString(string: peer.displayTitle(strings: strings, displayOrder: presentationData.nameDisplayOrder), font: Font.semibold(floor(baseFontSize * 16.0 / 17.0)), textColor: theme.list.itemPrimaryTextColor)),
                        maximumNumberOfLines: 1
                    )))]
                    if let subscriberCount = item.subscriberCount {
                        titleItems.append(AnyComponentWithIdentity(id: 1, component: AnyComponent(MultilineTextComponent(
                            text: .plain(NSAttributedString(string: strings.Conversation_StatusSubscribers(subscriberCount), font: Font.regular(floor(baseFontSize * 14.0 / 17.0)), textColor: theme.list.itemSecondaryTextColor)),
                            maximumNumberOfLines: 1
                        ))))
                    }
                    items.append(AnyComponentWithIdentity(id: AnyHashable(peer.id), component: AnyComponent(ListActionItemComponent(
                        theme: theme,
                        style: .glass,
                        title: AnyComponent(VStack(titleItems, alignment: .left, spacing: 2.0)),
                        verticalAlignment: .middle,
                        contentInsets: UIEdgeInsets(top: 10.0, left: 0.0, bottom: 10.0, right: 0.0),
                        leftIcon: .custom(AnyComponentWithIdentity(id: "avatar", component: AnyComponent(AvatarComponent(
                            context: component.context,
                            theme: theme,
                            peer: peer,
                            size: CGSize(width: 40.0, height: 40.0)
                        ))), true),
                        accessory: .custom(ListActionItemComponent.CustomAccessory(
                            component: AnyComponentWithIdentity(id: "unhide", component: AnyComponent(NewsSettingsUnhideButtonComponent(
                                theme: theme,
                                title: strings.News_Settings_Hidden_Unhide,
                                action: {
                                    component.unhide(peer.id)
                                }
                            ))),
                            insets: UIEdgeInsets(top: 0.0, left: 8.0, bottom: 0.0, right: 16.0),
                            isInteractive: true
                        )),
                        action: nil,
                        highlighting: .disabled
                    ))))
                }
                hiddenComponent = AnyComponent(ListSectionComponent(
                    theme: theme,
                    style: .glass,
                    header: sectionText(strings.News_Settings_Hidden_Header),
                    footer: sectionText(strings.News_Settings_Hidden_Footer),
                    items: items
                ))
            }
            place(self.hiddenSection, hiddenComponent)

            contentHeight += environment.safeInsets.bottom
            // The hidden channels end the content: their next page is asked as its end nears, a layout's change of the
            // rows (a page, an Unhide) included.
            self.contentBottom = contentHeight
            if let visibleBottom = self.visibleBottom {
                component.visibleAreaChanged(visibleBottom, contentHeight, false)
            }
            return CGSize(width: availableSize.width, height: contentHeight)
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<ViewControllerComponentContainer.Environment>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

/// The sheet: its saved values read and followed (`NewsSettingsField`: a section the user changed keeps the user's), its
/// close, and Hidden Channels' pages and Unhide.
private final class NewsSettingsSheetComponent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let context: AccountContext
    let initialData: NewsSettingsSheetData
    let openLanguagePicker: (NewsTranslationLanguagePickerMode) -> Void
    let presentToast: (UndoOverlayContent) -> Void
    /// An Unhide the server took: For you stores the channel's posts again unless a hide of it is out, whose answer then
    /// decides (`NewsChannelHideRequests.unhidden`).
    let channelUnhidden: (EnginePeer.Id) -> Void
    let completion: (NewsSettingsChanges, EngineFeedSettings?) -> Void

    init(context: AccountContext, initialData: NewsSettingsSheetData, openLanguagePicker: @escaping (NewsTranslationLanguagePickerMode) -> Void, presentToast: @escaping (UndoOverlayContent) -> Void, channelUnhidden: @escaping (EnginePeer.Id) -> Void, completion: @escaping (NewsSettingsChanges, EngineFeedSettings?) -> Void) {
        self.context = context
        self.initialData = initialData
        self.openLanguagePicker = openLanguagePicker
        self.presentToast = presentToast
        self.channelUnhidden = channelUnhidden
        self.completion = completion
    }

    static func ==(lhs: NewsSettingsSheetComponent, rhs: NewsSettingsSheetComponent) -> Bool {
        return lhs.context === rhs.context
    }

    final class View: UIView {
        /// A page of 50, the server's limit being 100.
        private static let hiddenPageLimit: Int32 = 50
        /// The next page is asked once the rows' end is this close below the visible area.
        private static let hiddenPageThreshold: CGFloat = 400.0

        private let sheet = ComponentView<(ViewControllerComponentContainer.Environment, ResizableSheetComponentEnvironment)>()
        private let animateOut = ActionSlot<Action<Void>>()
        private let boundsUpdated = ActionSlot<ResizableSheetComponentEnvironment.BoundsUpdate>()
        private var component: NewsSettingsSheetComponent?
        private weak var state: EmptyComponentState?
        private var isDismissing = false

        /// The account's saved settings as cached; nil until read.
        private var settings: EngineFeedSettings?
        private var categories: [EngineInterestCategory] = []
        private var interests = NewsSettingsField<[Int32]>()
        private var sources = NewsSettingsField<NewsSettingsSources>()
        private var translation = NewsSettingsField<NewsSettingsTranslation>()
        private var counts: EngineFeedChannelCounts?
        private var appTranslationSettings: TranslationSettings = .defaultSettings
        private var hiddenChannels = NewsHiddenChannelsList()
        private var dataDisposable: Disposable?
        private let hiddenPageDisposable = MetaDisposable()

        deinit {
            self.dataDisposable?.dispose()
            self.hiddenPageDisposable.dispose()
        }

        /// The sheet opens: its first layout takes the values read before the push, which are then followed while it is
        /// open (a section the user has not changed shows the saved values); the interests are fetched (only For you's
        /// first showing fetches them otherwise), the settings if none are cached, and Hidden Channels' first page.
        private func start(context: AccountContext, initialData: NewsSettingsSheetData) {
            let engine = context.engine
            self.apply(initialData)
            self.dataDisposable = (newsSettingsSheetData(context: context)
            |> deliverOnMainQueue).start(next: { [weak self] data in
                guard let self else {
                    return
                }
                self.apply(data)
                // A section arriving once the sheet shows grows it on a spring rather than in one frame.
                self.state?.updated(transition: .spring(duration: 0.4))
            })
            let _ = engine.feed.refreshInterestCategories().startStandalone()
            let _ = (engine.feed.settings()
            |> take(1)
            |> mapToSignal { settings -> Signal<Never, NoError> in
                guard settings == nil else {
                    return .complete()
                }
                return engine.feed.refreshSettings()
                |> ignoreValues
                |> `catch` { _ -> Signal<Never, NoError> in
                    return .complete()
                }
            }).startStandalone()
            self.loadHiddenPage()
        }

        private func apply(_ data: NewsSettingsSheetData) {
            self.settings = data.settings
            self.categories = data.interests?.categories ?? []
            self.interests.setSaved(data.interests?.selectedIds)
            self.sources.setSaved(data.settings.map(NewsSettingsSources.init(settings:)))
            self.translation.setSaved(data.settings.map { NewsSettingsTranslation(target: $0.forYouTranslateToLanguage, doNotTranslate: $0.forYouDoNotTranslateLanguages.map(normalizeTranslationLanguage)) })
            self.counts = data.counts
            self.appTranslationSettings = data.appTranslationSettings
        }

        private func loadHiddenPage() {
            guard let component = self.component, let offset = self.hiddenChannels.beginLoading() else {
                return
            }
            self.hiddenPageDisposable.set((component.context.engine.feed.hiddenChannels(query: nil, offset: offset, limit: View.hiddenPageLimit)
            |> deliverOnMainQueue).start(next: { [weak self] page in
                guard let self else {
                    return
                }
                // The first page brings the section in on a spring; later pages extend the rows under a scroll at once.
                let isFirstPage = !self.hiddenChannels.isLoaded
                self.hiddenChannels.loaded(page)
                self.state?.updated(transition: isFirstPage ? .spring(duration: 0.4) : .immediate)
            }))
        }

        private func visibleAreaChanged(visibleBottom: CGFloat, contentBottom: CGFloat, isInteractive: Bool) {
            if self.hiddenChannels.needsNextPage(visibleBottom: visibleBottom, rowsBottom: contentBottom, threshold: View.hiddenPageThreshold, isInteractive: isInteractive) {
                self.loadHiddenPage()
            }
        }

        /// Unhide acts at once: the row leaves and the count drops; a failure puts them back, with the error toast.
        private func unhide(_ peerId: EnginePeer.Id) {
            guard let component = self.component, let removal = self.hiddenChannels.unhide(peerId) else {
                return
            }
            self.state?.updated(transition: .spring(duration: 0.4))
            let presentToast = component.presentToast
            // Held apart from the sheet: an Unhide answered after it closed still reaches For you.
            let channelUnhidden = component.channelUnhidden
            let strings = component.context.sharedContext.currentPresentationData.with { $0 }.strings
            let _ = (component.context.engine.feed.setChannelHidden(peerId: peerId, hidden: false)
            |> deliverOnMainQueue).startStandalone(error: { [weak self] _ in
                if let self {
                    self.hiddenChannels.unhideFailed(removal)
                    self.state?.updated(transition: .spring(duration: 0.4))
                }
                presentToast(.info(title: nil, text: strings.Login_UnknownError, timeout: nil, customUndoText: nil))
            }, completed: { [weak self] in
                self?.hiddenChannels.unhideSucceeded(peerId)
                channelUnhidden(peerId)
            })
        }

        /// A section changed: a toggle's rows come and go on a spring; a picker's value is laid out at once (a text's size
        /// never animates), under the picker anyway.
        private func edited(animated: Bool = true) {
            self.state?.updated(transition: animated ? .spring(duration: 0.4) : .immediate)
        }

        func update(component: NewsSettingsSheetComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<ViewControllerComponentContainer.Environment>, transition: ComponentTransition) -> CGSize {
            let environmentValue = environment[ViewControllerComponentContainer.Environment.self].value
            let controller = environmentValue.controller
            let theme = environmentValue.theme.withModalBlocksBackground()

            let isFirstUpdate = self.component == nil
            self.component = component
            self.state = state
            if isFirstUpdate {
                self.start(context: component.context, initialData: component.initialData)
            }

            // Every way out (the X, a tap outside, a swipe down) comes here once: the changes go to News to save.
            let dismiss: (Bool) -> Void = { [weak self] animated in
                guard let self, !self.isDismissing else {
                    return
                }
                self.isDismissing = true
                self.component?.completion(newsSettingsChanges(interests: self.interests, sources: self.sources, translation: self.translation), self.settings)

                let performDismiss: () -> Void = {
                    if let controller = controller() as? NewsSettingsScreen {
                        controller.completePendingDismiss()
                        controller.dismiss(animated: false)
                    }
                }
                if animated {
                    self.animateOut.invoke(Action { _ in
                        performDismiss()
                    })
                } else {
                    performDismiss()
                }
            }

            var folders: [EngineFeedChannelCounts.Folder] = []
            if let counts = self.counts, let sources = self.sources.shown {
                folders = newsSettingsFolderRows(folders: counts.folders, selectedIds: (self.sources.saved?.filterIds ?? []) + sources.filterIds)
            }
            let sheetState = NewsSettingsSheetState(
                categories: self.categories,
                selectedInterests: self.interests.shown,
                sources: self.counts != nil ? self.sources.shown : nil,
                archivedChannelCount: self.counts?.archivedChannelCount ?? 0,
                folders: folders,
                translation: self.translation.shown,
                hiddenChannels: self.hiddenChannels
            )

            let sheetSize = self.sheet.update(
                transition: transition,
                component: AnyComponent(ResizableSheetComponent<ViewControllerComponentContainer.Environment>(
                    content: AnyComponent<ViewControllerComponentContainer.Environment>(NewsSettingsContentComponent(
                        context: component.context,
                        theme: theme,
                        sheetState: sheetState,
                        boundsUpdated: self.boundsUpdated,
                        toggleInterest: { [weak self] id in
                            guard let self else {
                                return
                            }
                            let order = self.categories.map(\.id)
                            self.interests.edit { selection in
                                var updated = Set(selection)
                                if updated.contains(id) {
                                    updated.remove(id)
                                } else {
                                    updated.insert(id)
                                }
                                // In the categories' order, as the interests block saves them.
                                return order.filter { updated.contains($0) }
                            }
                            self.edited()
                        },
                        setArchiveIncluded: { [weak self] isIncluded in
                            guard let self else {
                                return
                            }
                            self.sources.edit { NewsSettingsSources(excludeArchive: !isIncluded, filterIds: $0.filterIds) }
                            self.edited()
                        },
                        setFolder: { [weak self] id, isOn in
                            guard let self else {
                                return
                            }
                            let existing = self.counts?.folders.map(\.id) ?? []
                            self.sources.edit { NewsSettingsSources(excludeArchive: $0.excludeArchive, filterIds: newsSettingsFolderSelection($0.filterIds, folder: id, isOn: isOn, existingFolders: existing)) }
                            self.edited()
                        },
                        setTranslationOn: { [weak self] isOn in
                            guard let self, let component = self.component else {
                                return
                            }
                            self.translation.turnTranslation(on: isOn, defaultTarget: newsDefaultTranslationTarget(context: component.context, appSettings: self.appTranslationSettings))
                            self.edited()
                        },
                        openTranslateTo: { [weak self] in
                            guard let self, let component = self.component, let target = self.translation.shown?.target else {
                                return
                            }
                            component.openLanguagePicker(.translateTo(selected: target, picked: { [weak self] code in
                                guard let self else {
                                    return
                                }
                                self.translation.edit { NewsSettingsTranslation(target: code, doNotTranslate: $0.doNotTranslate) }
                                self.edited(animated: false)
                            }))
                        },
                        openDoNotTranslate: { [weak self] in
                            guard let self, let component = self.component, let translation = self.translation.shown else {
                                return
                            }
                            component.openLanguagePicker(.doNotTranslate(selected: translation.doNotTranslate, updated: { [weak self] selection in
                                guard let self else {
                                    return
                                }
                                self.translation.edit { NewsSettingsTranslation(target: $0.target, doNotTranslate: selection) }
                                self.edited(animated: false)
                            }))
                        },
                        unhide: { [weak self] peerId in
                            self?.unhide(peerId)
                        },
                        visibleAreaChanged: { [weak self] visibleBottom, contentBottom, isInteractive in
                            self?.visibleAreaChanged(visibleBottom: visibleBottom, contentBottom: contentBottom, isInteractive: isInteractive)
                        }
                    )),
                    titleItem: AnyComponent(MultilineTextComponent(
                        text: .plain(NSAttributedString(
                            string: environmentValue.strings.News_Settings_Title,
                            font: Font.semibold(17.0),
                            textColor: theme.list.itemPrimaryTextColor
                        )),
                        maximumNumberOfLines: 1
                    )),
                    leftItem: AnyComponent(GlassBarButtonComponent(
                        size: CGSize(width: 44.0, height: 44.0),
                        backgroundColor: nil,
                        isDark: theme.overallDarkAppearance,
                        state: .glass,
                        component: AnyComponentWithIdentity(id: "close", component: AnyComponent(BundleIconComponent(
                            name: "Navigation/Close",
                            tintColor: theme.chat.inputPanel.panelControlColor
                        ))),
                        action: { _ in
                            dismiss(true)
                        }
                    )),
                    backgroundColor: .color(theme.list.modalBlocksBackgroundColor),
                    animateOut: self.animateOut
                )),
                environment: {
                    environmentValue
                    ResizableSheetComponentEnvironment(
                        theme: theme,
                        statusBarHeight: environmentValue.statusBarHeight,
                        safeInsets: environmentValue.safeInsets,
                        inputHeight: 0.0,
                        metrics: environmentValue.metrics,
                        deviceMetrics: environmentValue.deviceMetrics,
                        isDisplaying: environmentValue.isVisible,
                        isCentered: environmentValue.presentsFloatingPanels,
                        screenSize: availableSize,
                        regularMetricsSize: nil,
                        dismiss: { animated in
                            dismiss(animated)
                        },
                        boundsUpdated: self.boundsUpdated
                    )
                },
                forceUpdate: true,
                containerSize: availableSize
            )
            self.sheet.parentState = state
            if let sheetView = self.sheet.view {
                if sheetView.superview == nil {
                    self.addSubview(sheetView)
                }
                transition.setFrame(view: sheetView, frame: CGRect(origin: CGPoint(), size: sheetSize))
            }
            return availableSize
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<ViewControllerComponentContainer.Environment>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

/// News Settings (layer 237, the gear at the header's leading end): For you's interests, Added's sources, For you's
/// translation and the channels hidden from For you. Edits stay in the sheet until it closes, then go to News to save
/// (`completion`: the changed sections, and the saved settings as last read); Unhide acts at once.
final class NewsSettingsScreen: ViewControllerComponentContainer {
    private var isDismissed = false
    private var dismissCompletion: (() -> Void)?

    init(context: AccountContext, initialData: NewsSettingsSheetData, openLanguagePicker: @escaping (NewsTranslationLanguagePickerMode) -> Void, presentToast: @escaping (UndoOverlayContent) -> Void, channelUnhidden: @escaping (EnginePeer.Id) -> Void, completion: @escaping (NewsSettingsChanges, EngineFeedSettings?) -> Void) {
        super.init(context: context, component: NewsSettingsSheetComponent(context: context, initialData: initialData, openLanguagePicker: openLanguagePicker, presentToast: presentToast, channelUnhidden: channelUnhidden, completion: completion), navigationBarAppearance: .none)

        self.statusBar.statusBarStyle = .Ignore
        // Pushed as a modal sheet, which takes the focus from News: its reads end until the sheet closes.
        self.navigationPresentation = .flatModal
        self.blocksBackgroundWhenInOverlay = true
    }

    required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        // The sheet's own pan dismisses it, through its close.
        self.view.disablesInteractiveModalDismiss = true
    }

    fileprivate func completePendingDismiss() {
        let dismissCompletion = self.dismissCompletion
        self.dismissCompletion = nil
        dismissCompletion?()
    }

    override func dismiss(completion: (() -> Void)? = nil) {
        if !self.isDismissed {
            self.isDismissed = true
            self.dismissCompletion = completion

            if let view = self.node.hostView.findTaggedView(tag: ResizableSheetComponent<ViewControllerComponentContainer.Environment>.View.Tag()) as? ResizableSheetComponent<ViewControllerComponentContainer.Environment>.View {
                view.dismissAnimated()
            } else {
                self.completePendingDismiss()
                self.dismiss(animated: false)
            }
        }
    }
}
