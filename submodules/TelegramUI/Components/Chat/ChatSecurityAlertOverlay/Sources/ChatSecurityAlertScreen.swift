import Foundation
import UIKit
import Display
import AsyncDisplayKit
import ComponentFlow
import AccountContext
import TelegramPresentationData
import WallpaperBackgroundNode

// Opened in place of the Telegram Notifications chat while `chatSecurityAlertRequired` holds: the chat itself is
// never created, so none of its messages are loaded onto the screen. The background is the chat wallpaper under the
// alert's blur, as the chat would have looked.
public final class ChatSecurityAlertScreen: ViewController {
    private let context: AccountContext
    private var presentationData: PresentationData

    private var backgroundNode: WallpaperBackgroundNode?
    private let content = ComponentView<Empty>()

    public init(context: AccountContext) {
        self.context = context
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }

        super.init(navigationBarPresentationData: nil)

        self.statusBar.statusBarStyle = self.presentationData.theme.rootController.statusBarStyle.style
    }

    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override public func loadDisplayNode() {
        self.displayNode = ASDisplayNode()
        self.displayNode.backgroundColor = self.presentationData.theme.chatList.backgroundColor

        let backgroundNode = createWallpaperBackgroundNode(context: self.context, forChatDisplay: false)
        backgroundNode.update(wallpaper: self.presentationData.chatWallpaper, animated: false)
        self.backgroundNode = backgroundNode
        self.displayNode.addSubnode(backgroundNode)

        self.displayNodeDidLoad()
    }

    override public func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)

        if let backgroundNode = self.backgroundNode {
            transition.updateFrame(node: backgroundNode, frame: CGRect(origin: .zero, size: layout.size))
            backgroundNode.updateLayout(size: layout.size, displayMode: .aspectFill, transition: transition)
        }

        let _ = self.content.update(
            transition: ComponentTransition(transition),
            component: AnyComponent(ChatSecurityAlertOverlayComponent(
                theme: self.presentationData.theme,
                strings: self.presentationData.strings,
                insets: UIEdgeInsets(
                    top: max(layout.statusBarHeight ?? 0.0, layout.safeInsets.top),
                    left: layout.safeInsets.left,
                    bottom: layout.intrinsicInsets.bottom,
                    right: layout.safeInsets.right
                ),
                goBack: { [weak self] in
                    guard let self else {
                        return
                    }
                    if let navigationController = self.navigationController as? NavigationController {
                        navigationController.filterController(self, animated: true)
                    } else {
                        self.dismiss()
                    }
                }
            )),
            environment: {},
            containerSize: layout.size
        )
        if let contentView = self.content.view {
            if contentView.superview == nil {
                self.view.addSubview(contentView)
            }
            transition.updateFrame(view: contentView, frame: CGRect(origin: .zero, size: layout.size))
        }
    }
}
