import Foundation
import UIKit
import Display
import AsyncDisplayKit
import ComponentFlow
import AccountContext
import BundleIconComponent
import GlassBarButtonComponent
import TelegramPresentationData
import StoryCaptionsModel

private let captionsEditTransparentContents: CGImage? = {
    let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    context?.clear(CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0))
    return context?.makeImage()
}()

/// The previous or next phrase as one small line between two arrows; tapping it moves there. Its layer has transparent
/// contents so it receives touches between and around its subviews.
private final class CaptionsNeighbourLineView: UIControl {
    private let label = UILabel()
    private let leftArrow = UIImageView()
    private let rightArrow = UIImageView()

    private static let font = UIFont.systemFont(ofSize: 13.0, weight: .medium)
    private static let color = UIColor(white: 1.0, alpha: 0.6)
    private static let arrowSpacing: CGFloat = 6.0

    init(isUp: Bool) {
        super.init(frame: .zero)

        self.layer.contents = captionsEditTransparentContents

        let configuration = UIImage.SymbolConfiguration(pointSize: 11.0, weight: .semibold)
        let arrow = UIImage(systemName: isUp ? "arrow.up" : "arrow.down", withConfiguration: configuration)?.withTintColor(CaptionsNeighbourLineView.color, renderingMode: .alwaysOriginal)
        for view in [self.leftArrow, self.rightArrow] {
            view.image = arrow
            view.isUserInteractionEnabled = false
            self.addSubview(view)
        }
        self.label.font = CaptionsNeighbourLineView.font
        self.label.textColor = CaptionsNeighbourLineView.color
        self.label.lineBreakMode = .byTruncatingTail
        self.label.numberOfLines = 1
        self.label.isUserInteractionEnabled = false
        self.addSubview(self.label)

        self.isAccessibilityElement = true
        self.accessibilityTraits = .button
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var text: String = "" {
        didSet {
            self.label.text = self.text
            self.accessibilityLabel = self.text
            self.setNeedsLayout()
        }
    }

    static var height: CGFloat {
        return ceil(CaptionsNeighbourLineView.font.lineHeight) + 12.0
    }

    override func layoutSubviews() {
        super.layoutSubviews()

        let bounds = self.bounds
        let arrowSize = self.leftArrow.image?.size ?? CGSize(width: 10.0, height: 12.0)
        let maxLabelWidth = max(0.0, bounds.width - (arrowSize.width + CaptionsNeighbourLineView.arrowSpacing) * 2.0)
        let labelSize = self.label.sizeThatFits(CGSize(width: maxLabelWidth, height: bounds.height))
        let labelWidth = min(maxLabelWidth, ceil(labelSize.width))
        let labelHeight = ceil(CaptionsNeighbourLineView.font.lineHeight)
        let labelFrame = CGRect(x: floor((bounds.width - labelWidth) / 2.0), y: floor((bounds.height - labelHeight) / 2.0), width: labelWidth, height: labelHeight)
        self.label.frame = labelFrame
        self.leftArrow.frame = CGRect(x: labelFrame.minX - CaptionsNeighbourLineView.arrowSpacing - arrowSize.width, y: floor((bounds.height - arrowSize.height) / 2.0), width: arrowSize.width, height: arrowSize.height)
        self.rightArrow.frame = CGRect(x: labelFrame.maxX + CaptionsNeighbourLineView.arrowSpacing, y: floor((bounds.height - arrowSize.height) / 2.0), width: arrowSize.width, height: arrowSize.height)
    }
}

/// The current phrase as free text inside a dashed rounded frame (the captions object's selection border).
private final class CaptionsPhraseFieldView: UIView {
    let textView = UITextView()
    private let border = SimpleShapeLayer()

    static let font = UIFont.boldSystemFont(ofSize: 24.0)
    private static let insets = UIEdgeInsets(top: 8.0, left: 14.0, bottom: 8.0, right: 14.0)
    private static let cornerRadius: CGFloat = 12.0

    override init(frame: CGRect) {
        super.init(frame: frame)

        self.layer.contents = captionsEditTransparentContents

        self.border.lineCap = .round
        self.border.fillColor = UIColor.clear.cgColor
        self.border.strokeColor = UIColor(rgb: 0xffffff, alpha: 0.75).cgColor
        self.border.lineWidth = 2.0
        self.layer.addSublayer(self.border)

        self.textView.backgroundColor = .clear
        // Transparent contents, so a tap between or around the glyphs still reaches the text view.
        self.textView.layer.contents = captionsEditTransparentContents
        self.textView.font = CaptionsPhraseFieldView.font
        self.textView.textColor = .white
        self.textView.tintColor = .white
        self.textView.textAlignment = .center
        self.textView.keyboardAppearance = .dark
        self.textView.isScrollEnabled = false
        self.textView.textContainerInset = .zero
        self.textView.textContainer.lineFragmentPadding = 0.0
        self.addSubview(self.textView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// The field's height for `width`: the text's height plus the insets.
    func height(width: CGFloat) -> CGFloat {
        let textWidth = max(1.0, width - CaptionsPhraseFieldView.insets.left - CaptionsPhraseFieldView.insets.right)
        let textHeight = max(ceil(CaptionsPhraseFieldView.font.lineHeight), ceil(self.textView.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude)).height))
        return textHeight + CaptionsPhraseFieldView.insets.top + CaptionsPhraseFieldView.insets.bottom
    }

    override func layoutSubviews() {
        super.layoutSubviews()

        let bounds = self.bounds
        self.textView.frame = bounds.inset(by: CaptionsPhraseFieldView.insets)

        let rect = bounds.insetBy(dx: 1.0, dy: 1.0)
        let radius = min(CaptionsPhraseFieldView.cornerRadius, rect.height / 2.0)
        // The selection border's dashes: 12 per perimeter, a quarter of each dash period drawn.
        let perimeter = 2.0 * (rect.width + rect.height - radius * (4.0 - .pi))
        let dashLength = perimeter / 12.0
        self.border.lineDashPattern = [dashLength * 0.25, dashLength * 0.25] as [NSNumber]
        self.border.frame = bounds
        self.border.path = UIBezierPath(roundedRect: rect, cornerRadius: radius).cgPath
    }
}

/// The captions' phrase editor over the dimmed, paused editor: the current phrase (as the canvas splits them) is a
/// free-text field; the previous and next phrases are small lines above and below it, and tapping one commits the text
/// and moves there (the video seeks to it). Return commits and moves to the next phrase, Clear empties the field, Done
/// (the story editor's text-editing Done, at the same place) commits and hands the words back. A commit re-times the
/// phrase's words (`captionsReplacingWords`) and recomputes the phrases, which an edit can re-split.
final class CaptionsEditScreen: ViewController {
    private final class Node: ASDisplayNode, UITextViewDelegate {
        private weak var controller: CaptionsEditScreen?
        private let presentationData: PresentationData
        private let captionsStyle: CaptionsStyle
        private let width: CGFloat
        private let trimRange: Range<Double>?

        private var layout: CaptionsLayout
        private var phraseIndex: Int = 0
        private(set) var hasChanges = false

        private let dimView = UIView()
        private let clearButton = UIButton(type: .system)
        private let doneButton = ComponentView<Empty>()
        private let contentView = UIView()
        private let previousLine = CaptionsNeighbourLineView(isUp: true)
        private let nextLine = CaptionsNeighbourLineView(isUp: false)
        private let field = CaptionsPhraseFieldView()

        private var validLayout: ContainerViewLayout?

        init(controller: CaptionsEditScreen, words: [CaptionWord], style: CaptionsStyle, width: CGFloat, trimRange: Range<Double>?, time: Double) {
            self.controller = controller
            self.presentationData = controller.context.sharedContext.currentPresentationData.with { $0 }
            self.captionsStyle = style
            self.width = width
            self.trimRange = trimRange
            self.layout = CaptionsLayout(words: words, style: style, width: width, measurer: CoreTextCaptionsMeasurer())

            super.init()

            // The listed phrase at the playback time, else the nearest one.
            let phrases = self.layout.phrases
            let listed = self.listedPhrases
            if let index = listed.first(where: { phrases[$0].start <= time && time < phrases[$0].end }) {
                self.phraseIndex = index
            } else {
                var best: (index: Int, distance: Double)?
                for index in listed {
                    let phrase = phrases[index]
                    let distance = time < phrase.start ? phrase.start - time : max(0.0, time - phrase.end)
                    if best == nil || distance < best!.distance {
                        best = (index, distance)
                    }
                }
                self.phraseIndex = best?.index ?? 0
            }
        }

        var words: [CaptionWord] {
            return self.layout.words
        }

        override func didLoad() {
            super.didLoad()

            self.view.backgroundColor = .clear

            self.dimView.backgroundColor = UIColor(white: 0.0, alpha: 0.6)
            self.view.addSubview(self.dimView)

            self.clearButton.setTitle(self.presentationData.strings.Story_Editor_Captions_Clear, for: .normal)
            self.clearButton.titleLabel?.font = UIFont.systemFont(ofSize: 17.0)
            self.clearButton.setTitleColor(.white, for: .normal)
            self.clearButton.setTitleColor(UIColor(white: 1.0, alpha: 0.5), for: .highlighted)
            self.clearButton.addTarget(self, action: #selector(self.clearPressed), for: .touchUpInside)
            // Transparent contents: a layer that renders nothing gets no real touches, only its glyphs would.
            self.clearButton.layer.contents = captionsEditTransparentContents
            self.view.addSubview(self.clearButton)

            self.view.addSubview(self.contentView)
            self.contentView.addSubview(self.previousLine)
            self.contentView.addSubview(self.field)
            self.contentView.addSubview(self.nextLine)

            self.previousLine.addTarget(self, action: #selector(self.previousPressed), for: .touchUpInside)
            self.nextLine.addTarget(self, action: #selector(self.nextPressed), for: .touchUpInside)

            self.field.textView.delegate = self

            self.showPhrase(at: self.phraseIndex, direction: 0)
        }

        /// Raises the keyboard; a text view becomes first responder only once it is in a window.
        func activateInput() {
            if !self.field.textView.isFirstResponder && self.view.window != nil {
                self.field.textView.becomeFirstResponder()
            }
        }

        func animateIn() {
            self.view.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
            self.activateInput()
        }

        func animateOut(completion: @escaping () -> Void) {
            self.view.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { _ in
                completion()
            })
        }

        private func phraseText(_ index: Int) -> String {
            let phrase = self.layout.phrases[index]
            return self.layout.words[phrase.words].map { $0.text }.joined(separator: " ")
        }

        /// The phrases the editor lists and moves between: those with a word inside the trim (the layout hides the
        /// others' words), or all of them when none is. Words outside the trim are never touched.
        private var listedPhrases: [Int] {
            let all = Array(self.layout.phrases.indices)
            guard let trimRange = self.trimRange else {
                return all
            }
            let inside = all.filter { index in
                return self.layout.words[self.layout.phrases[index].words].contains(where: { word in
                    return !(word.start >= trimRange.upperBound || word.end <= trimRange.lowerBound)
                })
            }
            return inside.isEmpty ? all : inside
        }

        private func listedPhrase(before index: Int) -> Int? {
            return self.listedPhrases.last(where: { $0 < index })
        }

        private func listedPhrase(after index: Int) -> Int? {
            return self.listedPhrases.first(where: { $0 > index })
        }

        /// Applies the field's text to the current phrase's words and recomputes the phrases. Phrase indices from
        /// before the call are stale afterwards; callers find their target by time. Returns the anchor for that: the
        /// edited phrase's start after the edit (its old start when it was emptied), nil when there was no phrase.
        @discardableResult
        private func commit() -> Double? {
            guard self.phraseIndex < self.layout.phrases.count else {
                return nil
            }
            let phrase = self.layout.phrases[self.phraseIndex]
            let oldCount = self.layout.words.count
            let updated = captionsReplacingWords(self.layout.words, in: phrase.words, with: self.field.textView.text ?? "")
            if updated != self.layout.words {
                self.hasChanges = true
                self.layout = CaptionsLayout(words: updated, style: self.captionsStyle, width: self.width, measurer: CoreTextCaptionsMeasurer())
            }
            let editedCount = self.layout.words.count - (oldCount - phrase.words.count)
            if editedCount > 0 && phrase.words.lowerBound < self.layout.words.count {
                return self.layout.words[phrase.words.lowerBound].start
            }
            return phrase.start
        }

        /// Shows phrase `index`, its neighbours, and seeks the video there. `direction` -1 (moved up) or 1 (moved down)
        /// animates the lines; 0 replaces them in place.
        private func showPhrase(at index: Int, direction: Int) {
            let phrases = self.layout.phrases
            guard !phrases.isEmpty else {
                return
            }
            let index = max(0, min(phrases.count - 1, index))

            var snapshot: (view: UIView, frame: CGRect)?
            if direction != 0, self.contentView.window != nil, let view = self.contentView.snapshotView(afterScreenUpdates: false) {
                // The frame it was taken at: the relayout below moves the content.
                snapshot = (view, self.contentView.frame)
            }

            self.phraseIndex = index
            self.field.textView.text = self.phraseText(index)
            if let previous = self.listedPhrase(before: index) {
                self.previousLine.text = self.phraseText(previous)
                self.previousLine.isHidden = false
            } else {
                self.previousLine.isHidden = true
            }
            if let next = self.listedPhrase(after: index) {
                self.nextLine.text = self.phraseText(next)
                self.nextLine.isHidden = false
            } else {
                self.nextLine.isHidden = true
            }
            self.field.textView.selectedRange = NSRange(location: (self.field.textView.text as NSString).length, length: 0)

            // A little past the start, so the paused frame shows the phrase and not its first, invisible fade frame.
            let phrase = phrases[index]
            self.controller?.seek(min(phrase.start + 0.15, max(phrase.start, phrase.end - 0.01)))

            if let validLayout = self.validLayout {
                self.containerLayoutUpdated(layout: validLayout, transition: .immediate)
            }

            if let (snapshot, snapshotFrame) = snapshot {
                snapshot.frame = snapshotFrame
                self.view.insertSubview(snapshot, aboveSubview: self.contentView)
                let offset: CGFloat = CGFloat(direction) * 24.0
                snapshot.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak snapshot] _ in
                    snapshot?.removeFromSuperview()
                })
                snapshot.layer.animatePosition(from: .zero, to: CGPoint(x: 0.0, y: -offset), duration: 0.2, removeOnCompletion: false, additive: true)
                self.contentView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                self.contentView.layer.animatePosition(from: CGPoint(x: 0.0, y: offset), to: .zero, duration: 0.2, additive: true)
            }
        }

        /// Commits and moves to the listed phrase that starts after (`delta` 1) or before (-1) the edited phrase's start,
        /// so a phrase an edit split off is the next one and a merge does not come back to the same phrase.
        private func move(by delta: Int) {
            guard self.phraseIndex < self.layout.phrases.count else {
                return
            }
            guard (delta < 0 ? self.listedPhrase(before: self.phraseIndex) : self.listedPhrase(after: self.phraseIndex)) != nil else {
                return
            }
            guard let anchor = self.commit() else {
                return
            }
            if self.layout.phrases.isEmpty {
                self.controller?.complete()
                return
            }
            let phrases = self.layout.phrases
            let listed = self.listedPhrases
            let target: Int?
            if delta < 0 {
                target = listed.last(where: { phrases[$0].start < anchor - 1e-9 })
            } else {
                target = listed.first(where: { phrases[$0].start > anchor + 1e-9 })
            }
            if let target {
                self.showPhrase(at: target, direction: delta)
            } else {
                self.showPhrase(at: self.listedPhrase(atOrBefore: anchor), direction: 0)
            }
        }

        /// The last listed phrase starting at or before `time`, else the first listed one.
        private func listedPhrase(atOrBefore time: Double) -> Int {
            let listed = self.listedPhrases
            return listed.last(where: { self.layout.phrases[$0].start <= time + 1e-9 }) ?? listed.first ?? 0
        }

        @objc private func previousPressed() {
            self.move(by: -1)
        }

        @objc private func nextPressed() {
            self.move(by: 1)
        }

        private func returnPressed() {
            guard self.phraseIndex < self.layout.phrases.count else {
                return
            }
            if self.listedPhrase(after: self.phraseIndex) != nil {
                self.move(by: 1)
                return
            }
            // The last phrase: commit and stay (or, emptied, go to the one before).
            let removed = (self.field.textView.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            guard let anchor = self.commit() else {
                return
            }
            if self.layout.phrases.isEmpty {
                self.controller?.complete()
                return
            }
            if removed {
                let phrases = self.layout.phrases
                let listed = self.listedPhrases
                self.showPhrase(at: listed.last(where: { phrases[$0].start < anchor - 1e-9 }) ?? listed.last ?? 0, direction: -1)
            } else {
                self.showPhrase(at: self.listedPhrase(atOrBefore: anchor), direction: 0)
            }
        }

        @objc private func clearPressed() {
            self.field.textView.text = ""
            self.textViewDidChange(self.field.textView)
        }

        private func donePressed() {
            self.commit()
            self.controller?.complete()
        }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            if text == "\n" {
                self.returnPressed()
                return false
            }
            return true
        }

        func textViewDidChange(_ textView: UITextView) {
            if let validLayout = self.validLayout {
                self.containerLayoutUpdated(layout: validLayout, transition: .immediate)
            }
        }

        func containerLayoutUpdated(layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
            self.validLayout = layout
            let size = layout.size

            self.dimView.frame = CGRect(origin: .zero, size: size)

            let headerHeight: CGFloat = 44.0
            let doneSize = self.doneButton.update(
                transition: .immediate,
                component: AnyComponent(GlassBarButtonComponent(
                    size: CGSize(width: headerHeight, height: headerHeight),
                    backgroundColor: UIColor(rgb: 0x0088ff),
                    isDark: true,
                    state: .tintedGlass,
                    component: AnyComponentWithIdentity(
                        id: "done",
                        component: AnyComponent(BundleIconComponent(name: "Navigation/Done", tintColor: .white))
                    ),
                    action: { [weak self] _ in
                        self?.donePressed()
                    }
                )),
                environment: {},
                containerSize: CGSize(width: headerHeight, height: headerHeight)
            )
            // Exactly where the story editor's text-editing Done button is (`MediaEditorScreenComponent.View
            // .textDoneButtonFrameInWindow`): one top-row rule for both. The fallback, for an editor without its
            // component view, only keeps the button on screen.
            let doneFrame: CGRect
            if let windowFrame = self.controller?.doneButtonFrame() {
                let frame = self.view.window != nil ? self.view.convert(windowFrame, from: nil) : windowFrame
                doneFrame = CGRect(origin: frame.origin, size: doneSize)
            } else {
                let top = max(layout.statusBarHeight ?? 0.0, layout.intrinsicInsets.top + layout.safeInsets.top) + 10.0
                doneFrame = CGRect(x: size.width - layout.safeInsets.right - doneSize.width - 16.0, y: top, width: doneSize.width, height: doneSize.height)
            }
            if let doneView = self.doneButton.view {
                if doneView.superview == nil {
                    doneView.accessibilityLabel = self.presentationData.strings.Common_Done
                    self.view.addSubview(doneView)
                }
                transition.updateFrame(view: doneView, frame: doneFrame)
            }

            // Clear: on Done's row and centre line, at the left, inset like the text-editing Cancel button (the safe
            // inset and a reserved top-left corner, plus 16).
            let clearSize = self.clearButton.sizeThatFits(CGSize(width: size.width / 3.0, height: headerHeight))
            let clearWidth = max(headerHeight, ceil(clearSize.width))
            let clearX = layout.safeInsets.left + (layout.reservedCorners.topLeft?.width ?? 0.0) + 16.0
            transition.updateFrame(view: self.clearButton, frame: CGRect(x: clearX, y: floor(doneFrame.midY - headerHeight / 2.0), width: clearWidth, height: headerHeight))

            // The three lines, centred between the top row and the keyboard.
            let top = doneFrame.maxY + 8.0
            let bottom = size.height - max(layout.inputHeight ?? 0.0, layout.safeInsets.bottom) - 8.0
            let sideInset = max(layout.safeInsets.left, layout.safeInsets.right) + 24.0
            let contentWidth = max(1.0, size.width - sideInset * 2.0)
            let lineHeight = CaptionsNeighbourLineView.height
            let spacing: CGFloat = 4.0
            let availableFieldHeight = max(44.0, bottom - top - (lineHeight + spacing) * 2.0)
            let fieldHeight = min(availableFieldHeight, self.field.height(width: contentWidth))
            self.field.textView.isScrollEnabled = fieldHeight < self.field.height(width: contentWidth)
            let stackHeight = lineHeight * 2.0 + spacing * 2.0 + fieldHeight
            let stackY = max(top, floor(top + (bottom - top - stackHeight) / 2.0))

            // Through `transition`, so the stack moves with the keyboard.
            transition.updateFrame(view: self.contentView, frame: CGRect(x: sideInset, y: stackY, width: contentWidth, height: stackHeight))
            transition.updateFrame(view: self.previousLine, frame: CGRect(x: 0.0, y: 0.0, width: contentWidth, height: lineHeight))
            transition.updateFrame(view: self.field, frame: CGRect(x: 0.0, y: lineHeight + spacing, width: contentWidth, height: fieldHeight))
            transition.updateFrame(view: self.nextLine, frame: CGRect(x: 0.0, y: lineHeight + spacing * 2.0 + fieldHeight, width: contentWidth, height: lineHeight))
        }
    }

    fileprivate let context: AccountContext
    private let initialWords: [CaptionWord]
    private let style: CaptionsStyle
    private let width: CGFloat
    private let trimRange: Range<Double>?
    private let time: Double
    fileprivate let seek: (Double) -> Void
    /// The story editor's text-editing Done button frame in window coordinates.
    fileprivate let doneButtonFrame: () -> CGRect?
    private let completion: ([CaptionWord]) -> Void
    private var didComplete = false

    private var node: Node {
        return self.displayNode as! Node
    }

    /// `words`, `style` and `width` as the captions object lays them out (`DrawingCaptionsEntityView`), so the phrases
    /// here are the canvas' phrases; only phrases with a word inside `trimRange` are listed; `time` picks the phrase to start on; `seek` moves the paused video (asset time).
    init(context: AccountContext, words: [CaptionWord], style: CaptionsStyle, width: CGFloat, trimRange: Range<Double>?, time: Double, seek: @escaping (Double) -> Void, doneButtonFrame: @escaping () -> CGRect?, completion: @escaping ([CaptionWord]) -> Void) {
        self.context = context
        self.initialWords = words
        self.style = style
        self.width = width
        self.trimRange = trimRange
        self.time = time
        self.seek = seek
        self.doneButtonFrame = doneButtonFrame
        self.completion = completion

        super.init(navigationBarPresentationData: nil)

        self.supportedOrientations = ViewControllerSupportedOrientations(regularSize: .all, compactSize: .portrait)
        self.statusBar.statusBarStyle = .Ignore
    }

    required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadDisplayNode() {
        self.displayNode = Node(controller: self, words: self.initialWords, style: self.style, width: self.width, trimRange: self.trimRange, time: self.time)

        super.displayNodeDidLoad()
    }

    private var didAnimateIn = false

    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)

        self.node.containerLayoutUpdated(layout: layout, transition: transition)
        if !self.didAnimateIn {
            self.didAnimateIn = true
            self.node.animateIn()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        if !self.didComplete {
            self.node.activateInput()
        }
    }

    /// Hands back the edited words: the words as given when nothing changed, `[]` when every phrase was removed.
    fileprivate func complete() {
        guard !self.didComplete else {
            return
        }
        self.didComplete = true
        let words = self.node.hasChanges ? self.node.words : self.initialWords
        self.view.endEditing(true)
        self.completion(words)
        self.node.animateOut(completion: { [weak self] in
            self?.dismiss()
        })
    }
}
