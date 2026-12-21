import Foundation
import UIKit
import Display
import ComponentFlow
import TelegramCore
import AccountContext
import TelegramPresentationData
import ViewControllerComponent
import MultilineTextComponent
import BundleIconComponent
import PeerListItemComponent
import ResizableSheetComponent
import GlassBarButtonComponent

private let iconDiameter: CGFloat = 100.0
// The asset's 48pt canvas pads the mask: at 69pt it spans the mockup's 54pt.
private let iconGlyphSize = CGSize(width: 69.0, height: 69.0)

private func generateJoinAsIcon() -> UIImage? {
    return generateImage(CGSize(width: iconDiameter, height: iconDiameter), rotatedContext: { size, context in
        let bounds = CGRect(origin: CGPoint(), size: size)
        context.clear(bounds)
        context.addEllipse(in: bounds)
        context.clip()

        var locations: [CGFloat] = [0.0, 1.0]
        let colors: NSArray = [UIColor(rgb: 0x72d5fd).cgColor, UIColor(rgb: 0x2a9ef1).cgColor]
        let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: &locations)!
        context.drawLinearGradient(gradient, start: CGPoint(), end: CGPoint(x: 0.0, y: size.height), options: CGGradientDrawingOptions())

        if let glyph = generateJoinAsGlyph() {
            UIGraphicsPushContext(context)
            glyph.draw(in: CGRect(origin: CGPoint(x: floorToScreenPixels((size.width - iconGlyphSize.width) / 2.0), y: floorToScreenPixels((size.height - iconGlyphSize.height) / 2.0)), size: iconGlyphSize))
            UIGraphicsPopContext()
        }
    })
}

/// The mask in white, drawn from the asset's vector at `iconGlyphSize` (the asset preserves its vector data).
private func generateJoinAsGlyph() -> UIImage? {
    guard let image = UIImage(bundleImageName: "Call/Accounts") else {
        return nil
    }
    return generateImage(iconGlyphSize, rotatedContext: { size, context in
        let bounds = CGRect(origin: CGPoint(), size: size)
        context.clear(bounds)
        UIGraphicsPushContext(context)
        image.draw(in: bounds)
        UIGraphicsPopContext()
        context.setBlendMode(.sourceIn)
        context.setFillColor(UIColor.white.cgColor)
        context.fill(bounds)
    })
}

private final class VideoChatJoinAsSheetContent: CombinedComponent {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let context: AccountContext
    let peers: [FoundPeer]
    let icon: UIImage?
    let select: (EnginePeer.Id) -> Void

    init(context: AccountContext, peers: [FoundPeer], icon: UIImage?, select: @escaping (EnginePeer.Id) -> Void) {
        self.context = context
        self.peers = peers
        self.icon = icon
        self.select = select
    }

    static func ==(lhs: VideoChatJoinAsSheetContent, rhs: VideoChatJoinAsSheetContent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.peers != rhs.peers {
            return false
        }
        if lhs.icon !== rhs.icon {
            return false
        }
        return true
    }

    static var body: Body {
        let icon = Child(Image.self)
        let title = Child(MultilineTextComponent.self)
        let text = Child(MultilineTextComponent.self)
        let items = ChildMap(environment: Empty.self, keyedBy: AnyHashable.self)

        return { context in
            let environment = context.environment[EnvironmentType.self].value
            let component = context.component
            let availableSize = context.availableSize
            let theme = environment.theme
            let strings = environment.strings

            let sideInset: CGFloat = 16.0
            let leftInset: CGFloat = 5.0 + environment.safeInsets.left
            let rightInset: CGFloat = environment.safeInsets.right
            let bandCenterX: CGFloat = environment.safeInsets.left + (availableSize.width - environment.safeInsets.left - environment.safeInsets.right) / 2.0
            let textWidth: CGFloat = availableSize.width - environment.safeInsets.left - environment.safeInsets.right - sideInset * 2.0 - 16.0 * 2.0

            var contentHeight: CGFloat = 34.0

            let icon = icon.update(
                component: Image(image: component.icon, size: CGSize(width: iconDiameter, height: iconDiameter)),
                availableSize: CGSize(width: iconDiameter, height: iconDiameter),
                transition: .immediate
            )
            context.add(icon
                .position(CGPoint(x: bandCenterX, y: contentHeight + icon.size.height / 2.0))
            )
            contentHeight += icon.size.height + 18.0

            let title = title.update(
                component: MultilineTextComponent(
                    text: .plain(NSAttributedString(string: strings.VoiceChat_SelectAccount, font: Font.bold(24.0), textColor: theme.list.itemPrimaryTextColor)),
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 0
                ),
                availableSize: CGSize(width: textWidth, height: availableSize.height),
                transition: .immediate
            )
            context.add(title
                .position(CGPoint(x: bandCenterX, y: contentHeight + title.size.height / 2.0))
            )
            contentHeight += title.size.height + 8.0

            var isGroup = false
            for peer in component.peers {
                if case .legacyGroup = peer.peer {
                    isGroup = true
                    break
                } else if case let .channel(channel) = peer.peer, case .group = channel.info {
                    isGroup = true
                    break
                }
            }

            let text = text.update(
                component: MultilineTextComponent(
                    text: .plain(NSAttributedString(string: isGroup ? strings.VoiceChat_DisplayAsInfoGroup : strings.VoiceChat_DisplayAsInfo, font: Font.regular(15.0), textColor: theme.list.itemPrimaryTextColor)),
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 0,
                    lineSpacing: 0.2
                ),
                availableSize: CGSize(width: textWidth, height: availableSize.height),
                transition: .immediate
            )
            context.add(text
                .position(CGPoint(x: bandCenterX, y: contentHeight + text.size.height / 2.0))
            )
            contentHeight += text.size.height + 30.0

            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
            let select = component.select

            var updatedItems: [_UpdatedChildComponent] = []
            for i in 0 ..< component.peers.count {
                let peer = component.peers[i]

                var subtitle: String?
                if peer.peer.id.namespace == Namespaces.Peer.CloudUser {
                    subtitle = strings.VoiceChat_PersonalAccount
                } else if let subscribers = peer.subscribers {
                    if case let .channel(channel) = peer.peer, case .broadcast = channel.info {
                        subtitle = strings.Conversation_StatusSubscribers(subscribers)
                    } else {
                        subtitle = strings.Conversation_StatusMembers(subscribers)
                    }
                }

                updatedItems.append(items[AnyHashable(peer.peer.id)].update(
                    component: AnyComponent(PeerListItemComponent(
                        context: component.context,
                        theme: theme,
                        strings: strings,
                        style: .generic,
                        sideInset: leftInset,
                        title: peer.peer.displayTitle(strings: strings, displayOrder: presentationData.nameDisplayOrder),
                        peer: peer.peer,
                        subtitle: subtitle.flatMap { PeerListItemComponent.Subtitle(text: $0, color: .neutral) },
                        subtitleAccessory: .none,
                        presence: nil,
                        selectionState: .none,
                        hasNext: i != component.peers.count - 1,
                        insets: UIEdgeInsets(top: 3.0, left: 0.0, bottom: 3.0, right: 0.0),
                        action: { peer, _, _ in
                            select(peer.id)
                        }
                    )),
                    availableSize: CGSize(width: availableSize.width - rightInset, height: 100000.0),
                    transition: context.transition
                ))
            }
            for item in updatedItems {
                context.add(item
                    .position(CGPoint(x: item.size.width / 2.0, y: contentHeight + item.size.height / 2.0))
                )
                contentHeight += item.size.height
            }

            contentHeight += max(environment.safeInsets.bottom, 16.0) + 14.0

            return CGSize(width: availableSize.width, height: contentHeight)
        }
    }
}

private final class VideoChatJoinAsSheetComponent: CombinedComponent {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let context: AccountContext
    let peers: [FoundPeer]
    let select: (EnginePeer.Id) -> Void

    init(context: AccountContext, peers: [FoundPeer], select: @escaping (EnginePeer.Id) -> Void) {
        self.context = context
        self.peers = peers
        self.select = select
    }

    static func ==(lhs: VideoChatJoinAsSheetComponent, rhs: VideoChatJoinAsSheetComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.peers != rhs.peers {
            return false
        }
        return true
    }

    final class State: ComponentState {
        let icon: UIImage? = generateJoinAsIcon()
        // Set once the sheet starts closing, however it closes: a row tapped during the close joins nothing.
        var isDismissing = false
    }

    func makeState() -> State {
        return State()
    }

    static var body: Body {
        let sheet = Child(ResizableSheetComponent<EnvironmentType>.self)
        let animateOut = StoredActionSlot(Action<Void>.self)

        return { context in
            let environment = context.environment[EnvironmentType.self]
            let controller = environment.controller
            let component = context.component
            let state = context.state
            let theme = environment.theme

            let dismiss: (Bool) -> Void = { [weak state] animated in
                state?.isDismissing = true
                if animated {
                    animateOut.invoke(Action { _ in
                        if let controller = controller() {
                            controller.dismiss(completion: nil)
                        }
                    })
                } else if let controller = controller() {
                    controller.dismiss(completion: nil)
                }
            }

            let select = component.select

            let sheet = sheet.update(
                component: ResizableSheetComponent<EnvironmentType>(
                    content: AnyComponent<EnvironmentType>(VideoChatJoinAsSheetContent(
                        context: component.context,
                        peers: component.peers,
                        icon: state.icon,
                        select: { [weak state] peerId in
                            guard let state, !state.isDismissing else {
                                return
                            }
                            dismiss(true)
                            select(peerId)
                        }
                    )),
                    leftItem: AnyComponent(
                        GlassBarButtonComponent(
                            size: CGSize(width: 44.0, height: 44.0),
                            backgroundColor: nil,
                            isDark: theme.overallDarkAppearance,
                            state: .glass,
                            component: AnyComponentWithIdentity(id: "close", component: AnyComponent(
                                BundleIconComponent(
                                    name: "Navigation/Close",
                                    tintColor: theme.chat.inputPanel.panelControlColor
                                )
                            )),
                            action: { _ in
                                dismiss(true)
                            }
                        )
                    ),
                    backgroundColor: .color(theme.list.modalPlainBackgroundColor),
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
                            dismiss(animated)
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

/// "Select Account": the account (the user or one of their channels or groups) to join a video chat or live stream as.
/// `peers` lists the user first; tapping a row dismisses the sheet and calls `completion` with that peer.
/// Closing the sheet calls nothing, so the join does not happen.
public final class VideoChatJoinAsScreen: ViewControllerComponentContainer {
    public init(context: AccountContext, peers: [FoundPeer], completion: @escaping (EnginePeer.Id) -> Void) {
        super.init(
            context: context,
            component: VideoChatJoinAsSheetComponent(
                context: context,
                peers: peers,
                select: completion
            ),
            navigationBarAppearance: .none,
            statusBarStyle: .ignore,
            theme: .default
        )

        self.statusBar.statusBarStyle = .Ignore
        self.navigationPresentation = .flatModal
        self.blocksBackgroundWhenInOverlay = true
        self.supportedOrientations = ViewControllerSupportedOrientations(regularSize: .all, compactSize: .portrait)
    }

    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func dismissAnimated() {
        if let view = self.node.hostView.findTaggedView(tag: ResizableSheetComponent<ViewControllerComponentContainer.Environment>.View.Tag()) as? ResizableSheetComponent<ViewControllerComponentContainer.Environment>.View {
            view.dismissAnimated()
        }
    }
}
