import Foundation
import UIKit
import Display
import ComponentFlow
import ViewControllerComponent
import CoreList
import FormLayout

/// The form screen's content view: the page background and the list, inset by the bar, the home indicator or keyboard,
/// and the width cap.
final class FormScreenComponent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let content: FormScreenContent?
    let focusTag: AnyHashable?

    init(content: FormScreenContent?, focusTag: AnyHashable?) {
        self.content = content
        self.focusTag = focusTag
    }

    /// Never equal: every content the screen receives is applied, and the list diffs it.
    static func ==(lhs: FormScreenComponent, rhs: FormScreenComponent) -> Bool {
        return false
    }

    final class View: UIView {
        let listView = FormListView(frame: CGRect())
        private var didTakeFocusTag = false

        override init(frame: CGRect) {
            super.init(frame: frame)
            self.addSubview(self.listView)
        }

        required init?(coder: NSCoder) {
            preconditionFailure()
        }

        func update(component: FormScreenComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
            let environment = environment[EnvironmentType.self].value

            if !self.didTakeFocusTag {
                self.didTakeFocusTag = true
                self.listView.pendingFocusTag = component.focusTag
            }

            let theme = component.content?.presentationData.theme ?? environment.theme
            self.backgroundColor = theme.list.blocksBackgroundColor
            transition.setFrame(view: self.listView, frame: CGRect(origin: CGPoint(), size: availableSize))

            guard let content = component.content else {
                return availableSize
            }

            let sideInsets: UIEdgeInsets
            if let layout = (environment.controller() as? ViewControllerComponentContainer)?.validLayout {
                sideInsets = formListSideInsets(layout: layout)
            } else {
                let margin = formListBaseMargin(width: availableSize.width)
                sideInsets = UIEdgeInsets(top: 0.0, left: margin, bottom: 0.0, right: margin)
            }
            let insets = UIEdgeInsets(top: environment.navigationHeight, left: 0.0, bottom: max(environment.safeInsets.bottom, environment.inputHeight), right: 0.0)

            let listTransition = formListTransition(transition)

            self.listView.update(
                sections: content.sections,
                theme: content.presentationData.theme,
                fontSize: content.presentationData.listsFontSize,
                size: availableSize,
                insets: insets,
                sideInsets: sideInsets,
                transition: listTransition
            )
            return availableSize
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}
