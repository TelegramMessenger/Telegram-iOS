import Foundation
import UIKit
import Intents
import Display
import TelegramCore
import SwiftSignalKit
import TelegramUIPreferences
import TelegramPresentationData
import AvatarNode
import AccountContext

private let savedMessagesAvatar: UIImage = {
    return generateImage(CGSize(width: 60.0, height: 60.0), rotatedContext: { size, context in
        var locations: [CGFloat] = [1.0, 0.0]
               
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let gradient = CGGradient(colorsSpace: colorSpace, colors: [UIColor(rgb: 0x2a9ef1).cgColor, UIColor(rgb: 0x72d5fd).cgColor] as CFArray, locations: &locations)!
               
        context.drawLinearGradient(gradient, start: CGPoint(), end: CGPoint(x: 0.0, y: size.height), options: CGGradientDrawingOptions())
        
        let factor = size.width / 60.0
        context.translateBy(x: size.width / 2.0, y: size.height / 2.0)
        context.scaleBy(x: factor, y: -factor)
        context.translateBy(x: -size.width / 2.0, y: -size.height / 2.0)
        
        if let savedMessagesIcon = generateTintedImage(image: UIImage(bundleImageName: "Avatar/SavedMessagesIcon"), color: .white) {
            context.draw(savedMessagesIcon.cgImage!, in: CGRect(origin: CGPoint(x: floor((size.width - savedMessagesIcon.size.width) / 2.0), y: floor((size.height - savedMessagesIcon.size.height) / 2.0)), size: savedMessagesIcon.size))
        }
    })!
}()

public enum SendMessageIntentContext {
    case chat
    case share
}

public enum SendMessageIntentSubject: CaseIterable {
    case contact
    case savedMessages
    case privateChat
    case group
    
    func toString() -> String {
        switch self {
            case .contact:
                return "contact"
            case .savedMessages:
                return "savedMessages"
            case .privateChat:
                return "privateChat"
            case .group:
                return "group"
        }
    }
}

public func donateSendMessageIntent(account: Account, sharedContext: SharedAccountContext, intentContext: SendMessageIntentContext, peerIds: [EnginePeer.Id]) {
    if #available(iOSApplicationExtension 13.2, iOS 13.2, *) {
        let _ = (sharedContext.accountManager.transaction { transaction -> Bool in
            if case .none = transaction.getAccessChallengeData() {
                return true
            } else {
                return false
            }
        }
        |> mapToSignal { unlocked -> Signal<([(EngineRawPeer, SendMessageIntentSubject, UIImage?)], [EnginePeer.Id: String]), NoError> in
            if unlocked {
                return sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.intentsSettings])
                |> take(1)
                |> mapToSignal { sharedData -> Signal<[(EngineRawPeer, SendMessageIntentSubject)], NoError> in
                    let settings = sharedData.entries[ApplicationSpecificSharedDataKeys.intentsSettings]?.get(IntentsSettings.self) ?? IntentsSettings.defaultSettings
                    if let accountId = settings.account, accountId != account.peerId {
                        return .single([])
                    }
                    if case .chat = intentContext, settings.onlyShared {
                        return .single([])
                    }
                    
                    return TelegramEngine(account: account).data.get(
                        EngineDataMap(peerIds.map(TelegramEngine.EngineData.Item.Peer.Peer.init)),
                        EngineDataMap(peerIds.map(TelegramEngine.EngineData.Item.Peer.IsContact.init)),
                        EngineDataMap(peerIds.map(TelegramEngine.EngineData.Item.Messages.ChatListGroup.init))
                    )
                    |> map { peerMap, isContactMap, chatListGroupMap -> [(EngineRawPeer, SendMessageIntentSubject)] in
                        var peers: [(EngineRawPeer, SendMessageIntentSubject)] = []
                        for peerId in peerIds {
                            if peerId.namespace != Namespaces.Peer.SecretChat, let maybePeer = peerMap[peerId], let peer = maybePeer {
                                var subject: SendMessageIntentSubject?
                                let chatListGroup = chatListGroupMap[peerId]
                                if chatListGroup == .archive {
                                    continue
                                }
                                if peerId.namespace == Namespaces.Peer.CloudUser {
                                    if peerId == account.peerId {
                                        if !settings.savedMessages {
                                            continue
                                        }
                                        subject = .savedMessages
                                    } else if let isContact = isContactMap[peerId], isContact {
                                        if !settings.contacts {
                                            continue
                                        }
                                        subject = .contact
                                    } else {
                                        if !settings.privateChats {
                                            continue
                                        }
                                        subject = .privateChat
                                    }
                                } else if peerId.namespace == Namespaces.Peer.CloudGroup {
                                    if !settings.groups {
                                         continue
                                    }
                                    subject = .group
                                } else if case let .channel(peer) = peer {
                                    if case .group = peer.info {
                                        if !settings.groups {
                                            continue
                                        }
                                        subject = .group
                                    } else {
                                        continue
                                    }
                                } else {
                                    continue
                                }
                                
                                if let subject = subject {
                                    peers.append((peer._asPeer(), subject))
                                }
                            }
                        }
                        return peers
                    }
                }
                |> mapToSignal { peers -> Signal<[(EngineRawPeer, SendMessageIntentSubject, UIImage?)], NoError> in
                    var signals: [Signal<(EngineRawPeer, SendMessageIntentSubject, UIImage?), NoError>] = []
                    for (peer, subject) in peers {
                        if peer.id == account.peerId {
                            signals.append(.single((peer, subject, savedMessagesAvatar)))
                        } else {
                            let peerAndAvatar = (peerAvatarImage(account: account, peerReference: PeerReference(peer), authorOfMessage: nil, representation: peer.smallProfileImage, clipStyle: .none) ?? .single(nil))
                            |> map { imageVersions -> (EngineRawPeer, SendMessageIntentSubject, UIImage?) in
                                var avatarImage: UIImage?
                                if let image = imageVersions?.0 {
                                    avatarImage = image
                                } else {
                                    let avatarFont = avatarPlaceholderFont(size: 26.0)
                                    let size = CGSize(width: 60.0, height: 60.0)
                                    if let image = generateImage(size, rotatedContext: { size, context in
                                        context.clear(CGRect(origin: CGPoint(), size: size))
                                        
                                        drawPeerAvatarLetters(context: context, size: CGSize(width: size.width, height: size.height), font: avatarFont, letters: peer.displayLetters, peerId: peer.id, nameColor: peer.nameColor)
                                    })?.withRenderingMode(.alwaysOriginal) {
                                        avatarImage = image
                                    }
                                }
                                return (peer, subject, avatarImage)
                            }
                            signals.append(peerAndAvatar)
                        }
                    }
                    return combineLatest(signals)
                }
                |> mapToSignal { peers -> Signal<([(EngineRawPeer, SendMessageIntentSubject, UIImage?)], [EnginePeer.Id: String]), NoError> in
                    // Contacts only: deleting a contact leaves its import record, and so its device contact, behind.
                    let contactPeerIds = peers.compactMap { peer, subject, _ -> EnginePeer.Id? in
                        return subject == .contact ? peer.id : nil
                    }
                    return TelegramEngine(account: account).contacts.findLocalContactIdentifiers(peerIds: contactPeerIds)
                    |> map { localContactIdentifiers in
                        return (peers, localContactIdentifiers)
                    }
                }
            } else {
                return .single(([], [:]))
            }
        }
        |> deliverOnMainQueue).start(next: { peers, localContactIdentifiers in
            let presentationData = sharedContext.currentPresentationData.with { $0 }
            
            for (peer, subject, avatarImage) in peers {
                let displayTitle: String
                var nameComponents = PersonNameComponents()
                
                if let peer = peer as? TelegramUser {
                    if peer.botInfo != nil || peer.flags.contains(.isSupport) {
                        continue
                    }
                    
                    if peer.id == account.peerId {
                        displayTitle = presentationData.strings.DialogList_SavedMessages
                        nameComponents.givenName = displayTitle
                    } else {
                        displayTitle = EnginePeer(peer).displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
                        nameComponents.givenName = peer.firstName
                        nameComponents.familyName = peer.lastName
                    }
                } else {
                    displayTitle = EnginePeer(peer).compactDisplayTitle
                    nameComponents.givenName = displayTitle
                }
                
                var personImage: INImage?
                if let avatarImage = avatarImage, let avatarImageData = avatarImage.jpegData(compressionQuality: 0.8) {
                    personImage = INImage(imageData: avatarImageData)
                }
                
                let recipient = sendMessageIntentRecipient(
                    peerId: peer.id,
                    displayTitle: displayTitle,
                    nameComponents: nameComponents,
                    image: personImage,
                    localContactIdentifier: localContactIdentifiers[peer.id]
                )
               
                let intent = INSendMessageIntent(recipients: [recipient], outgoingMessageType: .outgoingMessageText, content: nil, speakableGroupName: INSpeakableString(spokenPhrase: displayTitle), conversationIdentifier: "tg\(peer.id.toInt64())", serviceName: nil, sender: nil, attachments: nil)
                let interaction = INInteraction(intent: intent, response: nil)
                interaction.direction = .outgoing
                interaction.groupIdentifier = "sendMessage_\(peer.id.toInt64())"
                interaction.donate { error in
                    if let error = error {
                        print(error)
                    }
                }
                // The app's only: an extension's records would sit in its own defaults, which nothing reads and no
                // logout clears.
                if subject == .contact && sharedContext.applicationBindings.isMainApp {
                    let kind: ContactIntentDonationKind
                    switch intentContext {
                    case .chat:
                        kind = .sendMessage
                    case .share:
                        kind = .shareMessage
                    }
                    ContactIntentDonationLedger.shared.recordDonation(kind: kind, accountPeerId: account.peerId, peerId: peer.id, localContactIdentifier: localContactIdentifiers[peer.id])
                }
            }
        })
    }
}

/// An outgoing call to `peerId`, naming the device contact contact sync imported the user from, so that the
/// Contacts app's Call button offers Telegram for that contact. Calls are the main app's (CallKit), so its record is
/// too.
public func donateStartCallIntent(accountPeerId: EnginePeer.Id, peerId: EnginePeer.Id, displayTitle: String, localContactIdentifier: String?) {
    let handle = INPersonHandle(value: "tg\(peerId.id._internalGetInt64Value())", type: .unknown)
    let contact = INPerson(personHandle: handle, nameComponents: nil, displayName: displayTitle, image: nil, contactIdentifier: localContactIdentifier, customIdentifier: "tg\(peerId.id._internalGetInt64Value())")
    
    let intent = INStartCallIntent(callRecordFilter: nil, callRecordToCallBack: nil, audioRoute: .unknown, destinationType: .normal, contacts: [contact], callCapability: .audioCall)
    
    let interaction = INInteraction(intent: intent, response: nil)
    interaction.direction = .outgoing
    interaction.donate { _ in
    }
    ContactIntentDonationLedger.shared.recordDonation(kind: .startCall, accountPeerId: accountPeerId, peerId: peerId, localContactIdentifier: localContactIdentifier)
}

/// The time between two donations of a refresh: a whole address book saved again (an account's contacts synced
/// anew) brings up to the ledger's 256 at once, each with an avatar to draw and encode.
private let contactIntentDonationRefreshSpacing: Double = 0.25

/// Makes this account's message and call donations again for the users whose device contact changed since (a card
/// deleted and saved again gets a new identifier), so that the Contacts app keeps offering Telegram under Message
/// and Call for that card (#347). Only users the app donated for (`ContactIntentDonationLedger`), after each contact
/// sync that changed a card and the account's first sync of each launch (contact sync runs for the primary account,
/// once it has caught up), once the syncs have settled for a few seconds, off the main thread, one donation every
/// `contactIntentDonationRefreshSpacing` (a newer sync starts over from the ledger). None starts after the account
/// logs out, but a message donation already started records when it completes, as one from a send does, so a
/// logout can leave a record behind (it only makes that donation again if the account logs in again).
/// The message donation applies the intents settings again; a donation that does not happen keeps its record, so it
/// is tried again on the next such sync. A user the refresh finds no longer a contact loses the message records: their
/// messages name no card.
public func refreshContactIntentDonations(account: Account, sharedContext: SharedAccountContext) -> Disposable {
    let queue = Queue()
    let engine = TelegramEngine(account: account)
    let accountId = account.id
    // The logout clears the account's records (`AppDelegate`): a refresh still running then would write them again.
    // This stops it from starting more donations.
    let isLoggedIn: Signal<Bool, NoError> = combineLatest(
        sharedContext.activeAccountContexts
        |> map { contexts -> Bool in
            return contexts.accounts.contains(where: { $0.0 == accountId })
        },
        account.loggedOut
    )
    |> map { isListed, loggedOut -> Bool in
        return isListed && !loggedOut
    }
    |> distinctUntilChanged
    return (combineLatest(engine.contacts.localContactIdentifierUpdates(), isLoggedIn)
    |> mapToSignal { localContactIdentifiers, isLoggedIn -> Signal<Never, NoError> in
        if !isLoggedIn {
            return .complete()
        }
        let refresh: Signal<Never, NoError> = deferred {
            return contactIntentDonationRefresh(account: account, sharedContext: sharedContext, engine: engine, localContactIdentifiers: localContactIdentifiers, queue: queue)
        }
        return Signal<Never, NoError>.complete()
        |> delay(2.0, queue: queue)
        |> then(refresh)
    }).start()
}

private func contactIntentDonationRefresh(account: Account, sharedContext: SharedAccountContext, engine: TelegramEngine, localContactIdentifiers: [EnginePeer.Id: [String]], queue: Queue) -> Signal<Never, NoError> {
    let ledger = ContactIntentDonationLedger.shared
    let records = ledger.refreshes(accountPeerId: account.peerId, localContactIdentifiers: localContactIdentifiers)
    if records.isEmpty {
        return .complete()
    }
    var peerIds: [EnginePeer.Id] = []
    for record in records {
        let peerId = EnginePeer.Id(record.peerId)
        if !peerIds.contains(peerId) {
            peerIds.append(peerId)
        }
    }
    return engine.data.get(
        EngineDataMap(peerIds.map(TelegramEngine.EngineData.Item.Peer.Peer.init)),
        EngineDataMap(peerIds.map(TelegramEngine.EngineData.Item.Peer.IsContact.init))
    )
    |> deliverOn(queue)
    |> mapToSignal { peers, isContacts -> Signal<Never, NoError> in
        var steps: [() -> Void] = []
        for record in records {
            let peerId = EnginePeer.Id(record.peerId)
            switch record.kind {
            case .sendMessage, .shareMessage:
                guard let isContact = isContacts[peerId], isContact else {
                    ledger.removeDonations(kinds: [record.kind], peerId: peerId, accountPeerId: account.peerId)
                    continue
                }
                let intentContext: SendMessageIntentContext = record.kind == .shareMessage ? .share : .chat
                // One peer at a time, as a send does: a batch donates every peer again whenever any of its avatars
                // loads.
                steps.append({
                    donateSendMessageIntent(account: account, sharedContext: sharedContext, intentContext: intentContext, peerIds: [peerId])
                })
            case .startCall:
                guard let maybePeer = peers[peerId], let peer = maybePeer else {
                    continue
                }
                let localContactIdentifier = localContactIdentifiers[peerId]?.first
                steps.append({
                    donateStartCallIntent(accountPeerId: account.peerId, peerId: peerId, displayTitle: peer.debugDisplayTitle, localContactIdentifier: localContactIdentifier)
                })
            }
        }
        return pacedContactIntentDonations(steps, spacing: contactIntentDonationRefreshSpacing, queue: queue)
    }
}

/// `steps` on `queue`, the first at once and each next one `spacing` later; disposing cancels those not started. One
/// repeating timer: a dispatch timer that fell behind (the app suspended) fires once, not once per step it owes, so a
/// resumed app does not get the rest of the run at once.
private func pacedContactIntentDonations(_ steps: [() -> Void], spacing: Double, queue: Queue) -> Signal<Never, NoError> {
    return Signal { subscriber in
        if steps.isEmpty {
            subscriber.putCompletion()
            return EmptyDisposable
        }
        // Steps and the timer run on `queue` only, which serializes them with the invalidate below.
        let isDisposed = Atomic<Bool>(value: false)
        var nextIndex = 1
        let timer = SwiftSignalKit.Timer(timeout: spacing, repeat: true, completion: { timer in
            // A fire already due when the run was disposed, ahead of the queued invalidate.
            if isDisposed.with({ $0 }) {
                timer.invalidate()
                return
            }
            let index = nextIndex
            nextIndex += 1
            if index < steps.count {
                steps[index]()
            }
            if index >= steps.count - 1 {
                timer.invalidate()
                subscriber.putCompletion()
            }
        }, queue: queue)
        queue.async {
            if isDisposed.with({ $0 }) {
                return
            }
            steps[0]()
            if steps.count == 1 {
                subscriber.putCompletion()
            } else {
                timer.start()
            }
        }
        return ActionDisposable {
            let _ = isDisposed.swap(true)
            // After the start above, if it is still to run.
            queue.async {
                timer.invalidate()
            }
        }
    }
}

public func deleteSendMessageIntents(peerId: EnginePeer.Id) {
    if #available(iOS 10.0, *) {
        INInteraction.delete(with: "sendMessage_\(peerId.toInt64())")
    }
    ContactIntentDonationLedger.shared.removeDonations(kinds: [.sendMessage, .shareMessage], peerId: peerId)
}

public func deleteAllSendMessageIntents() {
    if #available(iOS 10.0, *) {
        INInteraction.deleteAll()
    }
    // Every donation is gone, the calls' too.
    ContactIntentDonationLedger.shared.removeAll()
}
