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

/// The captions' word correction: the words one per line over the dimmed, paused editor. Tapping a word turns it into
/// a text field above the keyboard; Return or a tap outside applies the correction (an empty word is removed). The
/// checkmark button (the story editor's text-editing Done, at the same place) hands the words back.
final class CaptionsEditScreen: ViewController {
    private final class Node: ASDisplayNode, UITextFieldDelegate {
        private weak var controller: CaptionsEditScreen?
        private let presentationData: PresentationData

        private(set) var words: [CaptionWord]

        private let dimView = UIView()
        private let titleLabel = UILabel()
        private let doneButton = ComponentView<Empty>()
        private let scrollView = UIScrollView()
        private var wordLabels: [UILabel] = []

        private var editingIndex: Int?
        private var editingField: UITextField?
        private var savedContentOffset: CGPoint = .zero

        private var validLayout: ContainerViewLayout?

        private static let wordFont = UIFont.boldSystemFont(ofSize: 28.0)
        private static let wordSpacing: CGFloat = 10.0

        init(controller: CaptionsEditScreen, words: [CaptionWord]) {
            self.controller = controller
            self.presentationData = controller.context.sharedContext.currentPresentationData.with { $0 }
            self.words = words

            super.init()
        }

        override func didLoad() {
            super.didLoad()

            self.view.backgroundColor = .clear

            self.dimView.backgroundColor = UIColor(white: 0.0, alpha: 0.75)
            self.view.addSubview(self.dimView)

            self.scrollView.alwaysBounceVertical = true
            self.scrollView.showsVerticalScrollIndicator = false
            self.scrollView.contentInsetAdjustmentBehavior = .never
            self.scrollView.keyboardDismissMode = .none
            self.view.addSubview(self.scrollView)

            self.titleLabel.text = self.presentationData.strings.Story_Editor_Captions_EditHint
            self.titleLabel.font = UIFont.systemFont(ofSize: 17.0, weight: .semibold)
            self.titleLabel.textColor = .white
            self.titleLabel.textAlignment = .center
            self.view.addSubview(self.titleLabel)


            self.scrollView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.listTapped(_:))))
            self.dimView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.outsideTapped)))

            self.rebuildLabels()
        }

        private func rebuildLabels() {
            for label in self.wordLabels {
                label.removeFromSuperview()
            }
            self.wordLabels = self.words.map { word in
                let label = UILabel()
                label.text = word.text
                label.font = Node.wordFont
                label.textColor = .white
                label.textAlignment = .center
                label.numberOfLines = 0
                label.isAccessibilityElement = true
                label.accessibilityTraits = .button
                self.scrollView.addSubview(label)
                return label
            }
        }

        func animateIn() {
            self.view.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
        }

        func animateOut(completion: @escaping () -> Void) {
            self.view.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { _ in
                completion()
            })
        }

        private func donePressed() {
            self.commitEditing()
            self.controller?.complete(words: self.words)
        }

        @objc private func listTapped(_ gestureRecognizer: UITapGestureRecognizer) {
            guard self.editingIndex == nil else {
                self.commitEditing()
                return
            }
            let location = gestureRecognizer.location(in: self.scrollView)
            for (index, label) in self.wordLabels.enumerated() {
                let row = CGRect(x: 0.0, y: label.frame.minY - Node.wordSpacing / 2.0, width: self.scrollView.bounds.width, height: label.frame.height + Node.wordSpacing)
                if row.contains(location) {
                    self.beginEditing(index: index)
                    return
                }
            }
        }

        @objc private func outsideTapped() {
            self.commitEditing()
        }

        private func beginEditing(index: Int) {
            guard index < self.wordLabels.count else {
                return
            }
            let label = self.wordLabels[index]
            self.editingIndex = index
            self.savedContentOffset = self.scrollView.contentOffset
            self.scrollView.isScrollEnabled = false

            for (i, other) in self.wordLabels.enumerated() where i != index {
                UIView.animate(withDuration: 0.2, animations: {
                    other.alpha = 0.0
                })
            }

            let field = UITextField()
            field.font = Node.wordFont
            field.textColor = .white
            field.tintColor = .white
            field.textAlignment = .center
            field.text = label.text
            field.returnKeyType = .done
            field.autocorrectionType = .no
            field.keyboardAppearance = .dark
            field.delegate = self
            field.frame = label.convert(label.bounds, to: self.view).insetBy(dx: -16.0, dy: 0.0)
            self.view.addSubview(field)
            self.editingField = field
            label.alpha = 0.0

            field.becomeFirstResponder()
            self.layoutEditingField(animated: true)
        }

        /// Centres the field in the area above the keyboard.
        private func layoutEditingField(animated: Bool) {
            guard let field = self.editingField, let layout = self.validLayout else {
                return
            }
            let top = self.titleLabel.frame.maxY
            let bottom = layout.size.height - (layout.inputHeight ?? 0.0)
            let height = max(44.0, Node.wordFont.lineHeight + 12.0)
            let frame = CGRect(x: 16.0, y: floor(top + (bottom - top - height) / 2.0), width: layout.size.width - 32.0, height: height)
            if animated {
                UIView.animate(withDuration: 0.25, delay: 0.0, options: [.curveEaseInOut], animations: {
                    field.frame = frame
                })
            } else {
                field.frame = frame
            }
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            self.commitEditing()
            return false
        }

        private func commitEditing() {
            guard let index = self.editingIndex, let field = self.editingField else {
                return
            }
            self.editingIndex = nil
            self.editingField = nil

            self.words = captionsApplyingCorrection(self.words, at: index, text: field.text ?? "")

            field.delegate = nil
            field.resignFirstResponder()
            field.removeFromSuperview()

            self.rebuildLabels()
            self.scrollView.isScrollEnabled = true
            if let layout = self.validLayout {
                self.containerLayoutUpdated(layout: layout, transition: .immediate)
            }
            let maxOffsetY = max(0.0, self.scrollView.contentSize.height - self.scrollView.bounds.height)
            self.scrollView.contentOffset = CGPoint(x: 0.0, y: min(self.savedContentOffset.y, maxOffsetY))
            for label in self.wordLabels {
                label.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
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
                doneView.frame = doneFrame
            }
            // The title is centred on the screen and on the button's centre line, clear of the button on both sides.
            let titleInset = size.width - doneFrame.minX + 8.0
            let titleHeight = ceil(self.titleLabel.font.lineHeight)
            self.titleLabel.frame = CGRect(x: titleInset, y: floor(doneFrame.midY - titleHeight / 2.0), width: max(0.0, size.width - titleInset * 2.0), height: titleHeight)

            let listTop = doneFrame.maxY + 8.0
            let bottomInset = max(layout.safeInsets.bottom, layout.intrinsicInsets.bottom) + 16.0
            self.scrollView.frame = CGRect(x: 0.0, y: listTop, width: size.width, height: max(0.0, size.height - listTop))

            let width = size.width - layout.safeInsets.left - layout.safeInsets.right - 32.0
            var y: CGFloat = 16.0
            var heights: [CGFloat] = []
            for label in self.wordLabels {
                let labelSize = label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
                heights.append(ceil(labelSize.height))
            }
            let contentHeight = heights.reduce(0.0, +) + CGFloat(max(0, heights.count - 1)) * Node.wordSpacing + 32.0
            let visibleHeight = self.scrollView.frame.height - bottomInset
            if contentHeight < visibleHeight {
                y += floor((visibleHeight - contentHeight) / 2.0)
            }
            for (label, height) in zip(self.wordLabels, heights) {
                label.frame = CGRect(x: floor((size.width - width) / 2.0), y: y, width: width, height: height)
                y += height + Node.wordSpacing
            }
            self.scrollView.contentSize = CGSize(width: size.width, height: y - Node.wordSpacing + 16.0 + bottomInset)

            self.layoutEditingField(animated: transition.isAnimated)
        }
    }

    fileprivate let context: AccountContext
    private let initialWords: [CaptionWord]
    /// The story editor's text-editing Done button frame in window coordinates.
    fileprivate let doneButtonFrame: () -> CGRect?
    private let completion: ([CaptionWord]) -> Void
    private var didComplete = false

    private var node: Node {
        return self.displayNode as! Node
    }

    init(context: AccountContext, words: [CaptionWord], doneButtonFrame: @escaping () -> CGRect?, completion: @escaping ([CaptionWord]) -> Void) {
        self.context = context
        self.initialWords = words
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
        self.displayNode = Node(controller: self, words: self.initialWords)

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

    fileprivate func complete(words: [CaptionWord]) {
        guard !self.didComplete else {
            return
        }
        self.didComplete = true
        self.view.endEditing(true)
        self.completion(words)
        self.node.animateOut(completion: { [weak self] in
            self?.dismiss()
        })
    }
}
