import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramPresentationData
import TelegramUIPreferences
import AccountContext
import ContextUI

/// The "Sort" bar button of a Display-bar screen (New Message): the `Navigation/Sort` icon, drawn as the glass bar
/// draws its own `___sort` icon buttons (tinted with the bar's primary colour, centred in at least 44 pt); a long press
/// opens the sort menu as a context gesture.
public final class ContactsSortButton: HighlightableButtonNode {
    private let referenceNode: ContextReferenceContentNode
    public let containerNode: ContextControllerSourceNode
    private let iconNode: ASImageNode

    public var contextAction: ((ASDisplayNode, ContextGesture?) -> Void)?

    public init(presentationData: PresentationData) {
        self.referenceNode = ContextReferenceContentNode()
        self.containerNode = ContextControllerSourceNode()
        self.containerNode.animateScale = false
        self.iconNode = ASImageNode()
        self.iconNode.displaysAsynchronously = false
        self.iconNode.isUserInteractionEnabled = false

        super.init()

        self.containerNode.addSubnode(self.referenceNode)
        self.referenceNode.addSubnode(self.iconNode)
        self.addSubnode(self.containerNode)

        self.containerNode.shouldBegin = { [weak self] _ in
            guard let self, let _ = self.contextAction else {
                return false
            }
            return true
        }
        self.containerNode.activated = { [weak self] gesture, _ in
            guard let self else {
                return
            }
            self.contextAction?(self.containerNode, gesture)
        }

        self.update(theme: presentationData.theme, strings: presentationData.strings)
    }

    override public func didLoad() {
        super.didLoad()
        self.view.isOpaque = false
    }

    private static let buttonSize = CGSize(width: 44.0, height: 44.0)

    public func update(theme: PresentationTheme, strings: PresentationStrings) {
        self.iconNode.image = generateTintedImage(image: UIImage(bundleImageName: "Navigation/Sort"), color: theme.rootController.navigationBar.primaryTextColor)
        let size = ContactsSortButton.buttonSize
        let iconSize = self.iconNode.image?.size ?? CGSize()
        self.iconNode.frame = CGRect(origin: CGPoint(x: floorToScreenPixels((size.width - iconSize.width) / 2.0), y: floorToScreenPixels((size.height - iconSize.height) / 2.0)), size: iconSize)

        self.containerNode.frame = CGRect(origin: CGPoint(), size: size)
        self.referenceNode.frame = self.containerNode.bounds

        self.accessibilityLabel = strings.Contacts_Sort
    }

    override public func calculateSizeThatFits(_ constrainedSize: CGSize) -> CGSize {
        return ContactsSortButton.buttonSize
    }
}

/// The contact lists' sort order, as the settings hold it (`ContactSynchronizationSettings.sortOrder`), live.
public func contactsSortOrder(context: AccountContext) -> Signal<ContactsSortOrder, NoError> {
    return context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.contactSynchronizationSettings])
    |> map { sharedData -> ContactsSortOrder in
        let settings = sharedData.entries[ApplicationSpecificSharedDataKeys.contactSynchronizationSettings]?.get(ContactSynchronizationSettings.self)
        return settings?.sortOrder ?? .presence
    }
    |> distinctUntilChanged
}

/// The sort menu's items: by last seen or by name, the current one checked. A choice is written to the settings
/// (and `chosen` told), so every contact list follows it. `displayedSortOrder` is the order the list shows when it
/// differs from the setting (the contacts tab sorts by name under VoiceOver): VoiceOver reports that one as selected,
/// while the check keeps following the setting.
public func contactsSortMenuItems(context: AccountContext, presentationData: PresentationData, displayedSortOrder: ContactsSortOrder? = nil, chosen: ((ContactsSortOrder) -> Void)? = nil) -> Signal<[ContextMenuItem], NoError> {
    let updateSortOrder: (ContactsSortOrder) -> Void = { sortOrder in
        chosen?(sortOrder)
        let _ = updateContactSettingsInteractively(accountManager: context.sharedContext.accountManager, { current -> ContactSynchronizationSettings in
            var updated = current
            updated.sortOrder = sortOrder
            return updated
        }).start()
    }
    return context.sharedContext.accountManager.transaction { transaction in
        return transaction.getSharedData(ApplicationSpecificSharedDataKeys.contactSynchronizationSettings)
    }
    |> map { entry -> [ContextMenuItem] in
        let currentSettings = entry?.get(ContactSynchronizationSettings.self) ?? .defaultSettings
        let accessibilitySortOrder = displayedSortOrder ?? currentSettings.sortOrder
        var items: [ContextMenuItem] = []
        items.append(.action(ContextMenuActionItem(text: presentationData.strings.Contacts_Sort_ByLastSeen, icon: { theme in return currentSettings.sortOrder == .presence ? generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Check"), color: theme.contextMenu.primaryColor) : UIImage() }, action: { _, f in
            f(.default)
            updateSortOrder(.presence)
        }, accessibilityIsSelected: accessibilitySortOrder == .presence)))
        items.append(.action(ContextMenuActionItem(text: presentationData.strings.Contacts_Sort_ByName, icon: { theme in return currentSettings.sortOrder == .natural ? generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Check"), color: theme.contextMenu.primaryColor) : UIImage() }, action: { _, f in
            f(.default)
            updateSortOrder(.natural)
        }, accessibilityIsSelected: accessibilitySortOrder == .natural)))
        return items
    }
}
