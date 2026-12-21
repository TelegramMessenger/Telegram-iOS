import Foundation
import UIKit
import CarPlay
import SwiftSignalKit
import TelegramCore
import AccountContext
import TelegramPresentationData
import AvatarNode
import AppLockState

/// What every CarPlay tab shows: the active account, or why there is none to show.
struct CarPlayAccountState {
    enum Account {
        /// Telegram is locked with a passcode: no chat or call reaches the car's screen.
        case locked
        case loggedOut
        case context(AccountContext)
    }

    let account: Account
    let presentationData: PresentationData

    /// How often the on-disk lock state is read again. The app's own lock state is not updated
    /// while it runs in the background behind the CarPlay scene, so an autolock that falls due
    /// then is only visible in the file the extensions read.
    private static let lockStatePollInterval: Double = 5.0

    static func signal(sharedContext: Signal<SharedAccountContextImpl, NoError>) -> Signal<CarPlayAccountState, NoError> {
        return sharedContext
        |> take(1)
        |> mapToSignal { sharedContext -> Signal<CarPlayAccountState, NoError> in
            let primaryContext = sharedContext.activeAccountContexts
            |> map { $0.primary }
            |> distinctUntilChanged(isEqual: { $0 === $1 })

            let isLocked = combineLatest(
                sharedContext.appLockContext.isPasscodeLocked,
                CarPlayAccountState.lockStateOnDisk(rootPath: sharedContext.basePath)
            )
            |> map { $0 || $1 }
            |> distinctUntilChanged

            let presentationData = sharedContext.presentationData
            |> distinctUntilChanged(isEqual: { $0.strings === $1.strings && $0.dateTimeFormat == $1.dateTimeFormat })

            return combineLatest(primaryContext, isLocked, presentationData)
            |> map { context, isLocked, presentationData -> CarPlayAccountState in
                if isLocked {
                    return CarPlayAccountState(account: .locked, presentationData: presentationData)
                } else if let context {
                    return CarPlayAccountState(account: .context(context), presentationData: presentationData)
                } else {
                    return CarPlayAccountState(account: .loggedOut, presentationData: presentationData)
                }
            }
        }
    }

    private static func lockStateOnDisk(rootPath: String) -> Signal<Bool, NoError> {
        let read = Signal<Bool, NoError> { subscriber in
            var isLocked = false
            if let data = try? Data(contentsOf: URL(fileURLWithPath: appLockStatePath(rootPath: rootPath))), let state = try? JSONDecoder().decode(LockState.self, from: data) {
                isLocked = isAppLocked(state: state)
            }
            subscriber.putNext(isLocked)
            subscriber.putCompletion()
            return EmptyDisposable
        }
        return (read |> then(.complete() |> delay(CarPlayAccountState.lockStatePollInterval, queue: Queue.mainQueue())))
        |> restart
    }
}

/// Round peer avatars for CarPlay list rows, one per peer, reloaded only when the photo changes.
final class CarPlayAvatarLoader {
    private let size: CGSize
    private var disposables: [EnginePeer.Id: Disposable] = [:]
    private var keys: [EnginePeer.Id: String] = [:]
    private var images: [EnginePeer.Id: UIImage] = [:]

    /// Called on the main queue when a peer's image arrives, possibly synchronously from `load`
    /// (a peer without a photo gets its letters at once).
    var updated: ((EnginePeer.Id, UIImage) -> Void)?

    init(size: CGSize) {
        self.size = size
    }

    deinit {
        for (_, disposable) in self.disposables {
            disposable.dispose()
        }
    }

    func image(for peerId: EnginePeer.Id) -> UIImage? {
        return self.images[peerId]
    }

    func load(context: AccountContext, peer: EnginePeer) {
        let peerId = peer.id
        let key = peer.smallProfileImage.map { "\($0.resource.id.stringRepresentation)" } ?? "letters:\(peer.compactDisplayTitle)"
        if self.keys[peerId] == key {
            return
        }
        self.keys[peerId] = key
        self.disposables[peerId]?.dispose()

        let size = self.size
        self.disposables[peerId] = (peerAvatarCompleteImage(account: context.account, peer: peer, size: size, font: avatarPlaceholderFont(size: floor(size.width * 0.45)))
        |> deliverOnMainQueue).startStrict(next: { [weak self] image in
            guard let self, let image, self.keys[peerId] == key else {
                return
            }
            self.images[peerId] = image
            self.updated?(peerId, image)
        })
    }

    /// Drops the avatars of peers no longer listed.
    func retain(only peerIds: Set<EnginePeer.Id>) {
        for peerId in Array(self.keys.keys) where !peerIds.contains(peerId) {
            self.disposables.removeValue(forKey: peerId)?.dispose()
            self.keys.removeValue(forKey: peerId)
            self.images.removeValue(forKey: peerId)
        }
    }

    func reset() {
        self.retain(only: [])
    }
}

/// Images drawn for the car's screen.
///
/// CarPlay wants list images rendered at the car screen's scale, not the phone's, with light and
/// dark variants registered for the car's traits (`CPInterfaceController.carTraitCollection`);
/// images rendered for the phone came out blurry and in the wrong appearance's color.
enum CarPlayImage {
    /// The connected car's traits; set by `CarPlaySceneDelegate` before any image is drawn.
    static var carTraits = UITraitCollection(displayScale: UIScreen.main.scale)

    static func render(size: CGSize, _ draw: (UIGraphicsImageRendererContext) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat.preferred()
        format.opaque = false
        if CarPlayImage.carTraits.displayScale > 0.0 {
            format.scale = CarPlayImage.carTraits.displayScale
        }
        return UIGraphicsImageRenderer(size: size, format: format).image(actions: draw).withRenderingMode(.alwaysOriginal)
    }

    /// One image with a light and a dark variant: the car's screen picks its own appearance.
    static func dynamic(_ make: (UITraitCollection) -> UIImage) -> UIImage {
        let carTraits = CarPlayImage.carTraits
        let light = UITraitCollection(traitsFrom: [carTraits, UITraitCollection(userInterfaceStyle: .light)])
        let dark = UITraitCollection(traitsFrom: [carTraits, UITraitCollection(userInterfaceStyle: .dark)])
        let asset = UIImageAsset()
        asset.register(make(light), with: light)
        asset.register(make(dark), with: dark)
        return asset.image(with: carTraits.userInterfaceStyle == .dark ? dark : light)
    }

    /// Every time is drawn on a canvas this size, right-aligned: CarPlay scales an accessory image
    /// to fill its slot, so canvases sized to their text came out in different sizes.
    private static let trailingTextCanvasSize: CGSize = {
        let size = ("88/88/88" as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 17.0)])
        return CGSize(width: ceil(size.width), height: ceil(size.height))
    }()
    /// On that canvas, the size that comes out as large as a message row's trailing text: measured
    /// on a car's screen, 17pt digits showed 28px tall against the message row's 22px.
    private static let trailingTextFont = UIFont.systemFont(ofSize: 17.0 * 22.0 / 28.0)

    /// Text drawn as an image the way a message row draws its trailing text (the chat list's time),
    /// for a row type with no trailing text of its own (`CPListItem`'s accessory image).
    static func trailingText(_ text: String) -> UIImage {
        let font = CarPlayImage.trailingTextFont
        let canvasSize = CarPlayImage.trailingTextCanvasSize
        let textSize = (text as NSString).size(withAttributes: [.font: font])
        return CarPlayImage.dynamic { traits in
            // Measured on a car's screen: the message row's trailing text is the label color at
            // about 72% (#333238 over the list's #B3B4B8).
            let color = UIColor.label.resolvedColor(with: traits).withAlphaComponent(0.72)
            return CarPlayImage.render(size: canvasSize) { _ in
                (text as NSString).draw(at: CGPoint(x: canvasSize.width - ceil(textSize.width), y: floor((canvasSize.height - textSize.height) / 2.0)), withAttributes: [.font: font, .foregroundColor: color])
            }
        }
    }
}
