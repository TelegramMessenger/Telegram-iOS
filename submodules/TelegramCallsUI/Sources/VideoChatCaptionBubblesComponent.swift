import Foundation
import UIKit
import Display
import ComponentFlow
import TelegramCore
import AccountContext

/// Live captions as bubbles (spec 2026-12-07, the speech guide's §8.4): one per sentence, in the in-call message rows'
/// look (`MessageItemComponent`: the speaker's avatar, their name in bold, the text, the unsure tail dimmed), stacked
/// with the newest at the bottom. Bubbles come and go as the message rows do (`MessageListComponent`: scale from 0.01
/// and fade), about their bottom-left corner: a new one grows up from the stack's bottom on the same curve that moves the ones
/// above it, so the two never overlap; one that leaves shrinks and fades where it is. Sized to its bubbles.
///
/// A bubble's text is never animated in size: each bubble takes its new size at once, about its bottom edge, and only
/// its position animates (a bubble that gains a line grows upward). Rows are placed from the stack's bottom, in a
/// container pinned there: the screen sets this view's frame at once (its top moves with every new line), so only the
/// rows themselves animate, against a bottom that stays where it is.
final class VideoChatCaptionBubblesComponent: Component {
    struct Bubble: Equatable {
        let id: Int64
        let peer: EnginePeer
        let text: String
        /// The text's last UTF-16 units drawn dimmed: the words the recogniser may still revise.
        let dimmedLength: Int

        init(id: Int64, peer: EnginePeer, text: String, dimmedLength: Int) {
            self.id = id
            self.peer = peer
            self.text = text
            self.dimmedLength = dimmedLength
        }
    }

    static let spacing: CGFloat = 6.0

    /// A bubble's text: the settled words, then the volatile ones (a space between unless the volatile part brings
    /// its own), the volatile part's length to dim.
    static func bubbleText(settled: String, volatile: String) -> (text: String, dimmedLength: Int) {
        let separator = settled.isEmpty || volatile.isEmpty || volatile.hasPrefix(" ") ? "" : " "
        return (settled + separator + volatile, (volatile as NSString).length)
    }

    /// Bubbles oldest to newest, stacked up from the stack's bottom with `spacing` between them: each one's bottom edge
    /// measured from the stack's bottom (the newest at 0, the others above it, negative), and the stack's height.
    static func stack(heights: [CGFloat]) -> (bottoms: [CGFloat], height: CGFloat) {
        var bottoms: [CGFloat] = []
        var y: CGFloat = 0.0
        for height in heights.reversed() {
            bottoms.append(-y)
            y += height + VideoChatCaptionBubblesComponent.spacing
        }
        return (bottoms.reversed(), heights.isEmpty ? 0.0 : y - VideoChatCaptionBubblesComponent.spacing)
    }

    let context: AccountContext
    let bubbles: [Bubble]

    init(context: AccountContext, bubbles: [Bubble]) {
        self.context = context
        self.bubbles = bubbles
    }

    static func ==(lhs: VideoChatCaptionBubblesComponent, rhs: VideoChatCaptionBubblesComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.bubbles != rhs.bubbles {
            return false
        }
        return true
    }

    /// One bubble: `holder` is anchored at its bottom-left corner (the avatar's side: a bubble widened by a word or
    /// grown by a line keeps that corner still); `flipper` turns the message row upright, as the in-call message
    /// list's flipped scroll view does for its rows.
    private final class Row {
        let holder: UIView
        let flipper: UIView
        let content = ComponentView<Empty>()

        init() {
            self.holder = UIView()
            self.holder.layer.anchorPoint = CGPoint(x: 0.0, y: 1.0)
            self.flipper = UIView()
            self.flipper.transform = CGAffineTransform(scaleX: 1.0, y: -1.0)
            self.holder.addSubview(self.flipper)
        }
    }

    final class View: UIView {
        /// Zero height, at this view's bottom edge: rows sit above it, at negative offsets.
        private let container = UIView()
        private var rows: [Int64: Row] = [:]

        override init(frame: CGRect) {
            super.init(frame: frame)
            self.addSubview(self.container)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            // Captions take no touches: what is under them stays tappable.
            return nil
        }

        func update(component: VideoChatCaptionBubblesComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            var measured: [(row: Row, size: CGSize, isNew: Bool)] = []
            for bubble in component.bubbles {
                let isNew = self.rows[bubble.id] == nil
                let row: Row
                if let current = self.rows[bubble.id] {
                    row = current
                } else {
                    row = Row()
                    self.rows[bubble.id] = row
                }
                // Always immediate: the row's text and glass take their new size at once.
                let size = row.content.update(
                    transition: .immediate,
                    component: AnyComponent(MessageItemComponent(
                        context: component.context,
                        icon: .peer(bubble.peer),
                        style: .generic,
                        text: bubble.text,
                        entities: [],
                        availableReactions: nil,
                        openPeer: nil,
                        dimmedSuffixLength: bubble.dimmedLength
                    )),
                    environment: {},
                    containerSize: CGSize(width: availableSize.width, height: 10000.0)
                )
                measured.append((row, size, isNew))
            }

            let stack = VideoChatCaptionBubblesComponent.stack(heights: measured.map(\.size.height))
            self.container.frame = CGRect(x: 0.0, y: stack.height, width: availableSize.width, height: 0.0)

            // Rows slide when a bubble arrives or leaves: the one arriving grows, the one leaving shrinks, on the
            // same curve, so neither overlaps its neighbour. When a bubble only grows (a new line), it takes its
            // height at once, and so do the rows it pushes up: a slide would let it cover the one above for a moment.
            let current = Set(component.bubbles.map(\.id))
            let changesBubbles = measured.contains(where: { $0.isNew }) || self.rows.keys.contains(where: { !current.contains($0) })
            let positionTransition: ComponentTransition = changesBubbles ? transition : .immediate

            for (index, entry) in measured.enumerated() {
                let row = entry.row
                let size = entry.size
                if let contentView = row.content.view, contentView.superview !== row.flipper {
                    row.flipper.addSubview(contentView)
                }
                if row.holder.superview == nil {
                    self.container.addSubview(row.holder)
                }
                let bounds = CGRect(origin: CGPoint(), size: size)
                row.holder.bounds = bounds
                row.flipper.bounds = bounds
                row.flipper.center = CGPoint(x: bounds.midX, y: bounds.midY)
                row.content.view?.frame = bounds

                // A bubble's bottom-left corner, from the stack's bottom: a bubble that grows or arrives pushes the ones
                // above it up.
                let position = CGPoint(x: 0.0, y: stack.bottoms[index])
                if entry.isNew {
                    row.holder.layer.position = position
                    if !transition.animation.isImmediate {
                        transition.animateAlpha(view: row.holder, from: 0.0, to: 1.0)
                        transition.animateScale(view: row.holder, from: 0.01, to: 1.0)
                    }
                } else {
                    positionTransition.setPosition(view: row.holder, position: position)
                }
            }

            for (id, row) in self.rows where !current.contains(id) {
                self.rows[id] = nil
                let holder = row.holder
                if transition.animation.isImmediate {
                    holder.removeFromSuperview()
                } else {
                    // Where it is: its distance from the stack's bottom does not change.
                    transition.setAlpha(view: holder, alpha: 0.0, completion: { [weak holder] _ in
                        holder?.removeFromSuperview()
                    })
                    transition.setScale(view: holder, scale: 0.01)
                }
            }
            return CGSize(width: availableSize.width, height: stack.height)
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}
