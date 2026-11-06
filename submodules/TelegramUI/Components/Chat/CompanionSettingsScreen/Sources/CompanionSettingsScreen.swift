import Foundation
import UIKit
import Display
import ComponentFlow
import SwiftSignalKit
import TelegramCore
import TelegramUIPreferences
import ViewControllerComponent
import SheetComponent
import BundleIconComponent
import GlassBarButtonComponent
import AccountContext
import ChatCompanion

/// The sheet's content: the duck, large and alive, over a Boy / Girl switch and rows of figures and hairstyles.
/// Every choice applies at once and is stored for all chats.
private final class CompanionSettingsContentComponent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let context: AccountContext
    let catalog: CompanionLookCatalog
    let initialLook: CompanionLook
    let lookKey: String
    let hero: ChatCompanionView
    let dismiss: () -> Void
    let heroPlaced: () -> Void

    init(context: AccountContext, catalog: CompanionLookCatalog, initialLook: CompanionLook, lookKey: String, hero: ChatCompanionView, dismiss: @escaping () -> Void, heroPlaced: @escaping () -> Void) {
        self.context = context
        self.catalog = catalog
        self.initialLook = initialLook
        self.lookKey = lookKey
        self.hero = hero
        self.dismiss = dismiss
        self.heroPlaced = heroPlaced
    }

    static func ==(lhs: CompanionSettingsContentComponent, rhs: CompanionSettingsContentComponent) -> Bool {
        return lhs.initialLook == rhs.initialLook && lhs.hero === rhs.hero
    }

    final class View: UIView {
        static let heroWidthFraction: CGFloat = 0.44

        private let closeButton = ComponentView<Empty>()
        private let genderControl = UISegmentedControl(items: ["👦", "👧"])
        private let figureLabel = UILabel()
        private let hairLabel = UILabel()
        private let figureRow = CompanionOptionRowView()
        private let hairRow = CompanionOptionRowView()

        private var component: CompanionSettingsContentComponent?
        private var look: CompanionLook?
        private var lastSize: CGSize?
        private let haptic = HapticFeedback()

        override init(frame: CGRect) {
            super.init(frame: frame)
            self.genderControl.addTarget(self, action: #selector(self.genderChanged), for: .valueChanged)
            self.genderControl.setTitleTextAttributes([.font: UIFont.systemFont(ofSize: 20.0)], for: .normal)
            self.genderControl.accessibilityLabel = "Boy or girl"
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
            for view in [self.genderControl, self.figureLabel, self.figureRow, self.hairLabel, self.hairRow] as [UIView] {
                self.addSubview(view)
            }
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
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
            // A pick (an option or the gender) clicks lightly.
            self.haptic.tap()
            component.hero.setLook(look, animated: true)
            component.hero.handle(.lookChanged)
            let key = component.lookKey
            let _ = updateCompanionSettingsInteractively(accountManager: component.context.sharedContext.accountManager, { settings in
                return settings.withLook(CompanionSettings.Look(figure: look.figure, hair: look.hair), for: key)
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
            let closeSize = self.closeButton.update(
                transition: .immediate,
                component: AnyComponent(GlassBarButtonComponent(
                    size: CGSize(width: 44.0, height: 44.0),
                    backgroundColor: nil,
                    isDark: theme.overallDarkAppearance,
                    state: .glass,
                    component: AnyComponentWithIdentity(id: "close", component: AnyComponent(BundleIconComponent(
                        name: "Navigation/Close",
                        tintColor: theme.chat.inputPanel.panelControlColor
                    ))),
                    action: { [weak self] _ in
                        self?.component?.dismiss()
                    }
                )),
                environment: {},
                containerSize: CGSize(width: 44.0, height: 44.0)
            )
            if let closeView = self.closeButton.view {
                if closeView.superview == nil {
                    self.addSubview(closeView)
                }
                closeView.frame = CGRect(origin: CGPoint(x: 16.0, y: 16.0), size: closeSize)
            }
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

        /// The hero's frame for a given width: a square of `heroWidthFraction` of it, at the top. The character
        /// stands left of its frame's centre (about 0.14 of the frame), so the frame moves right to center it.
        static func heroFrame(width: CGFloat) -> CGRect {
            let side = floor(width * View.heroWidthFraction)
            return CGRect(x: floor((width - side) / 2.0 + side * 0.14), y: 91.0, width: side, height: side)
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
            let heroFrame = View.heroFrame(width: width)
            if !component.hero.isFlying {
                component.hero.frame = heroFrame
                component.heroPlaced()
            }
            var y = heroFrame.maxY + 83.0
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
    let lookKey: String
    let hero: ChatCompanionView
    let heroPlaced: () -> Void
    let willDismiss: () -> Void

    init(context: AccountContext, catalog: CompanionLookCatalog, initialLook: CompanionLook, lookKey: String, hero: ChatCompanionView, heroPlaced: @escaping () -> Void, willDismiss: @escaping () -> Void) {
        self.context = context
        self.catalog = catalog
        self.initialLook = initialLook
        self.lookKey = lookKey
        self.hero = hero
        self.heroPlaced = heroPlaced
        self.willDismiss = willDismiss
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
            let willDismiss = component.willDismiss
            let dismiss: () -> Void = { [weak self] in
                guard let self, let environment = self.environment else { return }
                willDismiss()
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
                    content: AnyComponent(CompanionSettingsContentComponent(context: component.context, catalog: component.catalog, initialLook: component.initialLook, lookKey: component.lookKey, hero: component.hero, dismiss: dismiss, heroPlaced: component.heroPlaced)),
                    style: .glass,
                    backgroundColor: .color(environment.theme.actionSheet.opaqueItemBackgroundColor),
                    animateOut: self.sheetAnimateOut,
                    willDismiss: willDismiss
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
///
/// Opened from a chat's duck, it borrows that duck's character: the duck flies from its corner to the top of the sheet
/// as the sheet slides up, and back to its corner, in its new look, as the sheet goes. One duck is on screen at a time.
public final class CompanionSettingsScreen: ViewControllerComponentContainer {
    /// The duck the sheet shows.
    public let hero: ChatCompanionView
    private weak var source: ChatCompanionView?
    private var flightState: FlightState = .waiting

    private enum FlightState {
        case waiting
        case flyingIn
        case shown
        case flyingOut
    }

    /// `lookKey` names the chat whose look the screen changes (`CompanionSettings.key(accountPeerId:peerId:)`).
    public init?(context: AccountContext, initialLook: CompanionLook, lookKey: String, source: ChatCompanionView) {
        guard let catalog = CompanionLookCatalog.bundled() else {
            return nil
        }
        let hero = ChatCompanionView(frame: CGRect(), mode: .showcase, look: initialLook)
        self.hero = hero
        self.source = source
        var heroPlaced: (() -> Void)?
        var willDismiss: (() -> Void)?
        super.init(context: context, component: CompanionSettingsScreenComponent(context: context, catalog: catalog, initialLook: initialLook, lookKey: lookKey, hero: hero, heroPlaced: { heroPlaced?() }, willDismiss: { willDismiss?() }), navigationBarAppearance: .none)
        self.statusBar.statusBarStyle = .Ignore
        self.navigationPresentation = .flatModal
        self.blocksBackgroundWhenInOverlay = true
        heroPlaced = { [weak self] in
            DispatchQueue.main.async {
                self?.flyIn()
            }
        }
        willDismiss = { [weak self] in
            self?.flyOut()
        }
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
        // A dismissal the sheet did not announce (the controller removed) still returns the duck; a flight back
        // returns it when it lands (the sheet's own slide is shorter), and the hero draws until then.
        if case .flyingOut = self.flightState {
            return
        }
        self.returnCharacter()
        self.hero.setIsVisible(false)
    }

    /// The sheet slides up over 0.4s on a spring; the duck flies from the chat to its place on the sheet with it.
    private func flyIn() {
        guard case .waiting = self.flightState, let window = self.view.window, let source = self.source, let host = self.hero.superview else {
            return
        }
        self.flightState = .flyingIn
        let target = self.hero.convert(self.hero.bounds, to: window)
        let start = source.convert(source.bounds, to: window)
        source.lendCharacter(to: self.hero)
        source.isHidden = true
        source.releaseLastFrame()
        self.hero.isFlying = true
        window.addSubview(self.hero)
        self.hero.frame = target
        let transition = ContainedViewLayoutTransition.animated(duration: 0.4, curve: .spring)
        transition.animatePositionAdditive(layer: self.hero.layer, offset: CGPoint(x: start.midX - target.midX, y: start.midY - target.midY), to: CGPoint(), completion: { [weak self] _ in
            guard let self, case .flyingIn = self.flightState else { return }
            self.flightState = .shown
            self.hero.isFlying = false
            host.addSubview(self.hero)
            self.hero.frame = host.convert(target, from: window)
        })
        transition.animateTransformScale(view: self.hero, from: start.width / max(target.width, 1.0))
    }

    /// The duck flies back to its corner as the sheet goes, then the chat's duck takes the character back.
    private func flyOut() {
        switch self.flightState {
        case .shown, .flyingIn:
            break
        default:
            return
        }
        guard let window = self.view.window, let source = self.source else {
            self.returnCharacter()
            return
        }
        self.flightState = .flyingOut
        // The chat's duck moves for the new figure's width first, so the flight lands where it will stand.
        source.adoptWidth(of: self.hero)
        let start = (self.hero.layer.presentation()?.frame).flatMap { self.hero.superview?.convert($0, to: window) } ?? self.hero.convert(self.hero.bounds, to: window)
        let target = source.convert(source.bounds, to: window)
        self.hero.layer.removeAllAnimations()
        self.hero.isFlying = true
        window.addSubview(self.hero)
        self.hero.transform = .identity
        self.hero.frame = start
        let scale = target.width / max(start.width, 1.0)
        UIView.animate(withDuration: 0.3, delay: 0.0, options: [.curveEaseInOut], animations: {
            self.hero.center = CGPoint(x: target.midX, y: target.midY)
            self.hero.transform = CGAffineTransform(scaleX: scale, y: scale)
        }, completion: { _ in
            // Held strongly: the controller is gone by the time the duck lands.
            self.returnCharacter()
        })
    }

    private func returnCharacter() {
        guard let source = self.source else { return }
        switch self.flightState {
        case .waiting:
            return
        default:
            break
        }
        self.flightState = .waiting
        // The chat's duck draws its first frame a frame or two after it takes the character back; the hero goes on
        // drawing it, still, over the chat's duck until then, so the duck never blinks out as it lands.
        let hero = self.hero
        source.takeCharacterBack(from: hero)
        source.isHidden = false
        self.source = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + ChatCompanionView.handOffOverlap) {
            hero.removeFromSuperview()
            hero.releaseLastFrame()
        }
    }
}
