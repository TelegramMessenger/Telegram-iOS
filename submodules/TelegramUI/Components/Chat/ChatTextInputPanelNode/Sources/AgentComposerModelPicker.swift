import Foundation
import UIKit
import Display
import AsyncDisplayKit
import ContextUI
import TelegramPresentationData
import TelegramCore
import SwiftSignalKit
import AppBundle

/// The model menu of an agent whose provider has a whole catalog (OpenRouter, hundreds of models): a search field over
/// one scrolling list of the provider's models, loaded a page at a time from `agent.getModels` as the list scrolls and
/// searched on the server. Only the rows on screen exist.
final class AgentComposerModelPickerItem: ContextMenuCustomItem {
    /// The first page without a query, if it is loaded already: the list shows it at once.
    private let initialPage: EngineAgentModelsPage?
    private let loadPage: (_ query: String?, _ offset: String?) -> Signal<EngineAgentModelsPage, EngineAgentError>
    private let selectedModelId: String
    private let maxHeight: CGFloat
    /// How far the list runs on below the item, under the top of the next one down to its separator line, so the
    /// rows end at that line.
    private let bottomOverhang: CGFloat
    /// The text field's predictive text setting: the search keyboard is the field's own, so it keeps its height.
    private let autocorrectionType: UITextAutocorrectionType
    private let action: (EngineAgentModel) -> Void
    /// How long the menu stays open after a pick (`ContextMenuCooldown`), as for the short model list.
    private let dismissDelay: () -> Double
    private weak var pickerNode: AgentComposerModelPickerNode?

    init(initialPage: EngineAgentModelsPage?, loadPage: @escaping (_ query: String?, _ offset: String?) -> Signal<EngineAgentModelsPage, EngineAgentError>, selectedModelId: String, maxHeight: CGFloat, bottomOverhang: CGFloat = 0.0, autocorrectionType: UITextAutocorrectionType = .default, action: @escaping (EngineAgentModel) -> Void, dismissDelay: @escaping () -> Double) {
        self.initialPage = initialPage
        self.loadPage = loadPage
        self.selectedModelId = selectedModelId
        self.maxHeight = maxHeight
        self.bottomOverhang = bottomOverhang
        self.autocorrectionType = autocorrectionType
        self.action = action
        self.dismissDelay = dismissDelay
    }

    /// The menu starts folding back: the search's dimming goes, the menu keeps its size and the search lets go of the
    /// keyboard for the text field to take it.
    func menuWillDismiss() {
        self.pickerNode?.menuWillDismiss()
    }

    func node(presentationData: PresentationData, getController: @escaping () -> ContextControllerProtocol?, actionSelected: @escaping (ContextMenuActionResult) -> Void) -> ContextMenuCustomNode {
        let node = AgentComposerModelPickerNode(presentationData: presentationData, initialPage: self.initialPage, loadPage: self.loadPage, selectedModelId: self.selectedModelId, maxHeight: self.maxHeight, bottomOverhang: self.bottomOverhang, autocorrectionType: self.autocorrectionType, getController: getController, action: { [action = self.action, dismissDelay = self.dismissDelay] model in
            action(model)
            DispatchQueue.main.asyncAfter(deadline: .now() + dismissDelay()) {
                actionSelected(.default)
            }
        })
        self.pickerNode = node
        return node
    }
}

private final class AgentComposerModelPickerNode: ASDisplayNode, ContextMenuCustomNode, UITextFieldDelegate, UIScrollViewDelegate {
    private static let width: CGFloat = 300.0
    private static let sideInset: CGFloat = 18.0
    /// The search is a row of the menu, as in the app's other menus with a search (the gift store's filters, the
    /// wallet's currencies): the menu's top padding, a 42 pt row, then the menu's separator, a line in the middle of
    /// 20 pt. The list starts at that line and its rows end there, as at the slider's separator below.
    private static let searchRowTop: CGFloat = 10.0
    private static let searchRowHeight: CGFloat = 42.0
    private static let separatorY: CGFloat = 10.0 + 42.0 + 10.0
    private static let listTopInset: CGFloat = 2.0
    private static let rowHeight: CGFloat = 52.0
    /// Under the last row while more pages are to come: the spinner of the page loading.
    private static let footerHeight: CGFloat = 44.0
    /// The next page loads once the list is scrolled to within this many rows of its end.
    private static let preloadRows: CGFloat = 6.0
    /// A query goes to the server once typing pauses this long.
    private static let searchDelay: Double = 0.3
    /// How tall the menu's list gets once it is scrolled, as far as the screen lets it.
    private static let expandedHeight: CGFloat = 480.0

    /// Rows are controls, which a scroll view does not let go of once touched: this one does, so a drag that starts on
    /// a row scrolls.
    private final class ScrollView: UIScrollView {
        override func touchesShouldCancel(in view: UIView) -> Bool {
            return true
        }
    }

    private final class RowView: UIControl {
        let highlightView = UIView()
        let titleLabel = UILabel()
        let subtitleLabel = UILabel()
        let checkView = UIImageView()
        var model: EngineAgentModel?

        override init(frame: CGRect) {
            super.init(frame: frame)

            self.highlightView.alpha = 0.0
            self.highlightView.isUserInteractionEnabled = false
            self.titleLabel.isUserInteractionEnabled = false
            self.subtitleLabel.isUserInteractionEnabled = false
            self.checkView.isUserInteractionEnabled = false
            self.addSubview(self.highlightView)
            self.addSubview(self.titleLabel)
            self.addSubview(self.subtitleLabel)
            self.addSubview(self.checkView)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        /// As the menu's own items: a rounded plate 10 pt in from the menu's sides, black or white at 0.1.
        override var isHighlighted: Bool {
            didSet {
                if self.isHighlighted == oldValue {
                    return
                }
                let transition: ContainedViewLayoutTransition = .animated(duration: self.isHighlighted ? 0.15 : 0.25, curve: .easeInOut)
                transition.updateAlpha(layer: self.highlightView.layer, alpha: self.isHighlighted ? 0.1 : 0.0)
            }
        }

        func layout(width: CGFloat) {
            let size = CGSize(width: width, height: AgentComposerModelPickerNode.rowHeight)
            let sideInset = AgentComposerModelPickerNode.sideInset
            let highlightFrame = CGRect(origin: CGPoint(), size: size).insetBy(dx: 10.0, dy: 0.0)
            self.highlightView.frame = highlightFrame
            self.highlightView.layer.cornerRadius = min(20.0, highlightFrame.height * 0.5)
            let checkSize: CGFloat = 18.0
            let checkX = size.width - sideInset - checkSize
            self.checkView.frame = CGRect(x: checkX, y: floor((size.height - checkSize) * 0.5), width: checkSize, height: checkSize)
            let textWidth = checkX - 12.0 - sideInset
            // A model without a description has its name alone, centred in the row.
            if self.subtitleLabel.isHidden {
                self.titleLabel.frame = CGRect(x: sideInset, y: floor((size.height - 22.0) * 0.5), width: textWidth, height: 22.0)
            } else {
                self.titleLabel.frame = CGRect(x: sideInset, y: 6.0, width: textWidth, height: 22.0)
            }
            self.subtitleLabel.frame = CGRect(x: sideInset, y: 28.0, width: textWidth, height: 18.0)
        }
    }

    private var presentationData: PresentationData
    private let loadPage: (_ query: String?, _ offset: String?) -> Signal<EngineAgentModelsPage, EngineAgentError>
    private let selectedModelId: String
    private let maxHeight: CGFloat
    private let bottomOverhang: CGFloat
    private let autocorrectionType: UITextAutocorrectionType
    private let getController: () -> ContextControllerProtocol?
    private let action: (EngineAgentModel) -> Void

    private let searchContainerView = UIView()
    private let searchIconView = UIImageView()
    private let searchField = UITextField()
    private let searchClearButton = HighlightableButton()
    private let separatorView = UIView()
    private let listContainerView = UIView()
    private let scrollView = ScrollView()
    private let emptyLabel = UILabel()
    private let activityIndicator = UIActivityIndicatorView(style: .medium)

    /// The query the list shows the models of, trimmed; empty for every model.
    private var query = ""
    private var models: [EngineAgentModel] = []
    /// Where the next page starts; nil once the last page is in.
    private var nextOffset: String?
    private var isLoading = false
    private let loadDisposable = MetaDisposable()
    private var searchTimer: SwiftSignalKit.Timer?

    private var visibleRows: [Int: RowView] = [:]
    private var reusableRows: [RowView] = []
    private var checkImage: UIImage?
    private var didPick = false

    /// While the search has the keyboard the menu takes the room up to the header, over a dimmed chat.
    private var isSearching = false
    private var searchingHeight: CGFloat?
    private var isDismissing = false
    private var currentHeight: CGFloat = 0.0
    private var dimView: UIView?

    /// The first scroll grows the menu instead, as a sheet pulled up: the rows go with the finger until the menu is
    /// `expandedHeight` tall (or reaches the status bar), then the list scrolls.
    private var expansion: CGFloat = 0.0
    private var expansionLimit: CGFloat?
    private var isApplyingExpansion = false

    var needsSeparator: Bool {
        return true
    }

    var needsPadding: Bool {
        return false
    }

    init(presentationData: PresentationData, initialPage: EngineAgentModelsPage?, loadPage: @escaping (_ query: String?, _ offset: String?) -> Signal<EngineAgentModelsPage, EngineAgentError>, selectedModelId: String, maxHeight: CGFloat, bottomOverhang: CGFloat, autocorrectionType: UITextAutocorrectionType, getController: @escaping () -> ContextControllerProtocol?, action: @escaping (EngineAgentModel) -> Void) {
        self.presentationData = presentationData
        self.loadPage = loadPage
        self.selectedModelId = selectedModelId
        self.maxHeight = maxHeight
        self.bottomOverhang = bottomOverhang
        self.autocorrectionType = autocorrectionType
        self.getController = getController
        self.action = action

        super.init()

        if let initialPage, !initialPage.models.isEmpty {
            self.models = initialPage.models
            self.nextOffset = initialPage.nextOffset
        } else {
            self.loadNextPage(reset: true)
        }
    }

    deinit {
        self.loadDisposable.dispose()
        self.searchTimer?.invalidate()
        self.dimView?.removeFromSuperview()
    }

    override func didLoad() {
        super.didLoad()

        self.scrollView.delegate = self
        self.scrollView.alwaysBounceVertical = true
        self.scrollView.showsHorizontalScrollIndicator = false
        self.scrollView.keyboardDismissMode = .none
        self.scrollView.contentInsetAdjustmentBehavior = .never
        self.scrollView.disablesInteractiveTransitionGestureRecognizer = true
        self.scrollView.contentInset = UIEdgeInsets(top: Self.listTopInset, left: 0.0, bottom: 0.0, right: 0.0)
        self.scrollView.contentOffset = CGPoint(x: 0.0, y: -Self.listTopInset)
        if #available(iOS 26.0, *) {
            self.scrollView.topEdgeEffect.isHidden = true
            self.scrollView.bottomEdgeEffect.isHidden = true
        }
        // The list's rows end hard on the separators above and below it.
        self.listContainerView.clipsToBounds = true
        self.listContainerView.addSubview(self.scrollView)
        self.view.addSubview(self.listContainerView)

        self.emptyLabel.textAlignment = .center
        self.emptyLabel.isHidden = true
        self.scrollView.addSubview(self.emptyLabel)
        self.activityIndicator.hidesWhenStopped = true
        self.scrollView.addSubview(self.activityIndicator)

        self.view.addSubview(self.searchContainerView)
        // The whole row focuses the search, as a menu row takes a tap anywhere on it.
        let searchRowTap = UITapGestureRecognizer(target: self, action: #selector(self.searchRowTapped))
        searchRowTap.cancelsTouchesInView = false
        self.searchContainerView.addGestureRecognizer(searchRowTap)
        self.view.addSubview(self.separatorView)

        self.searchIconView.contentMode = .center
        self.searchContainerView.addSubview(self.searchIconView)

        self.searchField.delegate = self
        self.searchField.font = Font.regular(self.presentationData.listsFontSize.baseDisplaySize)
        // The text field's keyboard as it is (predictive bar, capitals, return key): another one would change the
        // keyboard's height and move the panel and the menu with it.
        self.searchField.autocorrectionType = self.autocorrectionType
        self.searchField.autocapitalizationType = .sentences
        self.searchField.spellCheckingType = .default
        self.searchField.returnKeyType = .default
        self.searchField.clearButtonMode = .never
        self.searchField.addTarget(self, action: #selector(self.searchTextChanged), for: .editingChanged)
        self.searchContainerView.addSubview(self.searchField)

        self.searchClearButton.isHidden = true
        self.searchClearButton.addTarget(self, action: #selector(self.searchClearPressed), for: .touchUpInside)
        self.searchContainerView.addSubview(self.searchClearButton)

        self.updateColors()
    }

    private func updateColors() {
        let theme = self.presentationData.theme
        let strings = self.presentationData.strings
        let fontSize = self.presentationData.listsFontSize.baseDisplaySize
        self.searchIconView.image = generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Search"), color: theme.contextMenu.primaryColor)
        self.searchClearButton.setImage(generateTintedImage(image: UIImage(bundleImageName: "Components/Search Bar/Clear"), color: theme.contextMenu.secondaryColor), for: .normal)
        self.separatorView.backgroundColor = theme.contextMenu.itemSeparatorColor
        self.searchField.font = Font.regular(fontSize)
        self.searchField.textColor = theme.contextMenu.primaryColor
        self.searchField.tintColor = theme.contextMenu.primaryColor
        self.searchField.keyboardAppearance = theme.rootController.keyboardColor.keyboardAppearance
        self.searchField.attributedPlaceholder = NSAttributedString(string: strings.Agent_Models_Search, font: Font.regular(fontSize), textColor: theme.contextMenu.secondaryColor)
        self.emptyLabel.attributedText = NSAttributedString(string: strings.Agent_Models_NotFound, font: Font.regular(15.0), textColor: theme.contextMenu.secondaryColor)
        self.activityIndicator.color = theme.contextMenu.secondaryColor
        self.checkImage = generateCheckImage(color: theme.contextMenu.primaryColor)

        for (_, row) in self.visibleRows {
            self.configure(row: row)
        }
    }

    func updateTheme(presentationData: PresentationData) {
        self.presentationData = presentationData
        if self.isNodeLoaded {
            self.updateColors()
        }
    }

    /// Loads the page after the last one in, or with `reset` the first page of the current query, dropping the list.
    private func loadNextPage(reset: Bool) {
        if reset {
            self.models = []
            self.nextOffset = nil
            self.isLoading = false
            self.loadDisposable.set(nil)
        } else if self.isLoading || self.nextOffset == nil {
            return
        }
        self.isLoading = true
        let query = self.query
        let offset = reset ? nil : self.nextOffset
        self.loadDisposable.set((self.loadPage(query.isEmpty ? nil : query, offset)
        |> deliverOnMainQueue).startStrict(next: { [weak self] page in
            guard let self, self.query == query else {
                return
            }
            self.isLoading = false
            // A model already in the list (the pages shifted under it) is not shown twice.
            let knownIds = Set(self.models.map(\.id))
            self.models.append(contentsOf: page.models.filter { !knownIds.contains($0.id) })
            self.nextOffset = page.nextOffset
            self.updateList(reset: false)
        }, error: { [weak self] _ in
            // The list stops where it is; scrolling to its end again does not retry until the query changes.
            guard let self, self.query == query else {
                return
            }
            self.isLoading = false
            self.nextOffset = nil
            self.updateList(reset: false)
        }))
        if reset {
            self.updateList(reset: true)
        }
    }

    /// Lays the list out for the models in. With `reset` the rows on screen are dropped and the list goes to its top.
    private func updateList(reset: Bool) {
        if reset {
            for (_, row) in self.visibleRows {
                row.isHidden = true
                row.isHighlighted = false
                self.reusableRows.append(row)
            }
            self.visibleRows.removeAll()
        }
        guard self.isNodeLoaded else {
            return
        }
        let width = self.scrollView.bounds.width > 0.0 ? self.scrollView.bounds.width : Self.width
        self.scrollView.contentSize = CGSize(width: width, height: self.contentHeight)
        if reset {
            self.scrollView.contentOffset = CGPoint(x: 0.0, y: -self.scrollView.contentInset.top)
        }
        self.emptyLabel.isHidden = !self.models.isEmpty || self.isLoading
        // The first page's spinner and "No models found" stand in the middle of the list's visible part, above the
        // slider's separator.
        let emptyCenterY = self.scrollView.bounds.minY + floorToScreenPixels((self.scrollView.bounds.height - self.bottomOverhang) * 0.5)
        self.emptyLabel.frame = CGRect(x: Self.sideInset, y: emptyCenterY - 10.0, width: width - Self.sideInset * 2.0, height: 20.0)
        if self.isLoading {
            // A further page's spinner goes under the last row.
            let y: CGFloat
            if self.models.isEmpty {
                y = emptyCenterY
            } else {
                y = CGFloat(self.models.count) * Self.rowHeight + Self.footerHeight * 0.5
            }
            self.activityIndicator.center = CGPoint(x: width * 0.5, y: y)
            self.activityIndicator.startAnimating()
        } else {
            self.activityIndicator.stopAnimating()
        }
        self.updateVisibleEntries()
    }

    @objc private func searchTextChanged() {
        let text = self.searchField.text ?? ""
        self.searchClearButton.isHidden = text.isEmpty
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        self.searchTimer?.invalidate()
        self.searchTimer = nil
        if query == self.query {
            return
        }
        let apply: () -> Void = { [weak self] in
            guard let self else {
                return
            }
            self.searchTimer = nil
            self.query = query
            self.loadNextPage(reset: true)
        }
        // Clearing the search shows every model at once; a query waits for typing to pause.
        if query.isEmpty {
            apply()
        } else {
            let timer = SwiftSignalKit.Timer(timeout: Self.searchDelay, repeat: false, completion: apply, queue: .mainQueue())
            self.searchTimer = timer
            timer.start()
        }
    }

    @objc private func searchClearPressed() {
        self.searchField.text = ""
        self.searchTextChanged()
    }

    @objc private func searchRowTapped() {
        if !self.searchField.isFirstResponder {
            self.searchField.becomeFirstResponder()
        }
    }

    /// Return picks the first model found; the keyboard stays either way.
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        let query = (textField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty, query == self.query, !self.didPick, let model = self.models.first {
            self.didPick = true
            self.action(model)
        }
        return false
    }

    func textFieldDidBeginEditing(_ textField: UITextField) {
        self.setSearching(true)
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        self.setSearching(false)
    }

    private func setSearching(_ isSearching: Bool) {
        if self.isSearching == isSearching {
            return
        }
        self.isSearching = isSearching
        if self.isDismissing {
            return
        }
        if isSearching, let window = self.view.window {
            // The menu grows upward from the chip it came out of: the list takes the room up to the chat's header, so
            // the menu stands between the header and the keyboard.
            let frame = self.view.convert(self.view.bounds, to: window)
            self.searchingHeight = max(self.currentHeight, frame.maxY - window.safeAreaInsets.top - 58.0)
        }
        self.updateDim(isVisible: isSearching)
        self.getController()?.requestLayout(transition: .animated(duration: 0.45, curve: .spring))
    }

    func menuWillDismiss() {
        self.isDismissing = true
        self.searchTimer?.invalidate()
        self.searchTimer = nil
        self.updateDim(isVisible: false)
        // The search is in the menu's window and the text field in the chat's, each window with its own first
        // responder: the search lets go in the same turn as the text field takes the keyboard (right after this), or
        // the keyboard would go down as the menu leaves and come back up.
        if self.searchField.isFirstResponder {
            self.searchField.resignFirstResponder()
        }
    }

    /// A light shade over the chat behind the menu while it searches; the keyboard, in a window above, stays clear.
    private func updateDim(isVisible: Bool) {
        let transition: ContainedViewLayoutTransition = .animated(duration: 0.3, curve: .easeInOut)
        if isVisible {
            guard let controllerView = self.getController()?.view else {
                return
            }
            let dimView: UIView
            if let current = self.dimView {
                dimView = current
            } else {
                dimView = UIView()
                dimView.isUserInteractionEnabled = false
                dimView.backgroundColor = .black
                dimView.alpha = 0.0
                dimView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                self.dimView = dimView
            }
            if dimView.superview !== controllerView {
                controllerView.insertSubview(dimView, at: 0)
            }
            dimView.frame = controllerView.bounds
            transition.updateAlpha(layer: dimView.layer, alpha: self.presentationData.theme.overallDarkAppearance ? 0.4 : 0.2)
        } else if let dimView = self.dimView {
            transition.updateAlpha(layer: dimView.layer, alpha: 0.0)
        }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        guard self.expansionLimit == nil, !self.isSearching, !self.isDismissing, let window = self.view.window else {
            return
        }
        let frame = self.view.convert(self.view.bounds, to: window)
        let maxHeight = min(Self.expandedHeight, frame.maxY - window.safeAreaInsets.top - 8.0)
        self.expansionLimit = max(0.0, maxHeight - self.currentHeight)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if !self.isApplyingExpansion, !self.isSearching, !self.isDismissing, let limit = self.expansionLimit, self.expansion < limit {
            let pulled = scrollView.contentOffset.y + scrollView.contentInset.top
            if pulled > 0.0 {
                let growth = min(pulled, limit - self.expansion)
                self.expansion += growth
                self.isApplyingExpansion = true
                scrollView.contentOffset.y -= growth
                self.isApplyingExpansion = false
                self.getController()?.requestLayout(transition: .immediate)
            }
        }
        self.updateVisibleEntries()
    }

    private func updateVisibleEntries() {
        let bounds = self.scrollView.bounds
        guard bounds.height > 0.0 else {
            return
        }
        // Near the end of what is loaded, the next page.
        if !self.isLoading, self.nextOffset != nil, bounds.maxY > CGFloat(self.models.count) * Self.rowHeight - Self.rowHeight * Self.preloadRows {
            self.loadNextPage(reset: false)
            self.updateList(reset: false)
            return
        }

        var visibleIndices = Set<Int>()
        if !self.models.isEmpty {
            let firstIndex = max(0, Int(floor((bounds.minY - Self.rowHeight) / Self.rowHeight)))
            let lastIndex = min(self.models.count - 1, Int(floor((bounds.maxY + Self.rowHeight) / Self.rowHeight)))
            if firstIndex <= lastIndex {
                visibleIndices = Set(firstIndex ... lastIndex)
            }
        }

        for (index, row) in self.visibleRows where !visibleIndices.contains(index) {
            row.isHidden = true
            row.isHighlighted = false
            self.visibleRows[index] = nil
            self.reusableRows.append(row)
        }

        let width = bounds.width
        for index in visibleIndices {
            if self.visibleRows[index] != nil {
                continue
            }
            let row: RowView
            if let reusable = self.reusableRows.popLast() {
                row = reusable
                row.isHidden = false
            } else {
                row = RowView()
                row.addTarget(self, action: #selector(self.rowPressed(_:)), for: .touchUpInside)
                self.scrollView.addSubview(row)
            }
            row.model = self.models[index]
            self.configure(row: row)
            row.frame = CGRect(x: 0.0, y: CGFloat(index) * Self.rowHeight, width: width, height: Self.rowHeight)
            row.layout(width: width)
            self.visibleRows[index] = row
        }
    }

    private func configure(row: RowView) {
        guard let model = row.model else {
            return
        }
        let theme = self.presentationData.theme
        row.highlightView.backgroundColor = theme.overallDarkAppearance ? UIColor.white : UIColor.black
        row.highlightView.setMonochromaticEffect(tintColor: row.highlightView.backgroundColor)
        row.titleLabel.attributedText = NSAttributedString(string: model.name, font: Font.regular(17.0), textColor: theme.contextMenu.primaryColor)
        let description = model.description.flatMap { $0.isEmpty ? nil : $0 }
        row.subtitleLabel.attributedText = description.flatMap { NSAttributedString(string: $0, font: Font.regular(13.0), textColor: theme.contextMenu.secondaryColor) }
        row.subtitleLabel.isHidden = description == nil
        let isSelected = model.id == self.selectedModelId
        row.checkView.image = isSelected ? self.checkImage : nil
        row.isAccessibilityElement = true
        row.accessibilityLabel = model.name
        row.accessibilityValue = description
        row.accessibilityTraits = isSelected ? [.button, .selected] : .button
    }

    @objc private func rowPressed(_ row: RowView) {
        guard let model = row.model, !self.didPick else {
            return
        }
        self.didPick = true
        self.action(model)
    }

    func updateLayout(constrainedWidth: CGFloat, constrainedHeight: CGFloat) -> (CGSize, (CGSize, ContainedViewLayoutTransition) -> Void) {
        var height = max(Self.separatorY + Self.rowHeight * 2.5, min(self.maxHeight, constrainedHeight)) + self.expansion
        if self.isSearching, let searchingHeight = self.searchingHeight {
            height = max(height, searchingHeight)
        }
        self.currentHeight = height
        return (CGSize(width: Self.width, height: height), { [weak self] size, transition in
            guard let self else {
                return
            }
            // As the search row of the app's other menus: the icon at 23, the text at 56, the clear button 16 from the end.
            let rowFrame = CGRect(x: 0.0, y: Self.searchRowTop, width: size.width, height: Self.searchRowHeight)
            transition.updateFrame(view: self.searchContainerView, frame: CGRect(x: 0.0, y: 0.0, width: size.width, height: Self.separatorY))
            let iconSize = self.searchIconView.image?.size ?? CGSize(width: 24.0, height: 24.0)
            transition.updateFrame(view: self.searchIconView, frame: CGRect(origin: CGPoint(x: 23.0, y: rowFrame.minY + floorToScreenPixels((rowFrame.height - iconSize.height) * 0.5)), size: iconSize))
            let clearSize = CGSize(width: 30.0, height: 30.0)
            let clearFrame = CGRect(origin: CGPoint(x: size.width - 16.0 - 24.0 - floor((clearSize.width - 24.0) * 0.5), y: rowFrame.minY + floorToScreenPixels((rowFrame.height - clearSize.height) * 0.5)), size: clearSize)
            transition.updateFrame(view: self.searchClearButton, frame: clearFrame)
            transition.updateFrame(view: self.searchField, frame: CGRect(x: 56.0, y: rowFrame.minY, width: clearFrame.minX - 4.0 - 56.0, height: rowFrame.height))
            transition.updateFrame(view: self.separatorView, frame: CGRect(x: Self.sideInset, y: Self.separatorY, width: size.width - Self.sideInset * 2.0, height: UIScreenPixel))

            let listFrame = CGRect(x: 0.0, y: Self.separatorY, width: size.width, height: size.height - Self.separatorY + self.bottomOverhang)
            transition.updateFrame(view: self.listContainerView, frame: listFrame)
            transition.updateFrame(view: self.scrollView, frame: CGRect(origin: CGPoint(), size: listFrame.size))

            self.updateList(reset: false)
        })
    }

    /// The rows in, and a footer for the spinner while more pages are to come.
    private var contentHeight: CGFloat {
        var height = CGFloat(self.models.count) * Self.rowHeight
        if !self.models.isEmpty && (self.isLoading || self.nextOffset != nil) {
            height += Self.footerHeight
        }
        return height
    }

    func canBeHighlighted() -> Bool {
        return false
    }

    func updateIsHighlighted(isHighlighted: Bool) {
    }

    func performAction() {
    }
}

/// An 18 pt tick stroked 1.98 pt with round ends, as in the short model list.
private func generateCheckImage(color: UIColor) -> UIImage? {
    return generateImage(CGSize(width: 18.0, height: 18.0), rotatedContext: { size, context in
        context.clear(CGRect(origin: CGPoint(), size: size))
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(1.98)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.move(to: CGPoint(x: 2.7, y: 9.45))
        context.addLine(to: CGPoint(x: 7.02, y: 13.77))
        context.addLine(to: CGPoint(x: 15.3, y: 4.05))
        context.strokePath()
    })
}
