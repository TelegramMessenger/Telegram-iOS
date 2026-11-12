import Foundation
import UIKit
import Display
import AsyncDisplayKit
import TelegramCore
import SwiftSignalKit
import TelegramPresentationData
import AccountContext
import MergeLists
import ContextUI
import RadialStatusNode
import UndoUI
import StickerPackPreviewUI
import StickerPackEditTitleController
import ComponentFlow
import ViewControllerComponent
import ResizableSheetComponent
import GlassBarButtonComponent
import BundleIconComponent
import ButtonComponent
import MultilineTextComponent

private struct StickerPackPreviewGridEntry: Comparable, Equatable, Identifiable {
    let index: Int
    let stickerItem: ImportStickerPack.Sticker
    let isVerified: Bool

    var stableId: Int {
        return self.index
    }

    static func <(lhs: StickerPackPreviewGridEntry, rhs: StickerPackPreviewGridEntry) -> Bool {
        return lhs.index < rhs.index
    }

    func item(account: Account, interaction: StickerPackPreviewInteraction, theme: PresentationTheme) -> StickerPackPreviewGridItem {
        return StickerPackPreviewGridItem(account: account, stickerItem: self.stickerItem, interaction: interaction, theme: theme, isVerified: self.isVerified)
    }
}

private struct StickerPackPreviewGridTransaction {
    let deletions: [Int]
    let insertions: [GridNodeInsertItem]
    let updates: [GridNodeUpdateItem]

    init(previousList: [StickerPackPreviewGridEntry], list: [StickerPackPreviewGridEntry], account: Account, interaction: StickerPackPreviewInteraction, theme: PresentationTheme) {
        let (deleteIndices, indicesAndItems, updateIndices) = mergeListsStableWithUpdates(leftList: previousList, rightList: list)

        self.deletions = deleteIndices
        self.insertions = indicesAndItems.map { GridNodeInsertItem(index: $0.0, item: $0.1.item(account: account, interaction: interaction, theme: theme), previousIndex: $0.2) }
        self.updates = updateIndices.map { GridNodeUpdateItem(index: $0.0, previousIndex: $0.2, item: $0.1.item(account: account, interaction: interaction, theme: theme)) }
    }
}

/// The import's state: the stickers that passed verification, and the progress of the upload once it started.
private final class ImportStickerPackModel {
    enum Phase: Equatable {
        case preview
        case importing(progress: CGFloat, count: Int32, total: Int32)
        case completed(total: Int32)
    }

    let context: AccountContext
    let stickerPack: ImportStickerPack

    var stickerResources: [UUID: EngineMediaResource] = [:]
    private var uploadedStickerResources: [UUID: EngineMediaResource] = [:]

    private(set) var items: [StickerPackPreviewGridEntry] = []
    private(set) var isReady: Bool
    private(set) var phase: Phase = .preview
    private(set) var version: Int = 0

    var updated: ((ComponentTransition) -> Void)?

    private let disposable = MetaDisposable()

    init(context: AccountContext, stickerPack: ImportStickerPack) {
        self.context = context
        self.stickerPack = stickerPack
        if case .image = stickerPack.type.contentType {
            self.isReady = true
        } else {
            self.isReady = false
        }
        self.update(verifiedStickers: Set(), declinedStickers: Set(), uploadedStickerResources: [:], notify: false)
    }

    deinit {
        self.disposable.dispose()
    }

    private func notify(_ transition: ComponentTransition) {
        self.version += 1
        self.updated?(transition)
    }

    func update(verifiedStickers: Set<UUID>, declinedStickers: Set<UUID>, uploadedStickerResources: [UUID: EngineMediaResource], notify: Bool = true) {
        self.uploadedStickerResources = uploadedStickerResources
        var updatedItems: [StickerPackPreviewGridEntry] = []
        for item in self.stickerPack.stickers {
            if declinedStickers.contains(item.uuid) {
                continue
            }
            if let resource = self.stickerResources[item.uuid] {
                item.resource = resource
            } else {
                let resource = LocalFileMediaResource(fileId: Int64.random(in: Int64.min ... Int64.max))
                self.context.engine.resources.storeResourceData(id: EngineMediaResource.Id(resource.id), data: item.data)
                item.resource = EngineMediaResource(resource)
                self.stickerResources[item.uuid] = EngineMediaResource(resource)
            }
            var isInitiallyVerified = false
            if case .image = item.content {
                isInitiallyVerified = true
            }
            updatedItems.append(StickerPackPreviewGridEntry(index: updatedItems.count, stickerItem: item, isVerified: isInitiallyVerified || verifiedStickers.contains(item.uuid)))
        }
        self.items = updatedItems

        if case .image = self.stickerPack.type.contentType {
        } else {
            self.isReady = self.stickerPack.stickers.count == (verifiedStickers.count + declinedStickers.count) && updatedItems.count > 0
        }
        if notify {
            self.notify(.spring(duration: 0.4))
        }
    }

    func removeItem(uuid: UUID) {
        self.items.removeAll(where: { $0.stickerItem.uuid == uuid })
        self.notify(.easeInOut(duration: 0.3))
    }

    func cancel() {
        self.disposable.set(nil)
    }

    func createStickerSet(title: String, shortName: String, completed: @escaping (StickerPackCollectionInfo, [StickerPackItem], StickerPackItem?) -> Void) {
        var stickers: [ImportSticker] = []
        for item in self.items {
            var dimensions = PixelDimensions(width: 512, height: 512)
            if case let .image(data) = item.stickerItem.content, let image = UIImage(data: data) {
                dimensions = PixelDimensions(image.size)
            }
            if let resource = self.uploadedStickerResources[item.stickerItem.uuid] {
                if let localResource = item.stickerItem.resource {
                    self.context.engine.resources.copyResourceData(from: localResource.id, to: resource.id)
                }
                stickers.append(ImportSticker(resource: .standalone(resource: resource._asResource()), emojis: item.stickerItem.emojis, dimensions: dimensions, duration: nil, mimeType: item.stickerItem.mimeType, keywords: item.stickerItem.keywords))
            } else if let resource = item.stickerItem.resource {
                stickers.append(ImportSticker(resource: .standalone(resource: resource._asResource()), emojis: item.stickerItem.emojis, dimensions: dimensions, duration: nil, mimeType: item.stickerItem.mimeType, keywords: item.stickerItem.keywords))
            }
        }
        var thumbnailSticker: ImportSticker?
        if let thumbnail = self.stickerPack.thumbnail {
            var dimensions = PixelDimensions(width: 512, height: 512)
            if case let .image(data) = thumbnail.content, let image = UIImage(data: data) {
                dimensions = PixelDimensions(image.size)
            }
            let resource = LocalFileMediaResource(fileId: Int64.random(in: Int64.min ... Int64.max))
            self.context.engine.resources.storeResourceData(id: EngineMediaResource.Id(resource.id), data: thumbnail.data)
            thumbnailSticker = ImportSticker(resource: .standalone(resource: resource), emojis: [], dimensions: dimensions, duration: nil, mimeType: thumbnail.mimeType, keywords: thumbnail.keywords)
        }
        let firstStickerItem = thumbnailSticker ?? stickers.first

        self.phase = .importing(progress: 0.0, count: 0, total: Int32(stickers.count))
        self.notify(.easeInOut(duration: 0.2))

        self.disposable.set((self.context.engine.stickers.createStickerSet(title: title, shortName: shortName, stickers: stickers, thumbnail: thumbnailSticker, type: self.stickerPack.type.importType, software: self.stickerPack.software)
        |> deliverOnMainQueue).start(next: { [weak self] status in
            guard let self else {
                return
            }
            if case let .complete(info, items) = status {
                let total: Int32
                if case let .importing(_, _, value) = self.phase {
                    total = value
                } else {
                    total = Int32(stickers.count)
                }
                self.phase = .completed(total: total)
                self.notify(.immediate)
                let _ = self.context.engine.stickers.addStickerPackInteractively(info: info, items: items).start()
                completed(info, items, firstStickerItem?.stickerPackItem ?? items.first)
            } else if case let .progress(progress, count, total) = status {
                self.phase = .importing(progress: CGFloat(progress), count: count, total: total)
                self.notify(.immediate)
            }
        }, error: { _ in
        }))
    }
}

private final class ImportStickerPackContentComponent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let model: ImportStickerPackModel
    let version: Int
    let sheetExternalState: ResizableSheetComponent<EnvironmentType>.ExternalState
    let presentInGlobalOverlay: (ViewController) -> Void

    init(
        model: ImportStickerPackModel,
        version: Int,
        sheetExternalState: ResizableSheetComponent<EnvironmentType>.ExternalState,
        presentInGlobalOverlay: @escaping (ViewController) -> Void
    ) {
        self.model = model
        self.version = version
        self.sheetExternalState = sheetExternalState
        self.presentInGlobalOverlay = presentInGlobalOverlay
    }

    static func ==(lhs: ImportStickerPackContentComponent, rhs: ImportStickerPackContentComponent) -> Bool {
        return lhs.model === rhs.model && lhs.version == rhs.version
    }

    final class View: UIView {
        private let gridNode: GridNode
        private let interaction = StickerPackPreviewInteraction(playAnimatedStickers: true)
        private var currentItems: [StickerPackPreviewGridEntry] = []

        private let radialStatus: RadialStatusNode
        private let radialCheck: RadialStatusNode
        private let radialStatusBackground: ASImageNode
        private let radialStatusText = ComponentView<Empty>()
        private let progressText = ComponentView<Empty>()
        private let infoText = ComponentView<Empty>()

        private var component: ImportStickerPackContentComponent?
        private var theme: PresentationTheme?
        private var lastPhase: ImportStickerPackModel.Phase = .preview

        override init(frame: CGRect) {
            self.gridNode = GridNode()
            self.radialStatus = RadialStatusNode(backgroundNodeColor: .clear)
            self.radialCheck = RadialStatusNode(backgroundNodeColor: .clear)
            self.radialStatusBackground = ASImageNode()
            self.radialStatusBackground.isUserInteractionEnabled = false
            self.radialStatusBackground.displaysAsynchronously = false

            super.init(frame: frame)

            self.addSubview(self.gridNode.view)
            self.addSubview(self.radialStatusBackground.view)
            self.addSubview(self.radialStatus.view)
            self.addSubview(self.radialCheck.view)

            self.gridNode.view.addGestureRecognizer(PeekControllerGestureRecognizer(contentAtPoint: { [weak self] point -> Signal<(UIView, CGRect, PeekControllerContent)?, NoError>? in
                guard let self, let component = self.component else {
                    return nil
                }
                guard let itemNode = self.gridNode.itemNodeAtPoint(point) as? StickerPackPreviewGridItemNode, let item = itemNode.stickerPackItem else {
                    return nil
                }
                let presentationData = component.model.context.sharedContext.currentPresentationData.with { $0 }
                var menuItems: [ContextMenuItem] = []
                if self.currentItems.count > 1 {
                    menuItems.append(.action(ContextMenuActionItem(text: presentationData.strings.ImportStickerPack_RemoveFromImport, textColor: .destructive, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Delete"), color: theme.contextMenu.destructiveColor) }, action: { [weak self] _, f in
                        f(.dismissWithoutContent)
                        self?.component?.model.removeItem(uuid: item.uuid)
                    })))
                }
                return .single((itemNode.view, itemNode.bounds, StickerPreviewPeekContent(context: component.model.context, item: item, menu: menuItems)))
            }, present: { [weak self] content, sourceView, sourceRect in
                guard let self, let component = self.component else {
                    return nil
                }
                let presentationData = component.model.context.sharedContext.currentPresentationData.with { $0 }
                let controller = makePeekController(presentationData: presentationData, content: content, sourceView: {
                    return (sourceView, sourceRect)
                })
                controller.visibilityUpdated = { [weak self] visible in
                    self?.gridNode.forceHidden = visible
                }
                component.presentInGlobalOverlay(controller)
                return controller
            }, updateContent: { [weak self] content in
                var item: ImportStickerPack.Sticker?
                if let content = content as? StickerPreviewPeekContent {
                    item = content.item
                }
                self?.updatePreviewingItem(item: item, animated: true)
            }, activateBySingleTap: true))
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        private func updatePreviewingItem(item: ImportStickerPack.Sticker?, animated: Bool) {
            if self.interaction.previewedItem !== item {
                self.interaction.previewedItem = item
                self.gridNode.forEachItemNode { itemNode in
                    if let itemNode = itemNode as? StickerPackPreviewGridItemNode {
                        itemNode.updatePreviewing(animated: animated)
                    }
                }
            }
        }

        private func updateText(_ view: ComponentView<Empty>, string: NSAttributedString, width: CGFloat) -> CGSize {
            let size = view.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(text: .plain(string), horizontalAlignment: .center, maximumNumberOfLines: 4)),
                environment: {},
                containerSize: CGSize(width: width, height: 1000.0)
            )
            if let textView = view.view, textView.superview == nil {
                textView.isUserInteractionEnabled = false
                self.addSubview(textView)
            }
            return size
        }

        private func playCompletion(theme: PresentationTheme) {
            self.radialCheck.transitionToState(.progress(color: .clear, lineWidth: 6.0, value: 1.0, cancelEnabled: false, animateRotation: false), animated: false, synchronous: true, completion: {})
            self.radialCheck.transitionToState(.check(theme.list.itemAccentColor), animated: true, synchronous: true, completion: {})
            for layer in [self.radialStatus.layer, self.radialStatusBackground.layer, self.radialCheck.layer] {
                layer.animateScale(from: 1.0, to: 1.05, duration: 0.07, delay: 0.0, timingFunction: CAMediaTimingFunctionName.linear.rawValue, removeOnCompletion: false, additive: false, completion: { [weak layer] _ in
                    layer?.animateScale(from: 1.05, to: 1.0, duration: 0.07, delay: 0.0, timingFunction: CAMediaTimingFunctionName.easeOut.rawValue, removeOnCompletion: false, additive: false)
                })
            }
            if let textView = self.radialStatusText.view {
                textView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false)
                textView.layer.animateScale(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false)
            }
        }

        func update(component: ImportStickerPackContentComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<ViewControllerComponentContainer.Environment>, transition: ComponentTransition) -> CGSize {
            let environment = environment[ViewControllerComponentContainer.Environment.self].value
            let theme = environment.theme
            let strings = environment.strings
            let model = component.model

            let isFirstTime = self.component == nil
            self.component = component

            if isFirstTime {
                component.sheetExternalState.setTrackedScrollView(self.gridNode.scrollView)
            }

            let themeUpdated = self.theme !== theme
            self.theme = theme

            // iPhone Duo: the content keeps to the band between the side insets.
            let bandMinX = environment.safeInsets.left + 16.0
            let bandWidth = availableSize.width - environment.safeInsets.left - environment.safeInsets.right - 32.0
            let bandCenterX = bandMinX + bandWidth / 2.0

            let topInset: CGFloat = 64.0
            var contentHeight: CGFloat = topInset

            let isImporting: Bool
            switch model.phase {
            case .preview:
                isImporting = false
            case .importing, .completed:
                isImporting = true
            }

            // The grid.
            let itemsPerRow: Int
            if case .emoji = model.stickerPack.type {
                itemsPerRow = 8
            } else {
                itemsPerRow = 4
            }
            let itemWidth = floor(bandWidth / CGFloat(itemsPerRow))
            let gridWidth = itemWidth * CGFloat(itemsPerRow)
            let itemCount = model.items.count
            let rowCount = itemCount / itemsPerRow + (itemCount % itemsPerRow != 0 ? 1 : 0)
            let visibleRowCount = min(CGFloat(rowCount), 3.5)
            let gridHeight = max(itemWidth, ceil(visibleRowCount * itemWidth))

            var gridTransaction: StickerPackPreviewGridTransaction?
            if isFirstTime || self.currentItems != model.items {
                gridTransaction = StickerPackPreviewGridTransaction(previousList: self.currentItems, list: model.items, account: model.context.account, interaction: self.interaction, theme: theme)
                self.currentItems = model.items
            }
            let gridSize = CGSize(width: gridWidth, height: gridHeight)
            self.gridNode.transaction(GridNodeTransaction(deleteItems: gridTransaction?.deletions ?? [], insertItems: gridTransaction?.insertions ?? [], updateItems: gridTransaction?.updates ?? [], scrollToItem: nil, updateLayout: GridNodeUpdateLayout(layout: GridNodeLayout(size: gridSize, insets: UIEdgeInsets(), preloadSize: 80.0, type: .fixed(itemSize: CGSize(width: itemWidth, height: itemWidth), fillWidth: nil, lineSpacing: 0.0, itemSpacing: nil)), transition: transition.containedViewLayoutTransition), itemTransition: .immediate, stationaryItems: .none, updateFirstIndexInSectionOffset: nil), completion: { _ in })
            transition.setFrame(view: self.gridNode.view, frame: CGRect(origin: CGPoint(x: floor(bandCenterX - gridWidth / 2.0), y: contentHeight), size: gridSize))
            transition.setAlpha(view: self.gridNode.view, alpha: isImporting ? 0.0 : 1.0)
            self.gridNode.isUserInteractionEnabled = !isImporting

            // The progress.
            let radialSize: CGFloat = 160.0
            let radialFrame = CGRect(origin: CGPoint(x: floor(bandCenterX - radialSize / 2.0), y: topInset + 8.0), size: CGSize(width: radialSize, height: radialSize))
            if themeUpdated || self.radialStatusBackground.image == nil {
                self.radialStatusBackground.image = generateCircleImage(diameter: radialSize, lineWidth: 6.0, color: theme.list.itemAccentColor.withMultipliedAlpha(0.2))
            }
            transition.setFrame(view: self.radialStatus.view, frame: radialFrame)
            transition.setFrame(view: self.radialStatusBackground.view, frame: radialFrame)
            let checkSize: CGFloat = 112.0
            transition.setFrame(view: self.radialCheck.view, frame: CGRect(origin: CGPoint(x: radialFrame.midX - checkSize / 2.0, y: radialFrame.midY - checkSize / 2.0), size: CGSize(width: checkSize, height: checkSize)))

            var progressValue: CGFloat = 0.0
            var count: Int32 = 0
            var total: Int32 = 0
            switch model.phase {
            case .preview:
                break
            case let .importing(progress, countValue, totalValue):
                progressValue = progress
                count = countValue
                total = totalValue
            case let .completed(totalValue):
                progressValue = 1.0
                count = totalValue
                total = totalValue
            }
            if isImporting {
                let animated: Bool
                if case .preview = self.lastPhase {
                    animated = false
                } else {
                    animated = true
                }
                self.radialStatus.transitionToState(.progress(color: theme.list.itemAccentColor, lineWidth: 6.0, value: max(0.01, progressValue), cancelEnabled: false, animateRotation: false), animated: animated, synchronous: true, completion: {})
            }
            if case .completed = model.phase, case .importing = self.lastPhase {
                self.playCompletion(theme: theme)
            }
            self.lastPhase = model.phase

            let radialTextSize = self.updateText(self.radialStatusText, string: NSAttributedString(string: "\(Int(progressValue * 100.0))%", font: Font.with(size: 32.0, design: .round, weight: .semibold), textColor: theme.list.itemPrimaryTextColor), width: radialSize)
            let progressTextSize = self.updateText(self.progressText, string: NSAttributedString(string: strings.ImportStickerPack_Of(String(count), String(total)).string, font: Font.semibold(17.0), textColor: theme.list.itemPrimaryTextColor), width: bandWidth)
            let infoTextSize = self.updateText(self.infoText, string: NSAttributedString(string: strings.ImportStickerPack_InProgress, font: Font.regular(15.0), textColor: theme.list.itemSecondaryTextColor), width: bandWidth)

            let progressTextFrame = CGRect(origin: CGPoint(x: floor(bandCenterX - progressTextSize.width / 2.0), y: radialFrame.maxY + 24.0), size: progressTextSize)
            let infoTextFrame = CGRect(origin: CGPoint(x: floor(bandCenterX - infoTextSize.width / 2.0), y: progressTextFrame.maxY + 12.0), size: infoTextSize)
            if let view = self.radialStatusText.view {
                transition.setFrame(view: view, frame: CGRect(origin: CGPoint(x: radialFrame.midX - radialTextSize.width / 2.0, y: radialFrame.midY - radialTextSize.height / 2.0), size: radialTextSize))
            }
            if let view = self.progressText.view {
                transition.setFrame(view: view, frame: progressTextFrame)
            }
            if let view = self.infoText.view {
                transition.setFrame(view: view, frame: infoTextFrame)
            }
            for view in [self.radialStatus.view, self.radialStatusBackground.view, self.radialCheck.view, self.radialStatusText.view, self.progressText.view, self.infoText.view] {
                if let view {
                    transition.setAlpha(view: view, alpha: isImporting ? 1.0 : 0.0)
                }
            }

            let buttonInsets = ContainerViewLayout.concentricInsets(bottomInset: environment.safeInsets.bottom, innerDiameter: 52.0, sideInset: 30.0)
            if isImporting {
                contentHeight = infoTextFrame.maxY + max(24.0, buttonInsets.bottom)
            } else {
                contentHeight += gridHeight + 24.0 + 52.0 + buttonInsets.bottom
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

private final class ImportStickerPackSheetComponent: CombinedComponent {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let model: ImportStickerPackModel
    let parentNavigationController: NavigationController?

    init(model: ImportStickerPackModel, parentNavigationController: NavigationController?) {
        self.model = model
        self.parentNavigationController = parentNavigationController
    }

    static func ==(lhs: ImportStickerPackSheetComponent, rhs: ImportStickerPackSheetComponent) -> Bool {
        return lhs.model === rhs.model
    }

    final class State: ComponentState {
        let model: ImportStickerPackModel
        let sheetExternalState = ResizableSheetComponent<EnvironmentType>.ExternalState()
        let shortNameSuggestionDisposable = MetaDisposable()

        init(model: ImportStickerPackModel) {
            self.model = model
            super.init()

            model.updated = { [weak self] transition in
                self?.updated(transition: transition)
            }
        }

        deinit {
            self.shortNameSuggestionDisposable.dispose()
        }
    }

    func makeState() -> State {
        return State(model: self.model)
    }

    static var body: Body {
        let sheet = Child(ResizableSheetComponent<EnvironmentType>.self)
        let animateOut = StoredActionSlot(Action<Void>.self)

        return { context in
            let component = context.component
            let state = context.state
            let model = component.model
            let environment = context.environment[EnvironmentType.self]
            let theme = environment.theme
            let strings = environment.strings
            let controller = environment.controller

            let dismiss: (Bool) -> Void = { animated in
                model.cancel()
                if animated {
                    animateOut.invoke(Action { _ in
                        controller()?.dismiss(completion: nil)
                    })
                } else {
                    controller()?.dismiss(completion: nil)
                }
            }

            let isEmoji: Bool
            if case .emoji = model.stickerPack.type {
                isEmoji = true
            } else {
                isEmoji = false
            }

            let title: String
            var isImporting = false
            var isCompleted = false
            switch model.phase {
            case .preview:
                title = isEmoji ? strings.ImportStickerPack_EmojiCount(Int32(model.items.count)) : strings.ImportStickerPack_StickerCount(Int32(model.items.count))
            case .importing:
                isImporting = true
                title = isEmoji ? strings.ImportStickerPack_ImportingEmojis : strings.ImportStickerPack_ImportingStickers
            case .completed:
                isImporting = true
                isCompleted = true
                title = isEmoji ? strings.ImportStickerPack_ImportingEmojis : strings.ImportStickerPack_ImportingStickers
            }

            let completed: (StickerPackCollectionInfo, [StickerPackItem], StickerPackItem?) -> Void = { info, items, topItem in
                let context = model.context
                let navigationController = component.parentNavigationController
                Queue.mainQueue().after(1.0) {
                    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                    controller()?.presentInGlobalOverlay(UndoOverlayController(presentationData: presentationData, content: .stickersModified(title: presentationData.strings.StickerPackActionInfo_AddedTitle, text: presentationData.strings.StickerPackActionInfo_AddedText(info.title).string, undo: false, info: info, topItem: topItem, context: context), elevatedLayout: false, action: { action in
                        if case .info = action {
                            (navigationController?.viewControllers.last as? ViewController)?.present(StickerPackScreen(context: context, mode: .settings, mainStickerPack: .id(id: info.id.id, accessHash: info.accessHash), stickerPacks: [], parentNavigationController: navigationController, actionPerformed: { _ in
                            }), in: .window(.root))
                        }
                        return true
                    }))
                    dismiss(true)
                }
            }

            let createPressed: () -> Void = { [weak state] in
                guard let state, let controller = controller() else {
                    return
                }
                let context = model.context
                var proceedImpl: ((String, String?) -> Void)?
                let titleController = stickerPackEditTitleAlertScreen(context: context, title: strings.ImportStickerPack_ChooseName, text: strings.ImportStickerPack_ChooseNameDescription, placeholder: strings.ImportStickerPack_NamePlaceholder, value: nil, maxLength: 64, apply: { [weak state] title in
                    guard let state, let title else {
                        return
                    }
                    state.shortNameSuggestionDisposable.set((context.engine.stickers.getStickerSetShortNameSuggestion(title: title)
                    |> deliverOnMainQueue).start(next: { suggestedShortName in
                        proceedImpl?(title, suggestedShortName)
                    }))
                }, cancel: { [weak state] in
                    state?.shortNameSuggestionDisposable.set(nil)
                })
                proceedImpl = { [weak titleController, weak controller] title, suggestedShortName in
                    // The title alert has waited with its progress for the suggestion; the link alert replaces it.
                    titleController?.dismiss()
                    let linkController = importStickerPackShortNameAlertScreen(context: context, title: strings.ImportStickerPack_ChooseLink, text: strings.ImportStickerPack_ChooseLinkDescription, placeholder: "", value: suggestedShortName, maxLength: 64, apply: { shortName in
                        if let shortName {
                            model.createStickerSet(title: title, shortName: shortName, completed: completed)
                        }
                    })
                    controller?.present(linkController, in: .window(.root))
                }
                controller.present(titleController, in: .window(.root))
            }

            var bottomItem: AnyComponent<Empty>?
            if !isImporting {
                let buttonTitle = isEmoji ? strings.ImportStickerPack_CreateNewEmojiPack : strings.ImportStickerPack_CreateNewStickerSet
                bottomItem = AnyComponent(ButtonComponent(
                    background: ButtonComponent.Background(
                        style: .glass,
                        color: theme.list.itemCheckColors.fillColor,
                        foreground: theme.list.itemCheckColors.foregroundColor,
                        pressedColor: theme.list.itemCheckColors.fillColor.withMultipliedAlpha(0.9)
                    ),
                    content: AnyComponentWithIdentity(
                        id: AnyHashable(0),
                        component: AnyComponent(ButtonTextContentComponent(
                            text: buttonTitle,
                            badge: 0,
                            textColor: theme.list.itemCheckColors.foregroundColor,
                            badgeBackground: theme.list.itemCheckColors.foregroundColor,
                            badgeForeground: theme.list.itemCheckColors.fillColor
                        ))
                    ),
                    isEnabled: model.isReady,
                    action: {
                        createPressed()
                    }
                ))
            }

            let sheet = sheet.update(
                component: ResizableSheetComponent<EnvironmentType>(
                    content: AnyComponent<EnvironmentType>(ImportStickerPackContentComponent(
                        model: model,
                        version: model.version,
                        sheetExternalState: state.sheetExternalState,
                        presentInGlobalOverlay: { c in
                            controller()?.presentInGlobalOverlay(c)
                        }
                    )),
                    titleItem: AnyComponent(MultilineTextComponent(
                        text: .plain(NSAttributedString(string: title, font: Font.semibold(17.0), textColor: theme.list.itemPrimaryTextColor))
                    )),
                    leftItem: isCompleted ? nil : AnyComponent(GlassBarButtonComponent(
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
                    bottomItem: bottomItem,
                    backgroundColor: .color(theme.list.modalPlainBackgroundColor),
                    allowsExpansion: false,
                    externalState: state.sheetExternalState,
                    animateOut: animateOut
                ),
                environment: {
                    environment
                    ResizableSheetComponentEnvironment(
                        theme: theme,
                        statusBarHeight: environment.statusBarHeight,
                        safeInsets: environment.safeInsets,
                        inputHeight: environment.inputHeight,
                        metrics: environment.metrics,
                        deviceMetrics: environment.deviceMetrics,
                        isDisplaying: environment.value.isVisible,
                        isCentered: environment.presentsFloatingPanels,
                        screenSize: context.availableSize,
                        regularMetricsSize: CGSize(width: 430.0, height: 900.0),
                        dismiss: { animated in
                            if !isCompleted {
                                dismiss(animated)
                            }
                        }
                    )
                },
                availableSize: context.availableSize,
                transition: context.transition
            )
            context.add(sheet
                .position(CGPoint(x: context.availableSize.width / 2.0, y: context.availableSize.height / 2.0))
            )

            return context.availableSize
        }
    }
}

public final class ImportStickerPackController: ViewControllerComponentContainer, StandalonePresentableController {
    public var dismissed: (() -> Void)?

    private let context: AccountContext
    private let stickerPack: ImportStickerPack
    private let model: ImportStickerPackModel
    private var verificationDisposable: Disposable?
    private var didCallDismissed = false

    public init(context: AccountContext, stickerPack: ImportStickerPack, parentNavigationController: NavigationController?) {
        self.context = context
        self.stickerPack = stickerPack
        let model = ImportStickerPackModel(context: context, stickerPack: stickerPack)
        self.model = model

        super.init(context: context, component: ImportStickerPackSheetComponent(
            model: model,
            parentNavigationController: parentNavigationController
        ), navigationBarAppearance: .none, theme: .default)

        self.statusBar.statusBarStyle = .Ignore
        self.navigationPresentation = .flatModal
        self.blocksBackgroundWhenInOverlay = true
        self.acceptsFocusWhenInOverlay = true

        self.verifyStickers()
    }

    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.verificationDisposable?.dispose()
    }

    private func verifyStickers() {
        if case .image = self.stickerPack.type.contentType {
            return
        }
        let model = self.model
        let context = self.context
        let stickers = self.stickerPack.stickers
        self.verificationDisposable = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
        |> mapToSignal { peer -> Signal<EnginePeer, NoError> in
            if let peer {
                return .single(peer)
            } else {
                return .never()
            }
        }
        |> mapToSignal { peer -> Signal<[(UUID, StickerVerificationStatus, EngineMediaResource?)], NoError> in
            var signals: [Signal<(UUID, StickerVerificationStatus, EngineMediaResource?), NoError>] = []
            for sticker in stickers {
                if let resource = model.stickerResources[sticker.uuid] {
                    signals.append(context.engine.stickers.uploadSticker(peer: peer, resource: resource, thumbnail: nil, alt: sticker.emojis.first ?? "", dimensions: PixelDimensions(width: 512, height: 512), duration: nil, mimeType: sticker.mimeType)
                    |> map { result -> (UUID, StickerVerificationStatus, EngineMediaResource?) in
                        switch result {
                        case .progress:
                            return (sticker.uuid, .loading, nil)
                        case let .complete(resource, mimeType):
                            if ["application/x-tgsticker", "video/webm"].contains(mimeType) {
                                return (sticker.uuid, .verified, resource)
                            } else {
                                return (sticker.uuid, .declined, nil)
                            }
                        }
                    }
                    |> `catch` { _ -> Signal<(UUID, StickerVerificationStatus, EngineMediaResource?), NoError> in
                        return .single((sticker.uuid, .declined, nil))
                    })
                }
            }
            return combineLatest(signals)
        }
        |> deliverOnMainQueue).start(next: { results in
            var verifiedStickers = Set<UUID>()
            var declinedStickers = Set<UUID>()
            var uploadedStickerResources: [UUID: EngineMediaResource] = [:]
            for (uuid, result, resource) in results {
                switch result {
                case .verified:
                    if let resource {
                        verifiedStickers.insert(uuid)
                        uploadedStickerResources[uuid] = resource
                    } else {
                        declinedStickers.insert(uuid)
                    }
                case .declined:
                    declinedStickers.insert(uuid)
                case .loading:
                    break
                }
            }
            model.update(verifiedStickers: verifiedStickers, declinedStickers: declinedStickers, uploadedStickerResources: uploadedStickerResources)
        })
    }

    override public func dismiss(completion: (() -> Void)? = nil) {
        if !self.didCallDismissed {
            self.didCallDismissed = true
            self.acceptsFocusWhenInOverlay = false
            self.model.cancel()
            self.dismissed?()
        }
        super.dismiss(completion: completion)
    }
}
