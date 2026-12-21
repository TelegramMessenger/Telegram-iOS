import Foundation
import UIKit
import ComponentFlow

/// Lays its content out at the content's own size but reports at most `height`, so a stack sizes its row by the
/// other items: the content is centred vertically and may overflow the reported frame (a table row's trailing icon
/// that must not make the row taller than its text).
final class HeightNeutralComponent: Component {
    let content: AnyComponent<Empty>
    let height: CGFloat

    init(content: AnyComponent<Empty>, height: CGFloat) {
        self.content = content
        self.height = height
    }

    static func ==(lhs: HeightNeutralComponent, rhs: HeightNeutralComponent) -> Bool {
        return lhs.content == rhs.content && lhs.height == rhs.height
    }

    final class View: UIView {
        private let content = ComponentView<Empty>()

        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            // Taps on the overflowing part still reach the content.
            if let contentView = self.content.view, contentView.frame.contains(point) {
                return true
            }
            return super.point(inside: point, with: event)
        }

        func update(component: HeightNeutralComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            let contentSize = self.content.update(
                transition: transition,
                component: component.content,
                environment: {},
                containerSize: availableSize
            )
            let size = CGSize(width: contentSize.width, height: min(contentSize.height, component.height))
            if let contentView = self.content.view {
                if contentView.superview == nil {
                    self.addSubview(contentView)
                }
                transition.setFrame(view: contentView, frame: CGRect(origin: CGPoint(x: 0.0, y: floor((size.height - contentSize.height) * 0.5)), size: contentSize))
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
