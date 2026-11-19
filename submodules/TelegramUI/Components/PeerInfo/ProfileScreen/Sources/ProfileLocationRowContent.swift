import Foundation
import UIKit
import AsyncDisplayKit
import Display
import ComponentFlow
import TelegramCore
import AccountContext
import AppBundle
import LocationResources
import ProfileModel

/// The location row's content (today's `PeerInfoScreenAddressItem` over `ItemListAddressItem`, in the card's metrics):
/// the label and the address, and with coordinates a map snapshot on the right with today's pin. Without coordinates
/// there is no map box (today's keeps an empty one: not ported).
final class ProfileLocationRowContent: ProfileInfoRowCustomContent {
    struct State: Equatable {
        var address: String
        var latitude: Double?
        var longitude: Double?
        var label: UIColor
        var value: UIColor
    }

    var state: State?
    var context: AccountContext?

    private let labelView = ProfileTintText()
    private let addressView = ProfileTintText()
    private let imageNode = TransformImageNode()
    private let pinView = UIImageView()
    private var appliedCoordinates: (Double, Double)?

    override init() {
        super.init()
        self.imageNode.contentAnimations = [.firstUpdate, .subsequentUpdates]
        self.pinView.image = UIImage(bundleImageName: "Peer Info/LocationIcon")
        for view in [self.labelView, self.addressView, self.imageNode.view, self.pinView] {
            self.view.addSubview(view)
        }
    }

    override var accessibilityValue: String? {
        return self.state?.address
    }

    override func measure(width: CGFloat, transition: ComponentTransition) -> CGFloat {
        guard let state = self.state else {
            return 0.0
        }
        let inset = ProfileInfoCardView.horizontalInset
        let hasMap = state.latitude != nil && state.longitude != nil
        let labelWidth = width - inset * 2.0
        self.labelView.update(text: NSAttributedString(string: self.labelText, attributes: ProfileInfoCardView.labelAttributes(color: state.label)), color: state.label, transition: transition, maxWidth: labelWidth)
        self.labelView.frame = CGRect(x: inset, y: ProfileInfoCardView.topPadding, width: labelWidth, height: ProfileInfoCardView.labelLineHeight)

        let mapReserve: CGFloat = hasMap ? 98.0 : 0.0
        let addressText = NSAttributedString(string: state.address, attributes: ProfileInfoCardView.valueAttributes(color: state.value))
        let textWidth = max(1.0, width - inset * 2.0 - mapReserve)
        self.addressView.update(text: addressText, color: state.value, transition: transition, maxWidth: textWidth, maximumNumberOfLines: 0)
        let textSize = self.addressView.drawnLabelSize
        let textY = ProfileInfoCardView.topPadding + ProfileInfoCardView.labelLineHeight + ProfileInfoCardView.labelValueSpacing
        self.addressView.frame = CGRect(x: inset, y: textY, width: min(textWidth, ceil(textSize.width)), height: ceil(textSize.height))
        var height = textY + max(ProfileInfoCardView.valueLineHeight, ceil(textSize.height)) + ProfileInfoCardView.bottomPadding

        self.imageNode.isHidden = !hasMap
        self.pinView.isHidden = !hasMap
        if let latitude = state.latitude, let longitude = state.longitude {
            let side = profileLocationMapSide(textHeight: ceil(textSize.height))
            let imageSize = CGSize(width: side, height: side)
            if let context = self.context, self.appliedCoordinates.map({ $0.0 != latitude || $0.1 != longitude }) ?? true {
                self.appliedCoordinates = (latitude, longitude)
                self.imageNode.setSignal(chatMapSnapshotImage(engine: context.engine, resource: MapSnapshotMediaResource(latitude: latitude, longitude: longitude, width: 90, height: 90)))
            }
            let apply = self.imageNode.asyncLayout()(TransformImageArguments(corners: ImageCorners(radius: 18.0), imageSize: imageSize, boundingSize: imageSize, intrinsicInsets: UIEdgeInsets()))
            apply()
            let imageFrame = CGRect(x: width - 8.0 - side - 3.0, y: 11.0, width: side, height: side)
            self.imageNode.frame = imageFrame
            if let pin = self.pinView.image {
                self.pinView.frame = CGRect(x: imageFrame.midX - pin.size.width / 2.0, y: imageFrame.midY - pin.size.height / 2.0 - 7.0, width: pin.size.width, height: pin.size.height)
            }
            height = max(height, imageFrame.maxY + 11.0)
        }
        return height
    }

    /// Set by the screen with the strings.
    var labelText: String = ""
}
