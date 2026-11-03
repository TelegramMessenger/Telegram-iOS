import Foundation
import UIKit
import Display
import ComponentFlow
import SwiftSignalKit
import TelegramCore
import TelegramUIPreferences
import ViewControllerComponent
import SheetComponent
import AccountContext
import ChatCompanion

/// The sheet's content: the duck, large and alive, over a Boy / Girl switch and rows of figures and hairstyles.
/// Every choice applies at once and is stored for all chats.
private final class CompanionSettingsContentComponent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let context: AccountContext
    let catalog: CompanionLookCatalog
    let initialLook: CompanionLook
    let hero: ChatCompanionView
    let dismiss: () -> Void

    init(context: AccountContext, catalog: CompanionLookCatalog, initialLook: CompanionLook, hero: ChatCompanionView, dismiss: @escaping () -> Void) {
        self.context = context
        self.catalog = catalog
        self.initialLook = initialLook
        self.hero = hero
        self.dismiss = dismiss
    }

    static func ==(lhs: CompanionSettingsContentComponent, rhs: CompanionSettingsContentComponent) -> Bool {
        return lhs.initialLook == rhs.initialLook && lhs.hero === rhs.hero
    }

    final class View: UIView {
        static let heroWidthFraction: CGFloat = 0.55

        private let titleLabel = UILabel()
        private let closeButton = UIButton(type: .system)
        private let genderControl = UISegmentedControl(items: ["Boy", "Girl"])
        private let figureLabel = UILabel()
        private let hairLabel = UILabel()
        private let figureRow = CompanionOptionRowView()
        private let hairRow = CompanionOptionRowView()

        private var component: CompanionSettingsContentComponent?
        private var look: CompanionLook?
        private var lastSize: CGSize?

        override init(frame: CGRect) {
            super.init(frame: frame)
            self.titleLabel.text = "Utyan"
            self.titleLabel.font = UIFont.systemFont(ofSize: 17.0, weight: .semibold)
            self.titleLabel.textAlignment = .center
            self.closeButton.setImage(UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13.0, weight: .bold)), for: .normal)
            self.closeButton.layer.cornerRadius = 15.0
            self.closeButton.addTarget(self, action: #selector(self.closePressed), for: .touchUpInside)
            self.genderControl.addTarget(self, action: #selector(self.genderChanged), for: .valueChanged)
            for (label, text) in [(self.figureLabel, "FIGURE"), (self.hairLabel, "HAIRSTYLE")] {
                label.text = text
                label.font = UIFont.systemFont(ofSize: 13.0, weight: .regular)
            }
            self.figureRow.selected = { [weak self] id in
                guard let self, let look = self.look else { return }
                self.choose(CompanionLook(figure: id, hair: look.hair))
            }
            self.hairRow.selected = { [weak self] id in
                guard let self, let look = self.look else { return }
                self.choose(CompanionLook(figure: look.figure, hair: id))
            }
            for view in [self.titleLabel, self.closeButton, self.genderControl, self.figureLabel, self.figureRow, self.hairLabel, self.hairRow] as [UIView] {
                self.addSubview(view)
            }
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        @objc private func closePressed() {
            self.component?.dismiss()
        }

        @objc private func genderChanged() {
            guard let component = self.component else { return }
            let gender: CompanionGender = self.genderControl.selectedSegmentIndex == 0 ? .boy : .girl
            self.choose(component.catalog.look(selectingGender: gender))
        }

        private func choose(_ requested: CompanionLook) {
            guard let component = self.component else { return }
            let look = component.catalog.resolve(figure: requested.figure, hair: requested.hair)
            guard look != self.look else { return }
            self.look = look
            component.hero.setLook(look)
            component.hero.handle(.lookChanged)
            let _ = updateCompanionSettingsInteractively(accountManager: component.context.sharedContext.accountManager, { _ in
                return CompanionSettings(figure: look.figure, hair: look.hair)
            }).startStandalone()
            if let size = self.lastSize {
                self.layout(size: size)
            }
        }

        func update(component: CompanionSettingsContentComponent, availableSize: CGSize, environment: Environment<ViewControllerComponentContainer.Environment>) -> CGSize {
            let environment = environment[ViewControllerComponentContainer.Environment.self].value
            let theme = environment.theme
            if self.component == nil {
                self.look = component.catalog.resolve(figure: component.initialLook.figure, hair: component.initialLook.hair)
            }
            self.component = component
            if component.hero.superview !== self {
                self.addSubview(component.hero)
            }
            self.titleLabel.textColor = theme.list.itemPrimaryTextColor
            self.closeButton.tintColor = theme.list.itemSecondaryTextColor
            self.closeButton.backgroundColor = theme.list.itemPrimaryTextColor.withAlphaComponent(0.08)
            self.figureLabel.textColor = theme.list.freeTextColor
            self.hairLabel.textColor = theme.list.freeTextColor
            self.cardColor = theme.list.itemBlocksBackgroundColor
            self.textColor = theme.list.itemPrimaryTextColor
            self.accentColor = theme.list.itemAccentColor
            let height = self.layout(size: CGSize(width: availableSize.width, height: 0.0), bottomInset: environment.safeInsets.bottom)
            return CGSize(width: availableSize.width, height: height)
        }

        private var cardColor: UIColor = .white
        private var textColor: UIColor = .black
        private var accentColor: UIColor = .systemBlue
        private var bottomInset: CGFloat = 0.0

        /// The hero's frame for a given width: a square of `heroWidthFraction` of it, under the title.
        static func heroFrame(width: CGFloat) -> CGRect {
            let side = floor(width * View.heroWidthFraction)
            return CGRect(x: floor((width - side) / 2.0), y: 56.0, width: side, height: side)
        }

        @discardableResult
        private func layout(size: CGSize, bottomInset: CGFloat? = nil) -> CGFloat {
            guard let component = self.component, let look = self.look else { return 0.0 }
            if let bottomInset {
                self.bottomInset = bottomInset
            }
            self.lastSize = size
            let width = size.width
            let sideInset: CGFloat = 16.0
            self.titleLabel.frame = CGRect(x: 60.0, y: 16.0, width: width - 120.0, height: 24.0)
            self.closeButton.frame = CGRect(x: width - sideInset - 30.0, y: 13.0, width: 30.0, height: 30.0)
            let heroFrame = View.heroFrame(width: width)
            if !component.hero.isFlying {
                component.hero.frame = heroFrame
            }
            var y = heroFrame.maxY + 12.0
            let gender = component.catalog.gender(of: look)
            self.genderControl.selectedSegmentIndex = gender == .boy ? 0 : 1
            self.genderControl.frame = CGRect(x: sideInset, y: y, width: width - sideInset * 2.0, height: 32.0)
            y += 32.0 + 18.0
            self.figureLabel.frame = CGRect(x: sideInset + 4.0, y: y, width: width - sideInset * 2.0, height: 18.0)
            y += 18.0 + 6.0
            self.figureRow.frame = CGRect(x: 0.0, y: y, width: width, height: CompanionOptionRowView.cardSize.height)
            self.figureRow.update(options: component.catalog.figures(for: gender), selectedId: look.figure, textColor: self.textColor, cardColor: self.cardColor, accentColor: self.accentColor, width: width, sideInset: sideInset)
            y += CompanionOptionRowView.cardSize.height + 14.0
            self.hairLabel.frame = CGRect(x: sideInset + 4.0, y: y, width: width - sideInset * 2.0, height: 18.0)
            y += 18.0 + 6.0
            self.hairRow.frame = CGRect(x: 0.0, y: y, width: width, height: CompanionOptionRowView.cardSize.height)
            self.hairRow.update(options: component.catalog.hairs(for: gender), selectedId: look.hair, textColor: self.textColor, cardColor: self.cardColor, accentColor: self.accentColor, width: width, sideInset: sideInset)
            y += CompanionOptionRowView.cardSize.height
            return y + max(self.bottomInset, 16.0) + 8.0
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<ViewControllerComponentContainer.Environment>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, environment: environment)
    }
}

private final class CompanionSettingsScreenComponent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let context: AccountContext
    let catalog: CompanionLookCatalog
    let initialLook: CompanionLook
    let hero: ChatCompanionView

    init(context: AccountContext, catalog: CompanionLookCatalog, initialLook: CompanionLook, hero: ChatCompanionView) {
        self.context = context
        self.catalog = catalog
        self.initialLook = initialLook
        self.hero = hero
    }

    static func ==(lhs: CompanionSettingsScreenComponent, rhs: CompanionSettingsScreenComponent) -> Bool {
        return lhs.initialLook == rhs.initialLook && lhs.hero === rhs.hero
    }

    final class View: UIView {
        private let sheet = ComponentView<(ViewControllerComponentContainer.Environment, SheetComponentEnvironment)>()
        let sheetAnimateOut = ActionSlot<Action<Void>>()
        private var environment: ViewControllerComponentContainer.Environment?

        func update(component: CompanionSettingsScreenComponent, availableSize: CGSize, environment: Environment<ViewControllerComponentContainer.Environment>, transition: ComponentTransition) -> CGSize {
            let environment = environment[ViewControllerComponentContainer.Environment.self].value
            self.environment = environment
            let dismiss: () -> Void = { [weak self] in
                guard let self, let environment = self.environment else { return }
                self.sheetAnimateOut.invoke(Action { _ in
                    environment.controller()?.dismiss(completion: nil)
                })
            }
            let sheetEnvironment = SheetComponentEnvironment(
                metrics: environment.metrics,
                deviceMetrics: environment.deviceMetrics,
                isDisplaying: environment.isVisible,
                isCentered: environment.presentsFloatingPanels,
                hasInputHeight: !environment.inputHeight.isZero,
                regularMetricsSize: CGSize(width: 430.0, height: 900.0),
                dismiss: { _ in dismiss() }
            )
            let _ = self.sheet.update(
                transition: transition,
                component: AnyComponent(SheetComponent(
                    content: AnyComponent(CompanionSettingsContentComponent(context: component.context, catalog: component.catalog, initialLook: component.initialLook, hero: component.hero, dismiss: dismiss)),
                    style: .glass,
                    backgroundColor: .color(environment.theme.actionSheet.opaqueItemBackgroundColor),
                    animateOut: self.sheetAnimateOut
                )),
                environment: {
                    environment
                    sheetEnvironment
                },
                containerSize: availableSize
            )
            if let sheetView = self.sheet.view {
                if sheetView.superview == nil {
                    self.addSubview(sheetView)
                }
                transition.setFrame(view: sheetView, frame: CGRect(origin: CGPoint(), size: availableSize))
            }
            return availableSize
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<ViewControllerComponentContainer.Environment>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, environment: environment, transition: transition)
    }
}

/// Utyan's look screen: a sheet with the duck at the top, large and alive, and the figures and hairstyles below.
public final class CompanionSettingsScreen: ViewControllerComponentContainer {
    /// The duck the sheet shows; it renders while the sheet is on screen.
    public let hero: ChatCompanionView

    public init?(context: AccountContext, initialLook: CompanionLook) {
        guard let catalog = CompanionLookCatalog.bundled() else {
            return nil
        }
        let hero = ChatCompanionView(frame: CGRect(), mode: .showcase, look: initialLook)
        self.hero = hero
        super.init(context: context, component: CompanionSettingsScreenComponent(context: context, catalog: catalog, initialLook: initialLook, hero: hero), navigationBarAppearance: .none)
        self.statusBar.statusBarStyle = .Ignore
        self.navigationPresentation = .flatModal
        self.blocksBackgroundWhenInOverlay = true
    }

    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override public func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        self.hero.setIsVisible(true)
    }

    override public func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        self.hero.setIsVisible(false)
    }
}
