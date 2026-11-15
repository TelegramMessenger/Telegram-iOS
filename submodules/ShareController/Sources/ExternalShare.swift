import Foundation
import UIKit
import Display
import TelegramCore
import SwiftSignalKit
import TelegramPresentationData
import TelegramUIPreferences
import AccountContext
import UrlEscaping
import StickerResources
import TelegramStringFormatting
import TelegramIntents
import ObjectiveC
import OverlayStatusController
import PresentationDataUtils

private var ObjCKey_DeinitWatcher: Int?

private enum ExternalShareItem {
    case text(String)
    case url(URL)
    case image(UIImage)
    case file(URL, String, String)
}

private enum ExternalShareItemStatus {
    case progress
    case done(ExternalShareItem)
}

private enum ExternalShareResourceStatus {
    case progress
    case done(EngineMediaResource.ResourceData)
}

private func collectExternalShareResource(engine: TelegramEngine, resourceReference: MediaResourceReference, statsCategory: MediaResourceStatsCategory) -> Signal<ExternalShareResourceStatus, NoError> {
    return Signal { subscriber in
        let fetched = engine.resources.fetch(reference: resourceReference, userLocation: .other, userContentType: .other, statsCategory: statsCategory).start()
        let data = engine.resources.data(resource: EngineMediaResource(resourceReference.resource)).start(next: { value in
            if value.isComplete {
                subscriber.putNext(.done(value))
            } else {
                subscriber.putNext(.progress)
            }
        })

        return ActionDisposable {
            fetched.dispose()
            data.dispose()
        }
    }
}

private enum ExternalShareItemsState {
    case progress
    case done([ExternalShareItem])
}

private struct CollectableExternalShareItem {
    let url: String?
    let text: String
    let author: EnginePeer.Id?
    let timestamp: Int32?
    let mediaReference: AnyMediaReference?
}

private func collectExternalShareItems(strings: PresentationStrings, dateTimeFormat: PresentationDateTimeFormat, nameOrder: PresentationPersonNameOrder, account: Account, engine: TelegramEngine, collectableItems: [CollectableExternalShareItem]) -> Signal<ExternalShareItemsState, NoError> {
    var signals: [Signal<ExternalShareItemStatus, NoError>] = []
    let authorsPeerIds = collectableItems.compactMap { $0.author }
    let authorsPromise = Promise<[EnginePeer.Id: String]>()

    let peerTitles = engine.data.get(EngineDataMap(
        authorsPeerIds.map(TelegramEngine.EngineData.Item.Peer.Peer.init)
    ))
    |> map { peerMap -> [EnginePeer.Id: String] in
        return peerMap.compactMapValues { peer -> String? in
            return peer?.displayTitle(strings: strings, displayOrder: nameOrder)
        }
    }

    authorsPromise.set(peerTitles)
    for item in collectableItems {
        if let mediaReference = item.mediaReference, let file = mediaReference.media as? TelegramMediaFile {
            signals.append(collectExternalShareResource(engine: engine, resourceReference: mediaReference.resourceReference(file.resource), statsCategory: statsCategoryForFileWithAttributes(file.attributes))
                |> mapToSignal { next -> Signal<ExternalShareItemStatus, NoError> in
                    switch next {
                        case .progress:
                            return .single(.progress)
                        case let .done(data):
                            if file.isSticker, !file.isAnimatedSticker, let dimensions = file.dimensions {
                                return chatMessageSticker(account: account, userLocation: .other, file: file, small: false, fetched: true, onlyFullSize: true)
                                |> map { f -> ExternalShareItemStatus in
                                    let context = f(TransformImageArguments(corners: ImageCorners(), imageSize: dimensions.cgSize, boundingSize: dimensions.cgSize, intrinsicInsets: UIEdgeInsets(), emptyColor: nil, scale: 1.0))
                                    if let image = context?.generateImage() {
                                        return .done(.image(image))
                                    } else {
                                        return .progress
                                    }
                                }
                            } else {
                                let fileName: String
                                if let value = file.fileName {
                                    fileName = value
                                } else if file.isVideo {
                                    fileName = "telegram_video.mp4"
                                } else if file.isVoice {
                                    fileName = "telegram_audio.ogg"
                                } else {
                                    fileName = "file"
                                }
                                let randomDirectory = UUID()
                                let safeFileName = fileName.replacingOccurrences(of: "/", with: "_")
                                let fileDirectory = NSTemporaryDirectory() + "\(randomDirectory)"
                                let _ = try? FileManager.default.createDirectory(at: URL(fileURLWithPath: fileDirectory), withIntermediateDirectories: true, attributes: nil)
                                let filePath = fileDirectory + "/\(safeFileName)"
                                if let _ = try? FileManager.default.copyItem(at: URL(fileURLWithPath: data.path), to: URL(fileURLWithPath: filePath)) {
                                    return .single(.done(.file(URL(fileURLWithPath: filePath), fileName, file.mimeType)))
                                } else {
                                    return .single(.progress)
                                }
                            }
                    }
            })
        } else if let mediaReference = item.mediaReference, let image = mediaReference.media as? TelegramMediaImage, let largest = largestImageRepresentation(image.representations) {
            signals.append(collectExternalShareResource(engine: engine, resourceReference: mediaReference.resourceReference(largest.resource), statsCategory: .image)
            |> map { next -> ExternalShareItemStatus in
                switch next {
                    case .progress:
                        return .progress
                    case let .done(data):
                        guard let fileData = try? Data(contentsOf: URL(fileURLWithPath: data.path)) else {
                            return .progress
                        }
                        if let image = UIImage(data: fileData) {
                            return .done(.image(image))
                        } else {
                            #if DEBUG
                            if "".isEmpty {
                                return .done(.file(URL(fileURLWithPath: data.path), "image.bin", "application/octet-stream"))
                            }
                            #endif
                            return .progress
                        }
                }
            })
        } else if let mediaReference = item.mediaReference, let poll = mediaReference.media as? TelegramMediaPoll {
            var text = "📊 \(poll.text)"
            text.append("\n\(strings.MessagePoll_LabelAnonymous)")
            for option in poll.options {
                text.append("\n— \(option.text)")
            }
            let totalVoters = poll.results.totalVoters ?? 0
            switch poll.kind {
            case .poll:
                if totalVoters == 0 {
                    text.append("\n\(strings.MessagePoll_NoVotes)")
                } else {
                    text.append("\n\(strings.MessagePoll_VotedCount(totalVoters))")
                }
            case .quiz:
                if totalVoters == 0 {
                    text.append("\n\(strings.MessagePoll_QuizNoUsers)")
                } else {
                    text.append("\n\(strings.MessagePoll_QuizCount(totalVoters))")
                }
            }
            signals.append(.single(.done(.text(text))))
        } else if let mediaReference = item.mediaReference, let todo = mediaReference.media as? TelegramMediaTodo {
            var text = "☑️ \(todo.text)"
            for item in todo.items {
                let completed = todo.completions.contains(where: { $0.id == item.id })
                text.append("\n\(completed ? "+" : "-") \(item.text)")
            }
            signals.append(.single(.done(.text(text))))
        } else if let mediaReference = item.mediaReference, let contact = mediaReference.media as? TelegramMediaContact {
            let contactData: DeviceContactExtendedData
            if let vCard = contact.vCardData, let vCardData = vCard.data(using: .utf8), let parsed = DeviceContactExtendedData(vcard: vCardData) {
                contactData = parsed
            } else {
                contactData = DeviceContactExtendedData(basicData: DeviceContactBasicData(firstName: contact.firstName, lastName: contact.lastName, phoneNumbers: [DeviceContactPhoneNumberData(label: "_$!<Mobile>!$_", value: contact.phoneNumber)]), middleName: "", prefix: "", suffix: "", organization: "", jobTitle: "", department: "", emailAddresses: [], urls: [], addresses: [], birthdayDate: nil, socialProfiles: [], instantMessagingProfiles: [], note: "")
            }

            if let vCard = contactData.serializedVCard() {
                let fullName = [contact.firstName, contact.lastName].filter { !$0.isEmpty }.joined(separator: " ")
                let fileName = "\(fullName).vcf"
                let randomDirectory = UUID()
                let safeFileName = fileName.replacingOccurrences(of: "/", with: "_")
                let fileDirectory = NSTemporaryDirectory() + "\(randomDirectory)"
                let _ = try? FileManager.default.createDirectory(at: URL(fileURLWithPath: fileDirectory), withIntermediateDirectories: true, attributes: nil)
                let filePath = fileDirectory + "/\(safeFileName)"
                let vCardData = vCard.data(using: .utf8)
                if let _ = try? vCardData?.write(to: URL(fileURLWithPath: filePath)) {
                    signals.append(.single(.done(.file(URL(fileURLWithPath: filePath), fileName, "text/x-vcard"))))
                }
            }
        }
        if let url = item.url, let parsedUrl = URL(string: url) {
            signals.append(.single(.done(.url(parsedUrl))))
        }
        if !item.text.isEmpty {
            let author: Signal<String?, NoError>
            if let peerId = item.author {
                author = authorsPromise.get()
                |> take(1)
                |> map { authors in
                    return authors[peerId]
                }
            } else {
                author = .single(nil)
            }
            signals.append(author
            |> map { author in
                var text: String = item.text
                var metadata: [String] = []
                if let author = author {
                   metadata.append(author)
                }
                if let timestamp = item.timestamp {
                    metadata.append("[\(stringForFullDate(timestamp: timestamp, strings: strings, dateTimeFormat: dateTimeFormat))]")
                }
                if !metadata.isEmpty {
                    text = metadata.joined(separator: ", ") + "\n" + text + "\n"
                }
                return .done(.text(text))
            })
        }
    }
    return combineLatest(signals)
    |> map { statuses -> ExternalShareItemsState in
        var items: [ExternalShareItem] = []
        for status in statuses {
            switch status {
                case .progress:
                    return .progress
                case let .done(item):
                    items.append(item)
            }
        }
        return .done(items)
    }
    |> distinctUntilChanged(isEqual: { lhs, rhs in
        if case .progress = lhs, case .progress = rhs {
            return true
        } else {
            return false
        }
    })
}

private func collectableExternalShareItems(context: AccountContext, subject: ShareControllerSubject) -> (items: [CollectableExternalShareItem], messageUrl: String?) {
    var collectableItems: [CollectableExternalShareItem] = []
    var messageUrl: String?
    switch subject {
        case let .url(text):
            collectableItems.append(CollectableExternalShareItem(url: explicitUrl(text), text: "", author: nil, timestamp: nil, mediaReference: nil))
        case let .text(string):
            collectableItems.append(CollectableExternalShareItem(url: "", text: string, author: nil, timestamp: nil, mediaReference: nil))
        case let .quote(text, url):
            collectableItems.append(CollectableExternalShareItem(url: "", text: "\"\(text)\"\n\n\(url)", author: nil, timestamp: nil, mediaReference: nil))
        case let .image(representations):
            let media = TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.LocalImage, id: Int64.random(in: Int64.min ... Int64.max)), representations: representations.map({ $0.representation }), immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            collectableItems.append(CollectableExternalShareItem(url: "", text: "", author: nil, timestamp: nil, mediaReference: .standalone(media: media)))
        case let .media(mediaReference, _):
            collectableItems.append(CollectableExternalShareItem(url: "", text: "", author: nil, timestamp: nil, mediaReference: mediaReference))
        case let .mapMedia(media):
            let latLong = "\(media.latitude),\(media.longitude)"
            collectableItems.append(CollectableExternalShareItem(url: "https://maps.apple.com/maps?ll=\(latLong)&q=\(latLong)&t=m", text: "", author: nil, timestamp: nil, mediaReference: nil))
        case let .messages(messages):
            let accountPeerId = context.account.peerId
            let contentSettings = context.currentContentSettings.with { $0 }
            for message in messages {
                var url: String?
                var selectedMedia: EngineRawMedia?
                loop: for media in message.media {
                    switch media {
                        case _ as TelegramMediaImage, _ as TelegramMediaFile:
                            selectedMedia = media
                            break loop
                        case let webpage as TelegramMediaWebpage:
                            if case let .Loaded(content) = webpage.content, ["photo", "document", "video", "gif"].contains(content.type) {
                                if let file = content.file {
                                    selectedMedia = file
                                } else if let image = content.image {
                                    selectedMedia = image
                                }
                            }
                        case _ as TelegramMediaPoll:
                            selectedMedia = media
                            break loop
                        default:
                            break
                    }
                }
                if let chatPeer = message.peers[message.id.peerId] as? TelegramChannel {
                    if message.id.namespace == Namespaces.Message.Cloud, let addressName = chatPeer.addressName, !addressName.isEmpty {
                        url = "https://t.me/\(addressName)/\(message.id.id)"
                        if messageUrl == nil {
                            messageUrl = url
                        }
                    }
                }
                let authorPeerId: EnginePeer.Id?
                if let author = message.effectiveAuthor {
                    authorPeerId = author.id
                } else if message.effectivelyIncoming(accountPeerId) {
                    authorPeerId = message.id.peerId
                } else {
                    authorPeerId = accountPeerId
                }

                var restrictedText: String?
                for attribute in message.attributes {
                    if let attribute = attribute as? RestrictedContentMessageAttribute {
                        restrictedText = attribute.platformText(platform: "ios", contentSettings: contentSettings) ?? ""
                    }
                }

                if let restrictedText = restrictedText {
                    collectableItems.append(CollectableExternalShareItem(url: url, text: restrictedText, author: authorPeerId, timestamp: message.timestamp, mediaReference: nil))
                } else {
                    collectableItems.append(CollectableExternalShareItem(url: url, text: message.text, author: authorPeerId, timestamp: message.timestamp, mediaReference: selectedMedia.flatMap({ AnyMediaReference.message(message: MessageReference(message), media: $0) })))
                }
            }
        case .fromExternal:
            break
    }
    return (collectableItems, messageUrl)
}

private final class DeinitWatcher: NSObject {
    let f: () -> Void

    init(_ f: @escaping () -> Void) {
        self.f = f
    }

    deinit {
        self.f()
    }
}

/// Hands the subject to the system's share sheet. Media that is not downloaded yet is fetched first, behind a
/// loading indicator the user can cancel. `completion` gets the system sheet's result: the activity chosen, if any, and
/// whether it completed.
public func presentExternalShare(context: AccountContext, subject: ShareControllerSubject, shareAsLink: Bool = false, completion: ((UIActivity.ActivityType?, Bool) -> Void)? = nil) {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let (collectableItems, messageUrl) = collectableExternalShareItems(context: context, subject: subject)
    if collectableItems.isEmpty {
        return
    }

    let disposable = MetaDisposable()
    var statusController: ViewController?
    let dismissStatus: () -> Void = {
        statusController?.dismiss()
        statusController = nil
    }

    disposable.set((collectExternalShareItems(strings: presentationData.strings, dateTimeFormat: presentationData.dateTimeFormat, nameOrder: presentationData.nameDisplayOrder, account: context.account, engine: context.engine, collectableItems: collectableItems)
    |> deliverOnMainQueue).start(next: { state in
        switch state {
            case .progress:
                if statusController == nil {
                    let controller = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: {
                        disposable.dispose()
                    }))
                    statusController = controller
                    context.sharedContext.presentGlobalController(controller, nil)
                }
            case let .done(items):
                dismissStatus()
                disposable.dispose()

                if items.isEmpty {
                    return
                }

                var activityItems: [Any] = []
                if shareAsLink, let messageUrl = messageUrl, let url = NSURL(string: messageUrl) {
                    activityItems.append(url)
                } else {
                    for item in items {
                        switch item {
                            case let .url(url):
                                activityItems.append(url as NSURL)
                            case let .text(text):
                                activityItems.append(text as NSString)
                            case let .image(image):
                                activityItems.append(image)
                            case let .file(url, _, _):
                                activityItems.append(url)
                        }
                    }
                }

                let activityController = UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
                if let completion {
                    activityController.completionWithItemsHandler = { activityType, completed, _, _ in
                        completion(activityType, completed)
                    }
                }
                if let sourceView = context.sharedContext.mainWindow?.hostView.containerView {
                    activityController.popoverPresentationController?.sourceView = sourceView
                    activityController.popoverPresentationController?.sourceRect = CGRect(origin: CGPoint(x: sourceView.bounds.width / 2.0, y: sourceView.bounds.height - 1.0), size: CGSize(width: 1.0, height: 1.0))
                }
                context.sharedContext.applicationBindings.presentNativeController(activityController)

                if case let .messages(messages) = subject {
                    // The share sheet goes away with the messages it shows (deleted, or a self-destruct timer ran out).
                    let watchDisposable = MetaDisposable()
                    objc_setAssociatedObject(activityController, &ObjCKey_DeinitWatcher, DeinitWatcher {
                        watchDisposable.dispose()
                    }, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)

                    watchDisposable.set((context.engine.data.subscribe(
                        EngineDataMap(messages.map { TelegramEngine.EngineData.Item.Messages.Message(id: $0.id) })
                    )
                    |> deliverOnMainQueue).start(next: { [weak activityController] currentMessages in
                        guard let activityController else {
                            return
                        }
                        var allFound = true
                        for message in messages {
                            if let value = currentMessages[message.id], value != nil {
                            } else {
                                allFound = false
                                break
                            }
                        }

                        if !allFound {
                            activityController.presentingViewController?.dismiss(animated: true)
                        }
                    }))
                }
        }
    }))
}

public func presentExternalShare(context: AccountContext, text: String, parentController: ViewController, completion: ((UIActivity.ActivityType?, Bool) -> Void)? = nil) {
    let activityController = UIActivityViewController(activityItems: [text], applicationActivities: nil)
    if let completion {
        activityController.completionWithItemsHandler = { activityType, completed, _, _ in
            completion(activityType, completed)
        }
    }
    if let window = parentController.view.window {
        activityController.popoverPresentationController?.sourceView = window
        activityController.popoverPresentationController?.sourceRect = CGRect(origin: CGPoint(x: window.bounds.width / 2.0, y: window.bounds.size.height - 1.0), size: CGSize(width: 1.0, height: 1.0))
    }
    context.sharedContext.applicationBindings.presentNativeController(activityController)
}

public final class ShareControllerAppEnvironment: ShareControllerEnvironment {
    let sharedContext: SharedAccountContext

    public private(set) var presentationData: PresentationData
    public var updatedPresentationData: Signal<PresentationData, NoError> {
        return self.sharedContext.presentationData
    }
    public var isMainApp: Bool {
        return self.sharedContext.applicationBindings.isMainApp
    }
    public var energyUsageSettings: EnergyUsageSettings {
        return self.sharedContext.energyUsageSettings
    }

    public var mediaManager: MediaManager? {
        return self.sharedContext.mediaManager
    }

    public init(sharedContext: SharedAccountContext) {
        self.sharedContext = sharedContext

        self.presentationData = sharedContext.currentPresentationData.with { $0 }
    }

    public func setAccountUserInterfaceInUse(id: AccountRecordId) -> Disposable {
        return self.sharedContext.setAccountUserInterfaceInUse(id)
    }

    public func donateSendMessageIntent(account: ShareControllerAccountContext, peerIds: [EnginePeer.Id]) {
        if let account = account as? ShareControllerAppAccountContext {
            TelegramIntents.donateSendMessageIntent(account: account.context.account, sharedContext: self.sharedContext, intentContext: .share, peerIds: peerIds)
        } else {
            assertionFailure()
        }
    }
}
