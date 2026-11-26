import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import PresentationDataUtils
import AccountContext
import ComponentFlow
import ViewControllerComponent
import MultilineTextComponent
import ListSectionComponent
import ListActionItemComponent
import TelegramStringFormatting
import ContextUI
import AppBundle
import ChatInputDictation
import ChatInputDictationEngine

/// Settings ▸ Data and Storage ▸ Speech to Text (the user's design of 2026-11-24, moved from Settings ▸ Language ▸ Speech
/// Recognition): Live Text While Recording (the composer's dictation), On-Device Voice Transcription, the languages
/// (Auto-Detect or a checked set, each language's model with its download state) and Delete All Models. Opening it asks
/// for the model list again (the integration guide's §8).
final class SpeechToTextSettingsScreenComponent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let context: AccountContext

    init(context: AccountContext) {
        self.context = context
    }

    static func ==(lhs: SpeechToTextSettingsScreenComponent, rhs: SpeechToTextSettingsScreenComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        return true
    }

    private final class ScrollView: UIScrollView {
        override func touchesShouldCancel(in view: UIView) -> Bool {
            return true
        }
    }

    /// A model download started on this screen, by document, with the language whose row started it: only that row
    /// shows it (the user, 2026-11-24).
    private final class Download {
        let token: Int
        let language: String
        let request: SpeechModelRequest
        var progress: Double

        init(token: Int, language: String, request: SpeechModelRequest, progress: Double) {
            self.token = token
            self.language = language
            self.request = request
            self.progress = progress
        }
    }

    final class View: UIView, UIScrollViewDelegate {
        private let topOverscrollLayer = SimpleLayer()
        private let scrollView: ScrollView

        private let introSection = ComponentView<Empty>()
        private let liveTextSection = ComponentView<Empty>()
        private let transcriptionSection = ComponentView<Empty>()
        private let languagesSection = ComponentView<Empty>()
        private let deleteSection = ComponentView<Empty>()

        private var isUpdating: Bool = false

        private var component: SpeechToTextSettingsScreenComponent?
        private(set) weak var state: EmptyComponentState?
        private var environment: EnvironmentType?

        private var settings = SpeechRecognitionSettings.defaultSettings
        private var isPremium = false
        private var catalog = ChatInputDictationModels.catalog
        private var downloads: [Int64: Download] = [:]
        /// Downloads paused here, with their progress.
        private var paused: [Int64: (language: String, progress: Double)] = [:]
        private var nextDownloadToken = 0

        private var settingsDisposable: Disposable?
        private var premiumDisposable: Disposable?
        private var modelListDisposable: Disposable?
        private var filesDisposable: Disposable?

        private var cachedGlyphs: (download: UIImage?, pause: UIImage?, theme: PresentationTheme)?
        private var cachedVariantsChevron: (image: UIImage?, theme: PresentationTheme, fontSize: CGFloat)?

        override init(frame: CGRect) {
            self.scrollView = ScrollView()
            self.scrollView.showsVerticalScrollIndicator = true
            self.scrollView.showsHorizontalScrollIndicator = false
            self.scrollView.scrollsToTop = false
            self.scrollView.delaysContentTouches = false
            self.scrollView.canCancelContentTouches = true
            self.scrollView.contentInsetAdjustmentBehavior = .never
            self.scrollView.automaticallyAdjustsScrollIndicatorInsets = false
            self.scrollView.alwaysBounceVertical = true

            super.init(frame: frame)

            self.scrollView.delegate = self
            self.addSubview(self.scrollView)

            self.scrollView.layer.addSublayer(self.topOverscrollLayer)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        deinit {
            self.settingsDisposable?.dispose()
            self.premiumDisposable?.dispose()
            self.modelListDisposable?.dispose()
            self.filesDisposable?.dispose()
            // Downloads still running finish for next time; their callbacks stop here.
            for download in self.downloads.values {
                download.request.release()
            }
        }

        func scrollToTop() {
            self.scrollView.setContentOffset(CGPoint(), animated: true)
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
        }

        private func update(transition: ComponentTransition) {
            if !self.isUpdating {
                self.state?.updated(transition: transition)
            }
        }

        // MARK: - Settings

        /// The pack languages in the screen's order: packs as the server lists them, languages within each.
        private var packLanguages: [String] {
            var result: [String] = []
            for record in self.catalog.packs {
                for language in record.labels where !result.contains(language) {
                    result.append(language)
                }
            }
            return result
        }

        private func updateSettings(_ f: @escaping (SpeechRecognitionSettings) -> SpeechRecognitionSettings) {
            guard let component = self.component else {
                return
            }
            let _ = updateSpeechRecognitionSettingsInteractively(accountManager: component.context.sharedContext.accountManager, f).startStandalone()
        }

        /// Applies `f`, and downloads `record` when `language` ends up checked without its model (newly checked, or a
        /// variant picked for a checked language whose model was deleted; an explicit action: on any network).
        private func updateSelection(language: String, record: SpeechModelRecord, _ f: @escaping (SpeechRecognitionSettings) -> SpeechRecognitionSettings) {
            // Read on the main queue, before the settings' transaction: the model's state as the row shows it now.
            let state = self.modelState(record, language: language)
            self.updateSettings { [weak self] current in
                let updated = f(current)
                if SpeechModelRowTap.downloadsAfterSelection(wasChecked: current.isChecked(language), isChecked: updated.isChecked(language), state: state) {
                    Queue.mainQueue().async {
                        self?.startDownload(record, language: language)
                    }
                }
                return updated
            }
        }

        // MARK: - Downloads

        /// What `language`'s row shows of its model (`SpeechModelRowState.resolve`).
        private func modelState(_ record: SpeechModelRecord, language: String) -> SpeechModelRowState {
            let library = ChatInputDictationModels.library
            let hasOwnFile = library.isDownloaded(record)
            return SpeechModelRowState.resolve(
                language: language,
                hasOwnFile: hasOwnFile,
                isServed: hasOwnFile || library.localURL(for: record) != nil,
                download: self.downloads[record.documentId].flatMap { (language: $0.language, progress: $0.progress) },
                pause: self.paused[record.documentId]
            )
        }

        private func startDownload(_ record: SpeechModelRecord, language: String) {
            let documentId = record.documentId
            guard self.downloads[documentId] == nil else {
                return
            }
            if ChatInputDictationModels.library.isDownloaded(record) {
                // Another request finished it meanwhile.
                self.paused.removeValue(forKey: documentId)
                return
            }
            let progress = self.paused.removeValue(forKey: documentId)?.progress ?? 0.0
            self.nextDownloadToken += 1
            let token = self.nextDownloadToken
            // An explicit action: the newest file now, on any network, even while an older one serves the line.
            let request = ChatInputDictationModels.library.ensure([record], updatingOlder: true, progress: { [weak self] value in
                Queue.mainQueue().async {
                    guard let self, let download = self.downloads[documentId], download.token == token else {
                        return
                    }
                    download.progress = value
                    self.update(transition: .immediate)
                }
            }, completion: { [weak self] _ in
                Queue.mainQueue().async {
                    guard let self, let download = self.downloads[documentId], download.token == token else {
                        return
                    }
                    self.downloads.removeValue(forKey: documentId)
                    self.update(transition: .easeInOut(duration: 0.2))
                }
            })
            self.downloads[documentId] = Download(token: token, language: language, request: request, progress: progress)
            self.update(transition: .easeInOut(duration: 0.2))
        }

        private func pauseDownload(_ record: SpeechModelRecord) {
            guard let download = self.downloads.removeValue(forKey: record.documentId) else {
                return
            }
            // Stops the fetch unless a dictation or a message waits for it, even one a screen left earlier kept running.
            download.request.pause()
            self.paused[record.documentId] = (language: download.language, progress: download.progress)
            self.update(transition: .easeInOut(duration: 0.2))
        }

        // MARK: - Actions

        private func tapLanguage(_ language: String, target: SpeechModelRowTarget, sourceView: UIView) {
            guard let record = self.catalog.pack(for: language) else {
                return
            }
            let variants = SpeechModelVariants.codes(of: language, in: record.languages)
            switch SpeechModelRowTap.action(target: target, state: self.modelState(record, language: language), hasVariants: !variants.isEmpty, modelDownloading: self.downloads[record.documentId] != nil, downloadGivenUp: ChatInputDictationModels.library.hasGivenUp(on: record)) {
            case .none:
                break
            case .pause:
                self.pauseDownload(record)
            case .download:
                self.startDownload(record, language: language)
            case .openVariants:
                self.openVariants(language: language, record: record, codes: variants, sourceView: sourceView)
            case .toggle:
                let packLanguages = self.packLanguages
                self.updateSelection(language: language, record: record) { current in
                    return current.tappingLanguage(language, packLanguages: packLanguages)
                }
            }
        }

        private func openVariants(language: String, record: SpeechModelRecord, codes: [String], sourceView: UIView) {
            guard let component = self.component, let environment = self.environment, let controller = environment.controller() else {
                return
            }
            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
            let locale = Locale(identifier: environment.strings.baseLanguageCode)
            let languageTitle = self.languageTitle(language, locale: locale)
            // The variant in use: the one picked, else the model's default (the guide of 2026-11-24, §3.2). No plain
            // entry: the default is one of the variants.
            let current = SpeechModelVariants.current(of: language, in: record.languages, picked: self.settings.variants)
            let packLanguages = self.packLanguages
            let strings = environment.strings

            var items: [ContextMenuItem] = []
            for code in codes {
                let title = SpeechModelVariants.title(of: code, languageTitle: languageTitle, locale: locale, mixed: { strings.SpeechToText_VariantMixed($0).string })
                let isSelected = current.map { $0.caseInsensitiveCompare(code) == .orderedSame } ?? false
                // The check at the trailing edge, as the design has it: this menu draws `icon` at the leading edge
                // whatever `iconPosition` says, and `additionalLeftIcon` at the trailing one.
                items.append(.action(ContextMenuActionItem(text: title, icon: { _ in
                    return nil
                }, additionalLeftIcon: { theme in
                    if isSelected {
                        return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Check"), color: theme.contextMenu.primaryColor)
                    } else {
                        return nil
                    }
                }, action: { [weak self] _, f in
                    f(.default)
                    self?.updateSelection(language: language, record: record) { settings in
                        return settings.choosingVariant(code, of: language, inUse: current, packLanguages: packLanguages)
                    }
                }, accessibilityIsSelected: isSelected)))
            }
            let contextController = makeContextController(
                presentationData: presentationData,
                source: .reference(SpeechToTextReferenceContentSource(sourceView: sourceView)),
                items: .single(ContextController.Items(content: .list(items))),
                gesture: nil
            )
            controller.presentInGlobalOverlay(contextController)
        }

        private func deleteModels() {
            guard let component = self.component, let environment = self.environment, let controller = environment.controller() else {
                return
            }
            controller.present(textAlertController(context: component.context, title: nil, text: environment.strings.SpeechToText_DeleteAllModelsText, actions: [
                TextAlertAction(type: .genericAction, title: environment.strings.Common_Cancel, action: {}),
                TextAlertAction(type: .destructiveAction, title: environment.strings.Common_Delete, action: { [weak self] in
                    guard let self else {
                        return
                    }
                    for download in self.downloads.values {
                        download.request.cancel()
                    }
                    self.downloads.removeAll()
                    self.paused.removeAll()
                    ChatInputDictationModels.deleteDownloaded()
                    self.update(transition: .easeInOut(duration: 0.2))
                })
            ]), in: .window(.root))
        }

        private func openLearnMore() {
            guard let component = self.component, let controller = self.environment?.controller() else {
                return
            }
            controller.push(SpeechToTextInfoScreen(context: component.context))
        }

        // MARK: - Layout

        private func languageTitle(_ language: String, locale: Locale) -> String {
            let name = locale.localizedString(forLanguageCode: language) ?? language
            return name.prefix(1).uppercased() + name.dropFirst()
        }

        /// A language row's name: with variants, the one in use ("Uzbek (Latin)"; the guide of 2026-11-24, §9).
        private func rowTitle(_ language: String, record: SpeechModelRecord, locale: Locale, strings: PresentationStrings) -> String {
            let title = self.languageTitle(language, locale: locale)
            guard let current = SpeechModelVariants.current(of: language, in: record.languages, picked: self.settings.variants) else {
                return title
            }
            return SpeechModelVariants.title(of: current, languageTitle: title, locale: locale, mixed: { strings.SpeechToText_VariantMixed($0).string })
        }

        /// The list's checkmark at its own size (an `Image` without one fills what it is given).
        private func checkAccessory(theme: PresentationTheme) -> ListActionItemComponent.Accessory {
            let image = PresentationResourcesItemList.checkIconImage(theme)
            return .custom(ListActionItemComponent.CustomAccessory(component: AnyComponentWithIdentity(id: "check", component: AnyComponent(Image(image: image, size: image?.size))), insets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: 16.0)))
        }

        private func languageItem(language: String, record: SpeechModelRecord, title: String, isChecked: Bool, theme: PresentationTheme, strings: PresentationStrings, formatting: DataSizeStringFormatting, titleFont: UIFont, glyphs: (download: UIImage?, pause: UIImage?), chevron: UIImage?) -> AnyComponent<Empty> {
            let hasVariants = !SpeechModelVariants.codes(of: language, in: record.languages).isEmpty
            let state = self.modelState(record, language: language)
            let subtitleText: String
            var glyph: UIImage?
            var progress: Double?
            switch state {
            case .notDownloaded:
                glyph = glyphs.download
                subtitleText = dataSizeString(record.size, formatting: formatting)
            case let .downloading(value):
                glyph = glyphs.pause
                progress = value
                subtitleText = strings.SpeechToText_DownloadProgress(dataSizeString(Int64(Double(record.size) * value), formatting: formatting), dataSizeString(record.size, formatting: formatting)).string
            case let .paused(value):
                glyph = glyphs.download
                subtitleText = strings.SpeechToText_DownloadProgress(dataSizeString(Int64(Double(record.size) * value), formatting: formatting), dataSizeString(record.size, formatting: formatting)).string
            case .downloaded:
                // On the phone: the size alone (the designer's row, 2026-11-25).
                subtitleText = dataSizeString(record.size, formatting: formatting)
            case .updateAvailable:
                // A newer file the background update skipped (the guide of 2026-11-24, §2.3, §9): the arrow and "Update
                // available · size", whose tap downloads it on any network (the guide's Update). The older file works
                // meanwhile.
                glyph = glyphs.download
                subtitleText = strings.SpeechToText_UpdateSize(dataSizeString(record.size, formatting: formatting)).string
            }

            var accessory: ListActionItemComponent.Accessory?
            if isChecked {
                accessory = self.checkAccessory(theme: theme)
            }
            // What the row offers beside checking it: the state's button only where it acts, and every action for
            // VoiceOver, whose users only activate the row (the review of phase 5).
            let actions = SpeechModelRowTap.rowActions(state: state, hasVariants: hasVariants, modelDownloading: self.downloads[record.documentId] != nil, downloadGivenUp: ChatInputDictationModels.library.hasGivenUp(on: record))
            let hasStatusAction = actions.contains(where: { $0 != .variants })
            let contextOptions: [ListActionItemComponent.ContextOption] = actions.map { action in
                let title: String
                switch action {
                case .download:
                    title = strings.SpeechToText_ActionDownload
                case .update:
                    title = strings.SpeechToText_ActionUpdate
                case .pause:
                    title = strings.SpeechToText_ActionPause
                case .variants:
                    title = strings.SpeechToText_ActionVariants
                }
                return ListActionItemComponent.ContextOption(id: AnyHashable("\(action)"), title: title, color: theme.list.itemAccentColor, action: { [weak self] in
                    guard let self, let view = self.languagesSection.view else {
                        return
                    }
                    self.tapLanguage(language, target: action == .variants ? .name : .status, sourceView: view)
                })
            }

            return AnyComponent(ListActionItemComponent(
                theme: theme,
                style: .glass,
                background: progress.flatMap { progress in
                    return AnyComponent(SpeechToTextProgressLineComponent(progress: CGFloat(progress), color: theme.list.itemAccentColor, sideInset: 16.0))
                },
                // Not a VStack/HStack: the state's text changes width in animated updates (SpeechToTextLanguageTitleComponent).
                title: AnyComponent(SpeechToTextLanguageTitleComponent(
                    title: NSAttributedString(string: title, font: titleFont, textColor: theme.list.itemPrimaryTextColor),
                    chevron: hasVariants ? chevron : nil,
                    glyph: glyph,
                    status: NSAttributedString(string: subtitleText, font: Font.regular(floor(titleFont.pointSize * 15.0 / 17.0)), textColor: theme.list.itemSecondaryTextColor),
                    nameAction: hasVariants ? { [weak self] view in
                        self?.tapLanguage(language, target: .name, sourceView: view)
                    } : nil,
                    statusAction: !hasStatusAction ? nil : { [weak self] in
                        guard let self, let view = self.languagesSection.view else {
                            return
                        }
                        self.tapLanguage(language, target: .status, sourceView: view)
                    }
                )),
                contentInsets: UIEdgeInsets(top: 9.0, left: 0.0, bottom: 9.0, right: 0.0),
                titleIsInteractive: true,
                accessory: accessory,
                contextOptions: contextOptions,
                action: { [weak self] view in
                    self?.tapLanguage(language, target: .row, sourceView: view)
                }
            ))
        }

        func update(component: SpeechToTextSettingsScreenComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
            self.isUpdating = true
            defer {
                self.isUpdating = false
            }

            if self.component == nil {
                // The guide: opening the speech settings asks for the list again.
                component.context.engine.messages.requestTranscriptionModelsRefresh()

                self.settingsDisposable = (component.context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.speechRecognitionSettings])
                |> deliverOnMainQueue).startStrict(next: { [weak self] sharedData in
                    guard let self else {
                        return
                    }
                    self.settings = sharedData.entries[ApplicationSpecificSharedDataKeys.speechRecognitionSettings]?.get(SpeechRecognitionSettings.self) ?? SpeechRecognitionSettings.defaultSettings
                    self.update(transition: .easeInOut(duration: 0.2))
                })
                self.premiumDisposable = (component.context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: component.context.account.peerId))
                |> map { peer -> Bool in
                    return peer?.isPremium ?? false
                }
                |> distinctUntilChanged
                |> deliverOnMainQueue).startStrict(next: { [weak self] isPremium in
                    guard let self else {
                        return
                    }
                    self.isPremium = isPremium
                    self.update(transition: .immediate)
                })
                // The library takes the list on the main queue as it arrives (`ChatInputDictationModels.bind`): read the
                // catalog a turn later.
                self.modelListDisposable = (component.context.engine.messages.cachedTranscriptionModels()
                |> deliverOnMainQueue).startStrict(next: { [weak self] _ in
                    Queue.mainQueue().async {
                        guard let self else {
                            return
                        }
                        self.catalog = ChatInputDictationModels.catalog
                        self.update(transition: .easeInOut(duration: 0.2))
                    }
                })
                // A download landed elsewhere (the background update, a dictation's), a file was pruned or refused: the
                // rows show what the files say now (the review of phase 2: a landed update still showed as one).
                self.filesDisposable = (ChatInputDictationModels.filesChanged
                |> deliverOnMainQueue).startStrict(next: { [weak self] _ in
                    guard let self else {
                        return
                    }
                    self.catalog = ChatInputDictationModels.catalog
                    self.update(transition: .easeInOut(duration: 0.2))
                })
            }

            let environment = environment[EnvironmentType.self].value
            let themeUpdated = self.environment?.theme !== environment.theme
            self.environment = environment

            self.component = component
            self.state = state

            if themeUpdated {
                self.backgroundColor = environment.theme.list.blocksBackgroundColor
            }

            let theme = environment.theme
            let strings = environment.strings
            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
            let titleFont = Font.regular(presentationData.listsFontSize.baseDisplaySize)
            let footerFont = Font.regular(presentationData.listsFontSize.itemListBaseHeaderFontSize)
            let formatting = DataSizeStringFormatting(strings: strings, decimalSeparator: presentationData.dateTimeFormat.decimalSeparator)
            let locale = Locale(identifier: strings.baseLanguageCode)

            if self.cachedGlyphs == nil || self.cachedGlyphs?.theme !== theme {
                self.cachedGlyphs = (SpeechToTextRowGlyph.image(.download, color: theme.list.itemAccentColor), SpeechToTextRowGlyph.image(.pause, color: theme.list.itemAccentColor), theme)
            }
            let glyphs = (download: self.cachedGlyphs?.download, pause: self.cachedGlyphs?.pause)
            if self.cachedVariantsChevron == nil || self.cachedVariantsChevron?.theme !== theme || self.cachedVariantsChevron?.fontSize != titleFont.pointSize {
                // The design's chevron.up.chevron.down at 15 points (at the default text size), in the secondary colour.
                let configuration = UIImage.SymbolConfiguration(pointSize: floor(15.0 * titleFont.pointSize / 17.0), weight: .regular)
                self.cachedVariantsChevron = (speechToTextTintedImage(UIImage(systemName: "chevron.up.chevron.down", withConfiguration: configuration), color: theme.list.itemSecondaryTextColor), theme, titleFont.pointSize)
            }

            // iPhone Duo: one side's safe inset is the side strip; with equal insets these are the plain values.
            let sideInset: CGFloat = 16.0 + environment.safeInsets.left
            let rightSideInset: CGFloat = 16.0 + environment.safeInsets.right
            let sectionWidth = availableSize.width - sideInset - rightSideInset
            let sectionSpacing: CGFloat = 24.0

            var contentHeight: CGFloat = environment.navigationHeight + 16.0

            func footer(_ text: NSAttributedString, tapAction: (() -> Void)? = nil) -> AnyComponent<Empty> {
                return AnyComponent(MultilineTextComponent(
                    text: .plain(text),
                    maximumNumberOfLines: 0,
                    highlightColor: theme.list.itemAccentColor.withAlphaComponent(0.1),
                    highlightInset: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: -8.0),
                    highlightAction: { attributes in
                        if attributes[NSAttributedString.Key(rawValue: "URL")] != nil {
                            return NSAttributedString.Key(rawValue: "URL")
                        } else {
                            return nil
                        }
                    },
                    tapAction: { attributes, _ in
                        if attributes[NSAttributedString.Key(rawValue: "URL")] != nil {
                            tapAction?()
                        }
                    }
                ))
            }

            func place(_ view: ComponentView<Empty>, component sectionComponent: ListSectionComponent) {
                let size = view.update(
                    transition: transition,
                    component: AnyComponent(sectionComponent),
                    environment: {},
                    containerSize: CGSize(width: sectionWidth, height: 10000.0)
                )
                let frame = CGRect(origin: CGPoint(x: sideInset, y: contentHeight), size: size)
                if let sectionView = view.view {
                    if sectionView.superview == nil {
                        self.scrollView.addSubview(sectionView)
                    }
                    transition.setFrame(view: sectionView, frame: frame)
                }
                contentHeight += size.height
            }

            func toggleItem(title: String, isOn: Bool, action: @escaping (Bool) -> Void) -> AnyComponentWithIdentity<Empty> {
                return AnyComponentWithIdentity(id: 0, component: AnyComponent(ListActionItemComponent(
                    theme: theme,
                    style: .glass,
                    title: AnyComponent(VStack([
                        AnyComponentWithIdentity(id: AnyHashable(0), component: AnyComponent(MultilineTextComponent(
                            text: .plain(NSAttributedString(string: title, font: titleFont, textColor: theme.list.itemPrimaryTextColor)),
                            maximumNumberOfLines: 1
                        )))
                    ], alignment: .left, spacing: 2.0)),
                    accessory: .toggle(ListActionItemComponent.Toggle(style: .regular, isOn: isOn, action: { _ in
                        action(!isOn)
                    })),
                    action: nil
                )))
            }

            // The first block: the microphone, what the screen is and Learn More (the designer's patch of 2026-11-25).
            place(self.introSection, component: ListSectionComponent(
                theme: theme,
                style: .glass,
                header: nil,
                footer: nil,
                items: [
                    AnyComponentWithIdentity(id: "intro", component: AnyComponent(SpeechToTextIntroComponent(
                        title: strings.SpeechToText_Title,
                        text: strings.SpeechToText_IntroText,
                        linkTitle: strings.SpeechToText_LearnMore,
                        fontSize: titleFont.pointSize,
                        titleColor: theme.list.itemPrimaryTextColor,
                        textColor: theme.list.itemSecondaryTextColor,
                        accentColor: theme.list.itemAccentColor,
                        learnMore: { [weak self] in
                            self?.openLearnMore()
                        }
                    )))
                ]
            ))
            contentHeight += sectionSpacing

            // Live Text While Recording.
            place(self.liveTextSection, component: ListSectionComponent(
                theme: theme,
                style: .glass,
                header: nil,
                footer: footer(NSAttributedString(string: strings.SpeechToText_LiveTextInfo, font: footerFont, textColor: theme.list.freeTextColor)),
                items: [
                    toggleItem(title: strings.SpeechToText_LiveText, isOn: self.settings.liveText, action: { [weak self] value in
                        self?.updateSettings { current in
                            var updated = current
                            updated.liveText = value
                            return updated
                        }
                    })
                ]
            ))
            contentHeight += sectionSpacing

            // On-Device Voice Transcription (kept beside the designer's layout: the user, 2026-11-25). Learn More is
            // the first block's.
            place(self.transcriptionSection, component: ListSectionComponent(
                theme: theme,
                style: .glass,
                header: nil,
                footer: footer(NSAttributedString(string: strings.SpeechToText_VoiceTranscriptionInfo, font: footerFont, textColor: theme.list.freeTextColor)),
                items: [
                    toggleItem(title: strings.SpeechToText_VoiceTranscription, isOn: self.settings.transcribesLocally(isPremium: self.isPremium), action: { [weak self] value in
                        guard let self else {
                            return
                        }
                        let isPremium = self.isPremium
                        self.updateSettings { current in
                            return current.settingLocalTranscription(value, isPremium: isPremium)
                        }
                    })
                ]
            ))
            contentHeight += sectionSpacing

            // Languages: Auto-Detect and every pack language, one checkmark list.
            var languageItems: [AnyComponentWithIdentity<Empty>] = []
            let checkAccessory = self.checkAccessory(theme: theme)
            languageItems.append(AnyComponentWithIdentity(id: "auto", component: AnyComponent(ListActionItemComponent(
                theme: theme,
                style: .glass,
                title: AnyComponent(VStack([
                    AnyComponentWithIdentity(id: AnyHashable(0), component: AnyComponent(MultilineTextComponent(
                        text: .plain(NSAttributedString(string: strings.SpeechToText_AutoDetect, font: titleFont, textColor: theme.list.itemPrimaryTextColor)),
                        maximumNumberOfLines: 1
                    )))
                ], alignment: .left, spacing: 2.0)),
                accessory: self.settings.autoDetect ? checkAccessory : nil,
                action: { [weak self] _ in
                    self?.updateSettings { current in
                        return current.choosingAutoDetect()
                    }
                }
            ))))
            for language in self.packLanguages {
                guard let record = self.catalog.pack(for: language) else {
                    continue
                }
                languageItems.append(AnyComponentWithIdentity(id: language, component: self.languageItem(
                    language: language,
                    record: record,
                    title: self.rowTitle(language, record: record, locale: locale, strings: strings),
                    isChecked: self.settings.isChecked(language),
                    theme: theme,
                    strings: strings,
                    formatting: formatting,
                    titleFont: titleFont,
                    glyphs: glyphs,
                    chevron: self.cachedVariantsChevron?.image
                )))
            }
            place(self.languagesSection, component: ListSectionComponent(
                theme: theme,
                style: .glass,
                header: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: strings.SpeechToText_LanguagesHeader.uppercased(), font: footerFont, textColor: theme.list.freeTextColor)),
                    maximumNumberOfLines: 0
                )),
                footer: nil,
                items: languageItems
            ))

            // Delete All Models, when there is something to delete.
            let hasDownloads = ChatInputDictationModels.library.downloadedSize > 0 || !self.downloads.isEmpty || !self.paused.isEmpty
            if hasDownloads {
                contentHeight += sectionSpacing
                place(self.deleteSection, component: ListSectionComponent(
                    theme: theme,
                    style: .glass,
                    header: nil,
                    footer: nil,
                    items: [
                        AnyComponentWithIdentity(id: 0, component: AnyComponent(ListActionItemComponent(
                            theme: theme,
                            style: .glass,
                            title: AnyComponent(VStack([
                                AnyComponentWithIdentity(id: AnyHashable(0), component: AnyComponent(MultilineTextComponent(
                                    text: .plain(NSAttributedString(string: strings.SpeechToText_DeleteAllModels, font: titleFont, textColor: theme.list.itemDestructiveColor)),
                                    maximumNumberOfLines: 1
                                )))
                            ], alignment: .left, spacing: 2.0)),
                            accessory: nil,
                            action: { [weak self] _ in
                                self?.deleteModels()
                            }
                        )))
                    ],
                    displaySeparators: false
                ))
            } else if let deleteView = self.deleteSection.view {
                deleteView.removeFromSuperview()
            }

            contentHeight += 24.0
            contentHeight += environment.safeInsets.bottom

            let contentSize = CGSize(width: availableSize.width, height: contentHeight)
            if self.scrollView.frame != CGRect(origin: CGPoint(), size: availableSize) {
                self.scrollView.frame = CGRect(origin: CGPoint(), size: availableSize)
            }
            if self.scrollView.contentSize != contentSize {
                self.scrollView.contentSize = contentSize
            }
            let scrollInsets = UIEdgeInsets(top: environment.navigationHeight, left: 0.0, bottom: 0.0, right: 0.0)
            if self.scrollView.verticalScrollIndicatorInsets != scrollInsets {
                self.scrollView.verticalScrollIndicatorInsets = scrollInsets
            }

            self.topOverscrollLayer.frame = CGRect(origin: CGPoint(x: 0.0, y: -3000.0), size: CGSize(width: availableSize.width, height: 3000.0))

            return availableSize
        }
    }

    func makeView() -> View {
        return View()
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

/// The variant menu's anchor: the language row.
private final class SpeechToTextReferenceContentSource: ContextReferenceContentSource {
    let sourceView: UIView

    init(sourceView: UIView) {
        self.sourceView = sourceView
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: mainWindowScreenBounds)
    }
}

public final class SpeechToTextSettingsScreen: ViewControllerComponentContainer {
    public init(context: AccountContext) {
        super.init(context: context, component: SpeechToTextSettingsScreenComponent(context: context), navigationBarAppearance: .default, theme: .default, updatedPresentationData: nil)

        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        // The navigation bar's own title: it draws above the bar's edge effect and moves with the push (a title view
        // added on top of the bar went under the edge effect during the transition).
        self.title = presentationData.strings.SpeechToText_Title
        self.navigationItem.backBarButtonItem = UIBarButtonItem(title: presentationData.strings.Common_Back, style: .plain, target: nil, action: nil)

        self.scrollToTop = { [weak self] in
            guard let self, let componentView = self.node.hostView.componentView as? SpeechToTextSettingsScreenComponent.View else {
                return
            }
            componentView.scrollToTop()
        }
    }

    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
