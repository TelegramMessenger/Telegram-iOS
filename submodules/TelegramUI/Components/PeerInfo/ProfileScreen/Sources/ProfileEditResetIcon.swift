import Foundation
import UIKit
import SwiftSignalKit
import TelegramCore
import AccountContext
import AvatarNode

/// The Reset row's icon in edit mode (slice 3b): the user's original photo at 28 pt, as today's
/// (`PeerInfoProfileItems.swift:1131-1152`): the cached original when known, else the peer's avatar. Loaded once per
/// photo; `onLoaded` asks the page to lay out again.
final class ProfileEditResetIcon {
    static let side: CGFloat = 28.0

    private let disposable = MetaDisposable()
    private var key: String?
    private(set) var image: UIImage?
    var onLoaded: (() -> Void)?

    deinit {
        self.disposable.dispose()
    }

    /// `original`: the cached data's original photo when it is known (`.known`), nil otherwise.
    func update(context: AccountContext, peer: EnginePeer, original: TelegramMediaImage?) {
        let size = CGSize(width: ProfileEditResetIcon.side, height: ProfileEditResetIcon.side)
        let representation = original?.representationForDisplayAtSize(PixelDimensions(width: Int32(ProfileEditResetIcon.side), height: Int32(ProfileEditResetIcon.side)))
        let key = representation.map { "photo:\($0.resource.id.stringRepresentation)" } ?? "peer:\(peer.id.toInt64())"
        if self.key == key {
            return
        }
        self.key = key
        self.image = nil
        let signal: Signal<UIImage?, NoError>
        if let representation, let imageSignal = peerAvatarImage(account: context.account, peerReference: PeerReference(peer._asPeer()), authorOfMessage: nil, representation: representation, displayDimensions: size) {
            signal = imageSignal
            |> map { value -> UIImage? in
                return value?.0
            }
        } else {
            signal = peerAvatarCompleteImage(account: context.account, peer: peer, forceProvidedRepresentation: true, representation: representation, size: size)
        }
        self.disposable.set((signal
        |> deliverOnMainQueue).startStrict(next: { [weak self] image in
            guard let self, self.key == key else {
                return
            }
            self.image = image
            self.onLoaded?()
        }))
    }
}
