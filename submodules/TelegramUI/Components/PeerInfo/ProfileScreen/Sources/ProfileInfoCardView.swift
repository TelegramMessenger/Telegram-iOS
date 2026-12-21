import Foundation
import UIKit
import Display
import ComponentFlow
import TelegramPresentationData
import AccountContext
import AppBundle
import TextFormat
import MultilineTextWithEntitiesComponent
import ButtonComponent
import ProfileModel

/// One rounded card of rows (F §2.9): the info card (a label over a value) or the actions card below it. Over a coloured
/// page the card is the backdrop under it darkened (`ProfileCardStyle`), so it is drawn as a vertical gradient of
/// `cardColor(over:)` sampled down the page's gradient; in the standard look it is the theme's cell colour.
///
/// Each row is a view of its own (`ProfileInfoRowView`): it measures itself with its real text layout, takes taps and
/// long presses, and is taken whole into its menu. The card is measured first (`measure`), so the page can lay the
/// header out around the rows' heights, then placed (`update`).
final class ProfileInfoCardView: UIView {
    struct Row: Equatable {
        enum Icon: Equatable {
            case qrCode
            case gift
            /// A concealed value's eye (My Profile's phone number under the dust): the tap shows the value.
            case reveal
            /// A shown value's crossed eye: the tap hides it again.
            case conceal
            /// An action row's trailing picture (the encryption key's), part of the row's tap.
            case image(UIImage)
            /// An action row's leading icon, tinted by the caller (edit mode's rows, slice 3a Decision 9): centred on a
            /// 24 pt column at x 16, the text at x 56.
            case leading(UIImage)
            /// An action row's leading icon on the 30 pt column of a bot's settings rows (slice 4a): centred on it at
            /// x 16, the text at x 61 (Add Another Provider, under the providers).
            case leadingWide(UIImage)
        }

        /// A filled button under the value (a bot's Open App or Add Key, slice 4a): today's
        /// `PeerInfoScreenLabeledValueItem.Button`, a 52 pt glass button the row's width.
        struct Button: Equatable {
            var title: String
        }

        /// The row's kind, stable across updates (row views and menus are keyed by it, never by index).
        var id: String
        var label: String
        var rightLabel: String?
        /// The value, with its colours (and, from the entity rows, its links) applied.
        var value: NSAttributedString
        /// A second line under the value (the username's "also" mentions).
        var extra: NSAttributedString?
        var icon: Icon?
        /// The colour the icon is drawn in (a white image, tinted): a colour of the card's set, so it animates on the look
        /// switch. Nil: the image as it is. The QR code and the gift are drawn in `.icon`.
        var iconTint: Tint?
        /// The bio and the note: collapsed to 3 lines (all 4 when exactly 4) under "more", or expanded for good.
        var collapse: Collapse?
        /// An action row: one centred line, 52 pt.
        var isAction: Bool = false
        var handleSpoilers: Bool = false
        /// The spoilers drawn as dust (My Profile's concealed phone number); off, a concealed spoiler is a gap.
        var spoilerDust: Bool = false
        var hasTap: Bool = false
        var hasMenu: Bool = false
        var accessibilityLabel: String
        /// The custom action that opens the row's menu (today's `Common_More`).
        var accessibilityMoreLabel: String = ""
        var iconAccessibilityLabel: String?
        /// A row drawn by a view of its own inside the row (business hours): the row keeps its tap, menu and highlight.
        var custom: ProfileInfoRowCustomContent?
        var button: Button?
        /// Where the separator under the row starts: the card's inset, or the text's after an icon (a bot's providers).
        var separatorInset: CGFloat?
    }

    struct Collapse: Equatable {
        /// The value cut to its first lines of text (today's `trimToLineCount`), shown while collapsed.
        var collapsedValue: NSAttributedString
        var isExpanded: Bool
        var moreTitle: String
    }

    /// A colour of the card's set, by role. The rows take their colours from the set given to `update`, through its
    /// transition, so a change of set (the look switch) animates as layer properties instead of cross-fading.
    enum Tint: Equatable {
        case label
        case value
        case extra
        case accent
        case destructive
        case icon

        func color(_ colors: Colors) -> UIColor {
            switch self {
            case .label:
                return colors.label
            case .value:
                return colors.value
            case .extra:
                return colors.extra
            case .accent:
                return colors.accentAction
            case .destructive:
                return colors.destructiveAction
            case .icon:
                return colors.icon
            }
        }
    }

    /// The rows' text is built in these colours, one per tint, so it is the same in both looks: the row maps each colour to
    /// its tint and draws it in the set given to `measure` (`ProfileInfoRowView.tinted`), as layers whose colours animate.
    static let textSentinels: Colors = {
        func sentinel(_ index: Int) -> UIColor {
            return UIColor(red: CGFloat(index) / 255.0, green: 3.0 / 255.0, blue: 7.0 / 255.0, alpha: 1.0)
        }
        return Colors(label: sentinel(1), value: sentinel(2), extra: sentinel(3), accentAction: sentinel(4), destructiveAction: sentinel(5), icon: sentinel(6), separator: sentinel(7), highlight: sentinel(8), linkHighlight: sentinel(9))
    }()

    /// The tint a text colour of `textSentinels` stands for.
    static func tint(sentinel color: UIColor) -> Tint? {
        let sentinels = ProfileInfoCardView.textSentinels
        for tint in [Tint.label, .value, .extra, .accent, .destructive, .icon] where tint.color(sentinels).isEqual(color) {
            return tint
        }
        return nil
    }

    struct Colors: Equatable {
        var label: UIColor
        var value: UIColor
        var extra: UIColor
        var accentAction: UIColor
        var destructiveAction: UIColor
        var icon: UIColor
        var separator: UIColor
        /// A row's press highlight (today's `itemHighlightedBackgroundColor`, or white at 0.1 on a coloured card).
        var highlight: UIColor
        /// A pressed link's highlight (today's accent at 0.2).
        var linkHighlight: UIColor

        /// The colours the rows' text is built in (`ProfileInfoCardView.textSentinels`).
        static var textSentinels: Colors {
            return ProfileInfoCardView.textSentinels
        }
    }

    /// F §2.9, Info.swift:71-111.
    static let cornerRadius: CGFloat = 26.0
    static let oneLineRowHeight: CGFloat = 64.0
    static let horizontalInset: CGFloat = 16.0
    static let qrTrailingInset: CGFloat = 12.0
    static let qrSize: CGFloat = 30.0
    static let qrTop: CGFloat = 15.0
    static let topPadding: CGFloat = 11.0
    static let labelValueSpacing: CGFloat = 3.0
    static let bottomPadding: CGFloat = 10.0
    static let labelLineHeight: CGFloat = 18.0
    static let valueLineHeight: CGFloat = 22.0
    /// One display pixel, as a list's separators (0.66 pt was two pixels on a 3x screen, three where it straddled them).
    static let separatorHeight: CGFloat = UIScreenPixel

    static func labelAttributes(color: UIColor) -> [NSAttributedString.Key: Any] {
        return [.font: Font.regular(15.0), .foregroundColor: color]
    }

    static func valueAttributes(color: UIColor) -> [NSAttributedString.Key: Any] {
        return [.font: Font.regular(17.0), .foregroundColor: color]
    }

    var onTap: ((String, UIView) -> Void)?
    var onMenu: ((String, ContextExtractedContentContainingView, ContextGesture?) -> Void)?
    var onIcon: ((String) -> Void)?
    /// A row was taken into its menu (true) or put back after it (false).
    var onMenuExtraction: ((String, Bool) -> Void)?
    /// A link in a row's value (`isExtra`: in the line under it) was tapped or long-pressed.
    /// A link in a row: its row, the action, the link, whether it is in the extra line, and where it is (the text's view
    /// and the link's first rect in it), for a long tap's menu.
    var onLink: ((String, TextLinkItemActionType, TextLinkItem, Bool, UIView?, CGRect?) -> Void)?
    var onExpand: ((String) -> Void)?
    /// A row's button (the about's Open App or Add Key) was tapped.
    var onButton: ((String) -> Void)?

    /// The card's colour down its height, animating on the look switch (`ProfileCardFill`).
    private let fill = ProfileCardFill()
    private var rowViews: [String: ProfileInfoRowView] = [:]
    private var separators: [String: UIView] = [:]
    private var rows: [Row] = []
    private var rowHeights: [CGFloat] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.layer.addSublayer(self.fill.layer)
        self.fill.layer.cornerCurve = .continuous
        self.fill.layer.cornerRadius = ProfileInfoCardView.cornerRadius
        self.fill.layer.masksToBounds = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Updates the rows' content for a card `width` wide and returns each row's height, in order. A text built in
    /// `textSentinels` takes `colors` through `transition`.
    func measure(rows: [Row], width: CGFloat, context: AccountContext, theme: PresentationTheme, colors: Colors, transition: ComponentTransition) -> [CGFloat] {
        let ids = Set(rows.map(\.id))
        for (id, view) in self.rowViews where !ids.contains(id) {
            view.removeFromSuperview()
            self.rowViews[id] = nil
            self.separators[id]?.removeFromSuperview()
            self.separators[id] = nil
        }
        var heights: [CGFloat] = []
        for row in rows {
            let view: ProfileInfoRowView
            if let current = self.rowViews[row.id] {
                view = current
            } else {
                view = ProfileInfoRowView(rowId: row.id)
                view.onTap = { [weak self] id, view in
                    self?.onTap?(id, view)
                }
                view.onMenu = { [weak self] id, extracted, gesture in
                    self?.onMenu?(id, extracted, gesture)
                }
                view.onIcon = { [weak self] id in
                    self?.onIcon?(id)
                }
                view.onMenuExtraction = { [weak self] id, isExtracted in
                    self?.onMenuExtraction?(id, isExtracted)
                }
                view.onLink = { [weak self] id, action, item, isExtra, sourceView, sourceRect in
                    self?.onLink?(id, action, item, isExtra, sourceView, sourceRect)
                }
                view.onExpand = { [weak self] id in
                    self?.onExpand?(id)
                }
                view.onButton = { [weak self] id in
                    self?.onButton?(id)
                }
                self.addSubview(view)
                self.rowViews[row.id] = view
                let separator = UIView()
                self.addSubview(separator)
                self.separators[row.id] = separator
            }
            heights.append(view.measure(row: row, width: width, context: context, theme: theme, colors: colors, transition: transition))
        }
        self.rows = rows
        self.rowHeights = heights
        return heights
    }

    /// A row's view, by row id (the birthday row is the confetti's source).
    /// Re-samples the card's colour only (slice 2a: the card moves over the screen-fixed gradient as the page scrolls).
    /// `background(y)` is the card's colour at `y` in this card's coordinates. `transition` animates a change of colours
    /// (the look switch); a scroll's re-sample (immediate) re-aims a running one (`ProfileCardFill`).
    /// The fill's stops, evenly down the card: the same at every sample, so made once (a recording samples every card at
    /// every vertex).
    private static let backgroundLocations: [NSNumber] = (0 ..< 8).map { NSNumber(value: Double($0) / 7.0) }

    func updateBackground(_ background: (CGFloat) -> UIColor, transition: ComponentTransition = .immediate, writer: ProfileMotionWriter? = nil) {
        let height = self.fill.layer.bounds.height
        let locations = ProfileInfoCardView.backgroundLocations
        var sampledColors: [UIColor] = []
        sampledColors.reserveCapacity(locations.count)
        for location in locations {
            sampledColors.append(background(CGFloat(location.doubleValue) * height))
        }
        self.fill.update(colors: sampledColors, locations: locations, transition: transition, writer: writer)
    }

    func rowView(id: String) -> UIView? {
        return self.rowViews[id]
    }

    /// Places the rows measured last. `background(y)` is the card's colour at `y` in this card's coordinates.
    func update(size: CGSize, background: (CGFloat) -> UIColor, colors: Colors, transition: ComponentTransition) {
        self.fill.layer.frame = CGRect(origin: CGPoint(), size: size)
        self.updateBackground(background, transition: transition)

        var y: CGFloat = 0.0
        for (index, row) in self.rows.enumerated() {
            guard let view = self.rowViews[row.id] else {
                continue
            }
            let height = index < self.rowHeights.count ? self.rowHeights[index] : ProfileInfoCardView.oneLineRowHeight
            let frame = CGRect(x: 0.0, y: y, width: size.width, height: height)
            // A row in its menu is the menu's: it is placed when it comes back.
            if !view.isInMenu {
                transition.setFrame(view: view, frame: frame)
            }
            let isFirst = index == 0
            let isLast = index == self.rows.count - 1
            view.update(size: frame.size, colors: colors, extractedBackground: background(frame.midY), roundsTop: isFirst, roundsBottom: isLast, transition: transition)

            if let separator = self.separators[row.id] {
                separator.isHidden = isLast
                (separator.backgroundColor == nil ? .immediate : transition).setBackgroundColor(view: separator, color: colors.separator)
                let separatorX = row.separatorInset ?? ProfileInfoCardView.horizontalInset
                transition.setFrame(view: separator, frame: CGRect(x: separatorX, y: y + height - ProfileInfoCardView.separatorHeight, width: size.width - separatorX - ProfileInfoCardView.horizontalInset, height: ProfileInfoCardView.separatorHeight))
            }
            y += height
        }
    }
}

/// One row of a card. Its root is the row's context source (a long press opens its menu); inside, a container the
/// menu takes whole. One recognizer owns the row's taps (today's row: the text takes no touches of its own), and the
/// root draws transparent contents so taps on the row's blank area arrive on iOS 26/27.
final class ProfileInfoRowView: ContextControllerSourceView {
    /// Edit mode's leading icon column (slice 3a, Decision 9): 24 pt at x 16, the text at x 56.
    static let leadingIconColumn: CGFloat = 24.0
    static let leadingIconTextX: CGFloat = 56.0
    /// A bot's settings rows (slice 4a): a 30 pt icon at x 16, the text at x 61 (today's 16 + 29 + 16).
    static let wideIconColumn: CGFloat = 30.0
    static let wideIconTextX: CGFloat = 61.0
    /// The about's button: 18 pt under the text (23 pt from the top without text), 16 pt above the row's end.
    static let buttonHeight: CGFloat = 52.0
    static let buttonTopSpacing: CGFloat = 18.0
    static let buttonTopWithoutText: CGFloat = 23.0
    static let buttonBottomSpacing: CGFloat = 16.0

    /// Where an action row's text starts: after a leading icon, else at the card's inset.
    static func actionTextX(_ row: ProfileInfoCardView.Row) -> CGFloat {
        if case .leading = row.icon {
            return ProfileInfoRowView.leadingIconTextX
        }
        if case .leadingWide = row.icon {
            return ProfileInfoRowView.wideIconTextX
        }
        return ProfileInfoCardView.horizontalInset
    }

    let rowId: String
    private let extracted = ContextExtractedContentContainingView()
    private let extractedBackground = UIView()
    private let highlightView = UIView()
    private let labelView = ProfileTintText()
    private let rightLabelView = ProfileTintText()
    private let valueView = ComponentView<Empty>()
    private let extraView = ComponentView<Empty>()
    private let iconView = ProfileTintImageView()
    /// "more" over a fade, at the end of a collapsed text.
    private let moreView = UIView()
    /// Clear to the card's colour over 40 pt, then solid (today's `generateExpandBackground`), animating on the switch.
    private let moreFill = ProfileCardFill()
    private let moreLabel = ProfileTintText()
    private var moreTitle = ""
    /// Measures the full text's line count for the collapse.
    private let measureNode = ImmediateTextNode()
    private let valueExternal = MultilineTextWithEntitiesComponent.External()
    private var linkHighlight: LinkHighlightingNode?
    private var buttonView: ComponentView<Empty>?
    private var buttonSize = CGSize()

    private var row: ProfileInfoCardView.Row?
    private var valueSize = CGSize()
    private var extraSize = CGSize()
    private var showsMore = false
    private(set) var isInMenu = false

    var onTap: ((String, UIView) -> Void)?
    var onMenu: ((String, ContextExtractedContentContainingView, ContextGesture?) -> Void)?
    var onIcon: ((String) -> Void)?
    var onMenuExtraction: ((String, Bool) -> Void)?
    /// A link in a row: its row, the action, the link, whether it is in the extra line, and where it is (the text's view
    /// and the link's first rect in it), for a long tap's menu.
    var onLink: ((String, TextLinkItemActionType, TextLinkItem, Bool, UIView?, CGRect?) -> Void)?
    var onExpand: ((String) -> Void)?
    var onButton: ((String) -> Void)?

    /// The QR code's and the gift's icons, white, tinted with the card's icon colour.
    static let qrImage: UIImage? = generateTintedImage(image: UIImage(bundleImageName: "Settings/QrIcon"), color: .white)
    static let giftImage: UIImage? = generateTintedImage(image: UIImage(bundleImageName: "Premium/Gift"), color: .white)
    /// The eye and the crossed eye (a concealed value's show and hide), white, tinted as the QR code.
    static let revealImage: UIImage? = generateTintedImage(image: UIImage(bundleImageName: "Peer Info/ShowIcon"), color: .white)
    static let concealImage: UIImage? = generateTintedImage(image: UIImage(bundleImageName: "Peer Info/HideIcon"), color: .white)

    private static let transparentContents: CGImage? = generateImage(CGSize(width: 1.0, height: 1.0), opaque: false, rotatedContext: { size, context in
        context.clear(CGRect(origin: CGPoint(), size: size))
    })?.cgImage

    init(rowId: String) {
        self.rowId = rowId
        super.init(frame: CGRect())

        self.layer.contents = ProfileInfoRowView.transparentContents
        self.addSubview(self.extracted)
        self.extractedBackground.alpha = 0.0
        self.extractedBackground.layer.cornerCurve = .continuous
        self.extracted.contentView.addSubview(self.extractedBackground)
        self.highlightView.alpha = 0.0
        self.extracted.contentView.addSubview(self.highlightView)
        self.labelView.isUserInteractionEnabled = false
        self.extracted.contentView.addSubview(self.labelView)
        self.rightLabelView.isUserInteractionEnabled = false
        self.extracted.contentView.addSubview(self.rightLabelView)
        self.iconView.centersImage = true
        self.iconView.isUserInteractionEnabled = true
        self.iconView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.iconTapped)))
        self.extracted.contentView.addSubview(self.iconView)
        self.moreView.isHidden = true
        // Its own layer renders nothing (the fade and the label are subviews), and such a view gets no real touches on
        // iOS 26/27: transparent contents, as the row's root.
        self.moreView.layer.contents = ProfileInfoRowView.transparentContents
        self.moreFill.layer.startPoint = CGPoint(x: 0.0, y: 0.5)
        self.moreFill.layer.endPoint = CGPoint(x: 1.0, y: 0.5)
        self.moreView.layer.addSublayer(self.moreFill.layer)
        self.moreLabel.isUserInteractionEnabled = false
        self.moreView.addSubview(self.moreLabel)
        self.moreView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.moreTapped)))
        self.extracted.contentView.addSubview(self.moreView)

        self.targetViewForActivationProgress = self.extracted.contentView
        self.shouldBegin = { [weak self] point in
            guard let self else {
                return false
            }
            return !self.isOverIcon(point) && !self.isOverMore(point) && !self.isOverButton(point) && self.link(at: point) == nil
        }
        self.activated = { [weak self] gesture, _ in
            guard let self, let row = self.row, row.hasMenu else {
                gesture.cancel()
                return
            }
            self.onMenu?(self.rowId, self.extracted, gesture)
        }
        self.extracted.willUpdateIsExtractedToContextPreview = { [weak self] isExtracted, transition in
            guard let self else {
                return
            }
            if isExtracted {
                self.isInMenu = true
                self.onMenuExtraction?(self.rowId, true)
            }
            transition.updateAlpha(layer: self.extractedBackground.layer, alpha: isExtracted ? 1.0 : 0.0)
        }
        self.extracted.isExtractedToContextPreviewUpdated = { [weak self] isExtracted in
            guard let self, !isExtracted else {
                return
            }
            self.isInMenu = false
            self.onMenuExtraction?(self.rowId, false)
        }

        let recognizer = TapLongTapOrDoubleTapGestureRecognizer(target: self, action: #selector(self.tapGesture(_:)))
        recognizer.tapActionAtPoint = { [weak self] point in
            guard let self, let row = self.row else {
                return .fail
            }
            if row.custom?.defersTaps == true {
                return .fail
            }
            if self.isOverIcon(point) || self.isOverMore(point) || self.isOverButton(point) {
                return .fail
            }
            if self.customControl(at: point) != nil {
                return .keepWithSingleTap
            }
            if self.link(at: point) != nil {
                return .waitForSingleTap
            }
            if self.concealedSpoiler(at: point) != nil {
                return .keepWithSingleTap
            }
            return row.hasTap ? .keepWithSingleTap : .fail
        }
        recognizer.highlight = { [weak self] point in
            guard let self else {
                return
            }
            if let point, let link = self.link(at: point) {
                self.showLinkHighlight(rects: link.rects, in: link.view)
                return
            }
            self.showLinkHighlight(rects: nil, in: nil)
            let isHighlighted = point != nil && self.row?.hasTap == true
            if isHighlighted {
                self.highlightView.layer.removeAllAnimations()
                self.highlightView.alpha = 1.0
            } else if self.highlightView.alpha != 0.0 {
                self.highlightView.alpha = 0.0
                self.highlightView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.25)
            }
        }
        self.addGestureRecognizer(recognizer)

        self.isAccessibilityElement = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private struct LinkAtPoint {
        let item: TextLinkItem
        let isExtra: Bool
        /// In `textView`'s space.
        let rects: [CGRect]
        let view: UIView
        /// The text node's view, which the rects are in.
        let textView: UIView
    }

    /// Today's `linkItemAtPoint`: a URL, a mention or a hashtag in the value or the line under it (a concealed spoiler
    /// hides its links).
    private func link(at point: CGPoint) -> LinkAtPoint? {
        var candidates: [(view: MultilineTextWithEntitiesComponent.View, isExtra: Bool)] = []
        if let view = self.valueView.view as? MultilineTextWithEntitiesComponent.View {
            candidates.append((view, false))
        }
        if self.row?.extra != nil, let view = self.extraView.view as? MultilineTextWithEntitiesComponent.View {
            candidates.append((view, true))
        }
        for (view, isExtra) in candidates {
            let local = self.convert(point, to: view)
            guard view.bounds.contains(local), let (index, attributes) = view.attributes(at: local) else {
                continue
            }
            if attributes[NSAttributedString.Key(rawValue: TelegramTextAttributes.Spoiler)] != nil, view.isSpoilerConcealed {
                return nil
            }
            let names: [(String, (Any) -> TextLinkItem?)] = [
                (TelegramTextAttributes.URL, { ($0 as? String).flatMap { TextLinkItem.url(url: $0, concealed: false) } }),
                (TelegramTextAttributes.PeerTextMention, { ($0 as? String).flatMap { TextLinkItem.mention($0) } }),
                (TelegramTextAttributes.Hashtag, { ($0 as? TelegramHashtag).flatMap { TextLinkItem.hashtag($0.peerName, $0.hashtag) } })
            ]
            for (name, make) in names {
                if let value = attributes[NSAttributedString.Key(rawValue: name)], let item = make(value) {
                    let rects = view.textNode.attributeRects(name: name, at: index) ?? []
                    return LinkAtPoint(item: item, isExtra: isExtra, rects: rects, view: view, textView: view.textNode.view)
                }
            }
        }
        return nil
    }

    /// A concealed spoiler under `point` in the value, with the point in its text node.
    private func concealedSpoiler(at point: CGPoint) -> (view: MultilineTextWithEntitiesComponent.View, point: CGPoint)? {
        guard let view = self.valueView.view as? MultilineTextWithEntitiesComponent.View, view.isSpoilerConcealed else {
            return nil
        }
        let local = self.convert(point, to: view)
        guard view.bounds.contains(local), let (_, attributes) = view.attributes(at: local), attributes[NSAttributedString.Key(rawValue: TelegramTextAttributes.Spoiler)] != nil else {
            return nil
        }
        return (view, CGPoint(x: local.x - view.textNode.frame.minX, y: local.y - view.textNode.frame.minY))
    }

    private func showLinkHighlight(rects: [CGRect]?, in view: UIView?) {
        if let rects, !rects.isEmpty, let view {
            let highlight: LinkHighlightingNode
            if let current = self.linkHighlight {
                highlight = current
            } else {
                highlight = LinkHighlightingNode(color: self.linkHighlightColor)
                self.linkHighlight = highlight
                self.extracted.contentView.insertSubview(highlight.view, belowSubview: view)
            }
            highlight.frame = view.frame
            highlight.updateRects(rects)
        } else if let highlight = self.linkHighlight {
            self.linkHighlight = nil
            highlight.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.18, removeOnCompletion: false, completion: { [weak highlight] _ in
                highlight?.view.removeFromSuperview()
            })
        }
    }

    private var linkHighlightColor: UIColor = .clear

    private func isOverMore(_ point: CGPoint) -> Bool {
        guard !self.moreView.isHidden else {
            return false
        }
        return self.moreView.convert(self.moreView.bounds, to: self).insetBy(dx: -8.0, dy: -8.0).contains(point)
    }

    @objc private func moreTapped() {
        self.onExpand?(self.rowId)
    }

    /// The about's button takes its own touches (its pressed look); the row's tap and menu stay off it.
    private func isOverButton(_ point: CGPoint) -> Bool {
        guard let view = self.buttonView?.view, view.superview != nil, !view.isHidden else {
            return false
        }
        return view.convert(view.bounds, to: self).contains(point)
    }

    private func isOverIcon(_ point: CGPoint) -> Bool {
        guard !self.iconView.isHidden, self.iconView.isUserInteractionEnabled else {
            return false
        }
        let iconFrame = self.iconView.convert(self.iconView.bounds, to: self).insetBy(dx: -6.0, dy: -6.0)
        return iconFrame.contains(point)
    }

    @objc private func tapGesture(_ recognizer: TapLongTapOrDoubleTapGestureRecognizer) {
        guard recognizer.state == .ended, let (gesture, location) = recognizer.lastRecognizedGestureAndLocation else {
            return
        }
        switch gesture {
        case .tap:
            if let control = self.customControl(at: location) {
                control()
            } else if let spoiler = self.concealedSpoiler(at: location) {
                if self.row?.icon == .reveal {
                    // A value the screen conceals: its eye's state decides, so the tap goes to the eye.
                    self.iconTapped()
                } else {
                    spoiler.view.textNode.dustNode?.revealAtLocation(spoiler.point)
                }
            } else if let link = self.link(at: location) {
                self.onLink?(self.rowId, .tap, link.item, link.isExtra, link.textView, link.rects.first)
            } else if self.row?.hasTap == true {
                self.onTap?(self.rowId, self.extracted)
            }
        case .longTap:
            if let link = self.link(at: location) {
                self.onLink?(self.rowId, .longTap, link.item, link.isExtra, link.textView, link.rects.first)
            }
        default:
            break
        }
    }

    @objc private func iconTapped() {
        self.onIcon?(self.rowId)
    }

    /// A control inside a custom row that takes the tap instead of the row.
    private func customControl(at point: CGPoint) -> (() -> Void)? {
        guard let custom = self.row?.custom else {
            return nil
        }
        return custom.control(at: custom.view.convert(point, from: self))
    }

    /// A custom row: the row's own text views hide, and the content measures itself.
    private func measureCustom(_ custom: ProfileInfoRowCustomContent, row: ProfileInfoCardView.Row, width: CGFloat, transition: ComponentTransition) -> CGFloat {
        self.labelView.isHidden = true
        self.rightLabelView.isHidden = true
        self.valueView.view?.isHidden = true
        self.extraView.view?.isHidden = true
        self.iconView.isHidden = true
        self.moreView.isHidden = true
        self.showsMore = false
        if custom.view.superview !== self.extracted.contentView {
            custom.view.isUserInteractionEnabled = custom.takesTouches
            self.extracted.contentView.insertSubview(custom.view, belowSubview: self.moreView)
        }
        let height = custom.measure(width: width, transition: transition)
        self.accessibilityLabel = row.accessibilityLabel
        self.accessibilityValue = custom.accessibilityValue
        self.accessibilityHint = custom.accessibilityHint
        self.accessibilityTraits = (row.hasTap ? UIAccessibilityTraits.button : []).union(custom.accessibilityTraits)
        if row.hasMenu {
            self.accessibilityCustomActions = custom.accessibilityActions + [UIAccessibilityCustomAction(name: row.accessibilityMoreLabel, actionHandler: { [weak self] _ in
                guard let self else {
                    return false
                }
                self.onMenu?(self.rowId, self.extracted, nil)
                return true
            })]
        } else {
            self.accessibilityCustomActions = custom.accessibilityActions.isEmpty ? nil : custom.accessibilityActions
        }
        return height
    }

    override func accessibilityActivate() -> Bool {
        if let custom = self.row?.custom, custom.accessibilityActivate() {
            return true
        }
        return super.accessibilityActivate()
    }

    private static func valueWidth(width: CGFloat, hasIcon: Bool) -> CGFloat {
        let trailing = hasIcon ? ProfileInfoCardView.qrTrailingInset + ProfileInfoCardView.qrSize + 8.0 : ProfileInfoCardView.horizontalInset
        return max(1.0, width - ProfileInfoCardView.horizontalInset - trailing)
    }

    /// A row's text in the card's colours. A text built in `textSentinels` (every run in one of its colours) is marked
    /// with a role per tint and drawn in `tintColors`, the set's colours, which animate (`MultilineTextWithEntitiesComponent`);
    /// one the tints cannot draw (`tintable` false, or a block quote) takes the set's colours at once. A text with other
    /// colours keeps them, its sentinel runs taking the set's.
    static func tinted(_ text: NSAttributedString, colors: ProfileInfoCardView.Colors, tintable: Bool) -> (text: NSAttributedString, tintColors: [UIColor]?) {
        let whole = NSRange(location: 0, length: text.length)
        var runs: [(range: NSRange, tint: ProfileInfoCardView.Tint?)] = []
        var isSentinel = text.length > 0
        text.enumerateAttribute(.foregroundColor, in: whole, options: []) { value, range, _ in
            let tint = (value as? UIColor).flatMap { ProfileInfoCardView.tint(sentinel: $0) }
            if tint == nil {
                isSentinel = false
            }
            runs.append((range, tint))
        }
        var hasBlockQuote = false
        text.enumerateAttribute(NSAttributedString.Key("Attribute__Blockquote"), in: whole, options: []) { value, _, stop in
            if value != nil {
                hasBlockQuote = true
                stop.pointee = true
            }
        }
        let result = NSMutableAttributedString(attributedString: text)
        if !isSentinel || !tintable || hasBlockQuote {
            // Drawn in its colours: each sentinel run takes the set's colour at once, other runs keep theirs, and a block
            // quote's colours (a sentinel too, its base colour) are mapped alike.
            for run in runs {
                if let tint = run.tint {
                    result.addAttribute(.foregroundColor, value: tint.color(colors), range: run.range)
                }
            }
            func mapped(_ color: UIColor?) -> UIColor? {
                guard let color, let tint = ProfileInfoCardView.tint(sentinel: color.withAlphaComponent(1.0)) else {
                    return color
                }
                return tint.color(colors).withMultipliedAlpha(color.alpha)
            }
            text.enumerateAttribute(NSAttributedString.Key("Attribute__Blockquote"), in: whole, options: []) { value, range, _ in
                guard let quote = value as? TextNodeBlockQuoteData else {
                    return
                }
                result.addAttribute(NSAttributedString.Key("Attribute__Blockquote"), value: TextNodeBlockQuoteData(kind: quote.kind, title: quote.title, color: mapped(quote.color) ?? quote.color, secondaryColor: mapped(quote.secondaryColor), tertiaryColor: mapped(quote.tertiaryColor), backgroundColor: mapped(quote.backgroundColor) ?? quote.backgroundColor, fillColor: mapped(quote.fillColor), isCollapsible: quote.isCollapsible), range: range)
            }
            return (result, nil)
        }
        // Roles in the tints' order, so a role keeps its colour whichever tint the text starts with.
        let order: [ProfileInfoCardView.Tint] = [.label, .value, .extra, .accent, .destructive, .icon]
        let tints = order.filter { tint in runs.contains(where: { $0.tint == tint }) }
        for run in runs {
            if let tint = run.tint, let role = tints.firstIndex(of: tint) {
                result.addAttribute(TextTintRoles.roleKey, value: role, range: run.range)
            }
        }
        return (result, tints.map { $0.color(colors) })
    }

    /// Lays the row's text out for a card `width` wide and returns the row's height. Its text takes `colors` through
    /// `transition` (`tinted`).
    func measure(row: ProfileInfoCardView.Row, width: CGFloat, context: AccountContext, theme: PresentationTheme, colors: ProfileInfoCardView.Colors, transition: ComponentTransition) -> CGFloat {
        self.row = row
        self.isGestureEnabled = row.hasMenu
        if let custom = row.custom {
            return self.measureCustom(custom, row: row, width: width, transition: transition)
        }

        let valueWidth = row.isAction ? max(1.0, width - ProfileInfoRowView.actionTextX(row) - ProfileInfoCardView.horizontalInset) : ProfileInfoRowView.valueWidth(width: width, hasIcon: row.icon != nil)
        var shownValue = row.value
        var maximumLines = row.isAction ? 1 : 0
        if let collapse = row.collapse {
            self.measureNode.attributedText = row.value
            self.measureNode.maximumNumberOfLines = 0
            let measured = self.measureNode.updateLayoutInfo(CGSize(width: valueWidth, height: .greatestFiniteMagnitude))
            maximumLines = profileCollapsedMaximumLines(measuredLineCount: measured.numberOfLines, isExpanded: collapse.isExpanded)
            if !collapse.isExpanded {
                shownValue = collapse.collapsedValue
            }
        }
        let value = ProfileInfoRowView.tinted(shownValue, colors: colors, tintable: true)
        self.valueSize = self.valueView.update(
            transition: value.tintColors != nil ? transition : .immediate,
            component: AnyComponent(MultilineTextWithEntitiesComponent(
                external: self.valueExternal,
                context: context,
                animationCache: context.animationCache,
                animationRenderer: context.animationRenderer,
                placeholderColor: theme.list.mediaPlaceholderColor,
                text: .plain(value.text),
                maximumNumberOfLines: maximumLines,
                spoilerColor: theme.list.itemPrimaryTextColor,
                handleSpoilers: row.handleSpoilers,
                spoilerDust: row.spoilerDust,
                displaysAsynchronously: false,
                tintColors: value.tintColors
            )),
            environment: {},
            containerSize: CGSize(width: valueWidth, height: 10000.0)
        )
        if let valueComponentView = self.valueView.view, valueComponentView.superview == nil {
            valueComponentView.isUserInteractionEnabled = false
            self.extracted.contentView.insertSubview(valueComponentView, belowSubview: self.moreView)
        }
        if let collapse = row.collapse, !collapse.isExpanded {
            self.showsMore = profileRowShowsMore(isExpanded: collapse.isExpanded, isTruncated: self.valueExternal.layout?.truncated ?? false, collapsedLength: collapse.collapsedValue.length, fullLength: row.value.length)
            self.moreTitle = collapse.moreTitle
        } else {
            self.showsMore = false
        }
        if let extra = row.extra {
            let extraText = ProfileInfoRowView.tinted(extra, colors: colors, tintable: true)
            self.extraSize = self.extraView.update(
                transition: extraText.tintColors != nil ? transition : .immediate,
                component: AnyComponent(MultilineTextWithEntitiesComponent(
                    context: context,
                    animationCache: context.animationCache,
                    animationRenderer: context.animationRenderer,
                    placeholderColor: theme.list.mediaPlaceholderColor,
                    text: .plain(extraText.text),
                    maximumNumberOfLines: 0,
                    displaysAsynchronously: false,
                    tintColors: extraText.tintColors
                )),
                environment: {},
                containerSize: CGSize(width: valueWidth, height: 10000.0)
            )
            if let extraComponentView = self.extraView.view, extraComponentView.superview == nil {
                extraComponentView.isUserInteractionEnabled = false
                self.extracted.contentView.insertSubview(extraComponentView, belowSubview: self.moreView)
            }
            self.extraView.view?.isHidden = false
        } else {
            self.extraSize = CGSize()
            self.extraView.view?.isHidden = true
        }

        self.measureButton(row: row, width: width, theme: theme)

        self.accessibilityLabel = row.accessibilityLabel
        self.accessibilityTraits = row.hasTap ? .button : []
        // The row is one element, which hides the icon and "more" inside it: they are its custom actions, with the menu.
        let accessibilityActions = profileRowAccessibilityActions(hasTappableIcon: !row.isAction && row.icon != nil, isCollapsed: self.showsMore, hasMenu: row.hasMenu)
        var customActions: [UIAccessibilityCustomAction] = accessibilityActions.map { action -> UIAccessibilityCustomAction in
            switch action {
            case .expand:
                return UIAccessibilityCustomAction(name: row.collapse?.moreTitle ?? "", actionHandler: { [weak self] _ in
                    self?.moreTapped()
                    return true
                })
            case .icon:
                return UIAccessibilityCustomAction(name: row.iconAccessibilityLabel ?? "", actionHandler: { [weak self] _ in
                    self?.iconTapped()
                    return true
                })
            case .menu:
                return UIAccessibilityCustomAction(name: row.accessibilityMoreLabel, actionHandler: { [weak self] _ in
                    guard let self else {
                        return false
                    }
                    self.onMenu?(self.rowId, self.extracted, nil)
                    return true
                })
            }
        }
        if let button = row.button {
            customActions.insert(UIAccessibilityCustomAction(name: button.title, actionHandler: { [weak self] _ in
                guard let self else {
                    return false
                }
                self.onButton?(self.rowId)
                return true
            }), at: 0)
        }
        self.accessibilityCustomActions = customActions.isEmpty ? nil : customActions

        if row.isAction {
            // The row's font (the app's list text size) decides its height.
            let font = (row.value.length > 0 ? row.value.attribute(.font, at: 0, effectiveRange: nil) as? UIFont : nil) ?? Font.regular(17.0)
            return profileActionRowHeight(lineHeight: font.lineHeight, defaultLineHeight: Font.regular(17.0).lineHeight)
        }
        if row.button != nil, let buttonTop = self.buttonTop(row: row) {
            return buttonTop + ProfileInfoRowView.buttonHeight + ProfileInfoRowView.buttonBottomSpacing
        }
        var textHeight = max(ProfileInfoCardView.valueLineHeight, self.valueSize.height)
        if row.extra != nil {
            textHeight += self.extraSize.height
        }
        return max(ProfileInfoCardView.oneLineRowHeight, ProfileInfoCardView.topPadding + ProfileInfoCardView.labelLineHeight + ProfileInfoCardView.labelValueSpacing + textHeight + ProfileInfoCardView.bottomPadding)
    }

    /// The button's top: 18 pt under the text, or 23 pt from the row's top when the row is only its button (today's).
    private func buttonTop(row: ProfileInfoCardView.Row) -> CGFloat? {
        guard row.button != nil else {
            return nil
        }
        if row.value.length == 0 && row.label.isEmpty {
            return ProfileInfoRowView.buttonTopWithoutText
        }
        return ProfileInfoCardView.topPadding + ProfileInfoCardView.labelLineHeight + ProfileInfoCardView.labelValueSpacing + max(ProfileInfoCardView.valueLineHeight, self.valueSize.height) + ProfileInfoRowView.buttonTopSpacing
    }

    /// Today's button: glass, the check colours, semibold 17, 52 pt, the row's width less its insets.
    private func measureButton(row: ProfileInfoCardView.Row, width: CGFloat, theme: PresentationTheme) {
        guard let button = row.button else {
            if let view = self.buttonView?.view {
                view.removeFromSuperview()
            }
            self.buttonView = nil
            return
        }
        let buttonView = self.buttonView ?? ComponentView<Empty>()
        self.buttonView = buttonView
        let colors = theme.list.itemCheckColors
        self.buttonSize = buttonView.update(
            transition: .immediate,
            component: AnyComponent(ButtonComponent(
                background: ButtonComponent.Background(
                    style: .glass,
                    color: colors.fillColor,
                    foreground: colors.foregroundColor,
                    pressedColor: colors.fillColor.withMultipliedAlpha(0.8)
                ),
                content: AnyComponentWithIdentity(id: AnyHashable(button.title), component: AnyComponent(Text(text: button.title, font: Font.semibold(17.0), color: colors.foregroundColor))),
                isEnabled: true,
                allowActionWhenDisabled: false,
                displaysProgress: false,
                action: { [weak self] in
                    guard let self else {
                        return
                    }
                    self.onButton?(self.rowId)
                }
            )),
            environment: {},
            containerSize: CGSize(width: max(1.0, width - ProfileInfoCardView.horizontalInset * 2.0), height: ProfileInfoRowView.buttonHeight)
        )
        if let view = buttonView.view, view.superview == nil {
            view.isAccessibilityElement = false
            view.accessibilityElementsHidden = true
            self.extracted.contentView.addSubview(view)
        }
    }

    func update(size: CGSize, colors: ProfileInfoCardView.Colors, extractedBackground: UIColor, roundsTop: Bool, roundsBottom: Bool, transition: ComponentTransition) {
        guard let row = self.row else {
            return
        }
        let bounds = CGRect(origin: CGPoint(), size: size)
        self.extracted.frame = bounds
        self.extracted.contentView.frame = bounds
        self.extracted.contentRect = bounds

        (self.extractedBackground.backgroundColor == nil ? .immediate : transition).setBackgroundColor(view: self.extractedBackground, color: extractedBackground)
        self.extractedBackground.layer.cornerRadius = ProfileInfoCardView.cornerRadius
        self.extractedBackground.frame = bounds
        (self.highlightView.backgroundColor == nil ? .immediate : transition).setBackgroundColor(view: self.highlightView, color: colors.highlight)
        self.highlightView.frame = bounds
        self.linkHighlightColor = colors.linkHighlight
        // The highlight follows the card's rounded ends.
        var maskedCorners: CACornerMask = []
        if roundsTop {
            maskedCorners.formUnion([.layerMinXMinYCorner, .layerMaxXMinYCorner])
        }
        if roundsBottom {
            maskedCorners.formUnion([.layerMinXMaxYCorner, .layerMaxXMaxYCorner])
        }
        self.highlightView.layer.cornerCurve = .continuous
        self.highlightView.layer.cornerRadius = maskedCorners.isEmpty ? 0.0 : ProfileInfoCardView.cornerRadius
        self.highlightView.layer.maskedCorners = maskedCorners

        if let custom = row.custom {
            transition.setFrame(view: custom.view, frame: bounds)
            return
        }

        if row.isAction {
            self.labelView.isHidden = true
            self.rightLabelView.isHidden = true
            self.moreView.isHidden = true
            if case let .image(image) = row.icon {
                // Today's encryption key row: the key's picture, 24 pt, at the trailing edge. A picture, not a control.
                self.iconView.isHidden = false
                self.iconView.isUserInteractionEnabled = false
                self.iconView.update(image: image, color: row.iconTint?.color(colors) ?? .white, overlay: nil, transition: transition)
                self.iconView.frame = CGRect(x: size.width - ProfileInfoCardView.horizontalInset - 24.0, y: floor((size.height - 24.0) / 2.0), width: 24.0, height: 24.0)
            } else if case let .leading(image) = row.icon {
                // At its own size (today's), centred on the 24 pt column.
                self.iconView.isHidden = false
                self.iconView.isUserInteractionEnabled = false
                self.iconView.update(image: image, color: row.iconTint?.color(colors) ?? .white, overlay: nil, transition: transition)
                let columnMidX = ProfileInfoCardView.horizontalInset + ProfileInfoRowView.leadingIconColumn / 2.0
                self.iconView.frame = CGRect(x: floorToScreenPixels(columnMidX - image.size.width / 2.0), y: floorToScreenPixels((size.height - image.size.height) / 2.0), width: image.size.width, height: image.size.height)
            } else if case let .leadingWide(image) = row.icon {
                // At its own size, centred on the 30 pt column.
                self.iconView.isHidden = false
                self.iconView.isUserInteractionEnabled = false
                self.iconView.update(image: image, color: row.iconTint?.color(colors) ?? .white, overlay: nil, transition: transition)
                let columnMidX = ProfileInfoCardView.horizontalInset + ProfileInfoRowView.wideIconColumn / 2.0
                self.iconView.frame = CGRect(x: floorToScreenPixels(columnMidX - image.size.width / 2.0), y: floorToScreenPixels((size.height - image.size.height) / 2.0), width: image.size.width, height: image.size.height)
            } else {
                self.iconView.isHidden = true
            }
            if let valueComponentView = self.valueView.view {
                transition.setFrame(view: valueComponentView, frame: CGRect(x: ProfileInfoRowView.actionTextX(row), y: floor((size.height - self.valueSize.height) / 2.0), width: self.valueSize.width, height: self.valueSize.height))
            }
            return
        }

        self.labelView.isHidden = row.label.isEmpty
        let labelWidth = size.width - ProfileInfoCardView.horizontalInset * 2.0
        self.labelView.update(text: NSAttributedString(string: row.label, attributes: ProfileInfoCardView.labelAttributes(color: colors.label)), color: colors.label, transition: transition, maxWidth: labelWidth)
        self.labelView.frame = CGRect(x: ProfileInfoCardView.horizontalInset, y: ProfileInfoCardView.topPadding, width: labelWidth, height: ProfileInfoCardView.labelLineHeight)
        if let rightLabel = row.rightLabel {
            self.rightLabelView.isHidden = false
            let rightText = NSAttributedString(string: rightLabel, attributes: ProfileInfoCardView.labelAttributes(color: colors.label))
            let rightWidth = min(size.width, ceil(rightText.boundingRect(with: CGSize(width: size.width, height: 100.0), options: [.usesLineFragmentOrigin], context: nil).width))
            self.rightLabelView.update(text: rightText, color: colors.label, transition: transition, maxWidth: rightWidth)
            self.rightLabelView.frame = CGRect(x: size.width - ProfileInfoCardView.horizontalInset - rightWidth, y: ProfileInfoCardView.topPadding, width: rightWidth, height: ProfileInfoCardView.labelLineHeight)
        } else {
            self.rightLabelView.isHidden = true
        }

        let valueY = ProfileInfoCardView.topPadding + ProfileInfoCardView.labelLineHeight + ProfileInfoCardView.labelValueSpacing
        if let valueComponentView = self.valueView.view {
            transition.setFrame(view: valueComponentView, frame: CGRect(x: ProfileInfoCardView.horizontalInset, y: valueY, width: self.valueSize.width, height: self.valueSize.height))
        }
        if self.showsMore {
            self.moreView.isHidden = false
            let moreText = NSAttributedString(string: self.moreTitle, attributes: [.font: Font.regular(17.0)])
            self.moreLabel.update(text: moreText, color: colors.accentAction, transition: transition)
            let moreBounds = moreText.boundingRect(with: CGSize(width: size.width, height: 100.0), options: [.usesLineFragmentOrigin], context: nil)
            let moreSize = CGSize(width: ceil(moreBounds.width), height: ceil(moreBounds.height))
            // Today's place: the row's trailing edge, on the value's last line, over a 50 pt fade into the card.
            let moreFrame = CGRect(x: size.width - ceil(moreSize.width) - 14.0, y: valueY + self.valueSize.height - ceil(moreSize.height), width: ceil(moreSize.width), height: ceil(moreSize.height))
            self.moreView.frame = CGRect(x: moreFrame.minX - 50.0, y: moreFrame.minY, width: moreFrame.width + 50.0, height: moreFrame.height)
            self.moreLabel.frame = CGRect(x: 50.0, y: 0.0, width: moreFrame.width, height: moreFrame.height)
            self.moreFill.layer.frame = self.moreView.bounds
            let moreWidth = max(1.0, self.moreView.bounds.width)
            self.moreFill.update(colors: [extractedBackground.withAlphaComponent(0.0), extractedBackground, extractedBackground], locations: [0.0, NSNumber(value: Double(min(1.0, 40.0 / moreWidth))), 1.0], transition: transition)
        } else {
            self.moreView.isHidden = true
        }

        if row.extra != nil, let extraComponentView = self.extraView.view {
            transition.setFrame(view: extraComponentView, frame: CGRect(x: ProfileInfoCardView.horizontalInset, y: valueY + max(ProfileInfoCardView.valueLineHeight, self.valueSize.height), width: self.extraSize.width, height: self.extraSize.height))
        }
        if let buttonTop = self.buttonTop(row: row), let buttonComponentView = self.buttonView?.view {
            transition.setFrame(view: buttonComponentView, frame: CGRect(origin: CGPoint(x: ProfileInfoCardView.horizontalInset, y: buttonTop), size: self.buttonSize))
        }

        if let icon = row.icon {
            self.iconView.isHidden = false
            self.iconView.isUserInteractionEnabled = true
            switch icon {
            case .qrCode:
                if let image = ProfileInfoRowView.qrImage {
                    self.iconView.update(image: image, color: colors.icon, overlay: nil, transition: transition)
                }
            case .gift:
                if let image = ProfileInfoRowView.giftImage {
                    self.iconView.update(image: image, color: colors.icon, overlay: nil, transition: transition)
                }
            case .reveal, .conceal:
                if let image = icon == .reveal ? ProfileInfoRowView.revealImage : ProfileInfoRowView.concealImage {
                    self.iconView.update(image: image, color: colors.icon, overlay: nil, transition: transition)
                }
            case let .image(image), let .leading(image), let .leadingWide(image):
                self.iconView.update(image: image, color: row.iconTint?.color(colors) ?? .white, overlay: nil, transition: transition)
            }
            self.iconView.frame = CGRect(x: size.width - ProfileInfoCardView.qrTrailingInset - ProfileInfoCardView.qrSize, y: ProfileInfoCardView.qrTop, width: ProfileInfoCardView.qrSize, height: ProfileInfoCardView.qrSize)
        } else {
            self.iconView.isHidden = true
        }
    }
}

/// A row's content drawn by a view of its own (business hours). Rows compare it by identity: one object per row,
/// updated in place before each measure.
class ProfileInfoRowCustomContent: Equatable {
    let view = UIView()

    /// Lays the content out for `width` and returns the row's height. `transition` carries a change of the colours in its
    /// state (the look switch), which animate as layer properties.
    func measure(width: CGFloat, transition: ComponentTransition) -> CGFloat {
        return 0.0
    }

    /// A control at `point` (in the content's coordinates) that takes the tap instead of the row.
    func control(at point: CGPoint) -> (() -> Void)? {
        return nil
    }

    /// The content's own views take touches (the birthday picker's wheels, slice 7b); a row's content otherwise does not.
    var takesTouches: Bool {
        return false
    }

    /// The row's tap gives way to the content's own touches for now (Settings' account row while its Log Out is revealed:
    /// the item closes it, as today's `PeerInfoScreenMemberItem`).
    var defersTaps: Bool {
        return false
    }

    var accessibilityValue: String? {
        return nil
    }

    var accessibilityActions: [UIAccessibilityCustomAction] {
        return []
    }

    /// Traits the content adds to its row (a switch is a button, the active provider is selected).
    var accessibilityTraits: UIAccessibilityTraits {
        return []
    }

    var accessibilityHint: String? {
        return nil
    }

    /// VoiceOver's activation of the row when the content handles it (a switch flips); false leaves it to the row.
    func accessibilityActivate() -> Bool {
        return false
    }

    static func ==(lhs: ProfileInfoRowCustomContent, rhs: ProfileInfoRowCustomContent) -> Bool {
        return lhs === rhs
    }
}
