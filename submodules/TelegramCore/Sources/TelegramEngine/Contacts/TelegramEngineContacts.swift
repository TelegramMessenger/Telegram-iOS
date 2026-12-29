import Foundation
import SwiftSignalKit
import Postbox

public extension TelegramEngine {
    final class Contacts {
        private let account: Account

        init(account: Account) {
            self.account = account
        }

        public func deleteContactPeerInteractively(peerId: PeerId) -> Signal<Never, NoError> {
            return self.deleteContactPeerInteractivelyWithResult(peerId: peerId) |> ignoreValues
        }

        public func deleteContactPeerInteractivelyWithResult(peerId: EnginePeer.Id) -> Signal<Bool, NoError> {
            return _internal_deleteContactPeerInteractively(account: self.account, peerId: peerId)
        }

        public func deleteContacts(peerIds: [PeerId]) -> Signal<Never, NoError> {
            return _internal_deleteContacts(account: self.account, peerIds: peerIds)
        }

        public func deleteAllContacts() -> Signal<Never, NoError> {
            return _internal_deleteAllContacts(account: self.account)
        }

        public func resetSavedContacts() -> Signal<Void, NoError> {
            return _internal_resetSavedContacts(network: self.account.network)
        }

        public func updateContactName(peerId: PeerId, firstName: String, lastName: String) -> Signal<Void, UpdateContactNameError> {
            return _internal_updateContactName(account: self.account, peerId: peerId, firstName: firstName, lastName: lastName)
        }

        public func updateContactPhoto(peerId: PeerId, resource: EngineMediaResource?, videoResource: EngineMediaResource?, videoStartTimestamp: Double?, markup: UploadPeerPhotoMarkup?, mode: SetCustomPeerPhotoMode, mapResourceToAvatarSizes: @escaping (EngineMediaResource, [TelegramMediaImageRepresentation]) -> Signal<[Int: Data], NoError>) -> Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError> {
            return _internal_updateContactPhoto(account: self.account, peerId: peerId, resource: resource?._asResource(), videoResource: videoResource?._asResource(), videoStartTimestamp: videoStartTimestamp, markup: markup, mode: mode, mapResourceToAvatarSizes: { rawResource, representations in
                return mapResourceToAvatarSizes(EngineMediaResource(rawResource), representations)
            })
        }
        
        public func updateContactNote(peerId: PeerId, text: String, entities: [MessageTextEntity]) -> Signal<Never, UpdateContactNoteError> {
            return _internal_updateContactNote(account: self.account, peerId: peerId, text: text, entities: entities)
        }
        
        public func deviceContactsImportedByCount(contacts: [(String, [DeviceContactNormalizedPhoneNumber])]) -> Signal<[String: Int32], NoError> {
            return _internal_deviceContactsImportedByCount(postbox: self.account.postbox, contacts: contacts)
        }

        public func importContact(firstName: String, lastName: String, phoneNumber: String, noteText: String, noteEntities: [MessageTextEntity]) -> Signal<PeerId?, NoError> {
            return _internal_importContact(account: self.account, firstName: firstName, lastName: lastName, phoneNumber: phoneNumber, noteText: noteText, noteEntities: noteEntities)
        }

        public func addContactInteractively(peerId: PeerId, firstName: String, lastName: String, phoneNumber: String, noteText: String, noteEntities: [MessageTextEntity], addToPrivacyExceptions: Bool) -> Signal<Never, AddContactError> {
            return _internal_addContactInteractively(account: self.account, peerId: peerId, firstName: firstName, lastName: lastName, phoneNumber: phoneNumber, noteText: noteText, noteEntities: noteEntities, addToPrivacyExceptions: addToPrivacyExceptions)
        }

        public func acceptAndShareContact(peerId: PeerId) -> Signal<Never, AcceptAndShareContactError> {
            return _internal_acceptAndShareContact(account: self.account, peerId: peerId)
        }

        public func searchRemotePeers(query: String, scope: TelegramSearchPeersScope = .everywhere) -> Signal<([FoundPeer], [FoundPeer]), NoError> {
            return _internal_searchPeers(accountPeerId: self.account.peerId, postbox: self.account.postbox, network: self.account.network, query: query, scope: scope)
        }

        public func searchLocalPeers(query: String, scope: TelegramSearchPeersScope = .everywhere, predicate: ChatListFilterPredicate? = nil) -> Signal<[EngineRenderedPeer], NoError> {
            return self.account.postbox.searchPeers(query: query, predicate: predicate)
            |> map { peers in
                switch scope {
                case .everywhere:
                    return peers.map(EngineRenderedPeer.init)
                case .channels:
                    return peers.filter { peer in
                        if let channel = peer.peer as? TelegramChannel, case .broadcast = channel.info {
                            return true
                        } else {
                            return false
                        }
                    }.map(EngineRenderedPeer.init)
                case .groups:
                    return peers.filter { item in
                        if let channel = item.peer as? TelegramChannel, case .group = channel.info {
                            return true
                        } else if item.peer is TelegramGroup {
                            return true
                        } else {
                            return false
                        }
                    }.map(EngineRenderedPeer.init)
                case .privateChats:
                    return peers.filter { item in
                        if item.peer is TelegramUser {
                            return true
                        } else {
                            return false
                        }
                    }.map(EngineRenderedPeer.init)
                case .bots:
                    return peers.filter { item in
                        if let user = item.peer as? TelegramUser, user.botInfo != nil {
                            return true
                        } else {
                            return false
                        }
                    }.map(EngineRenderedPeer.init)
                case .globalPosts:
                    return []
                }
            }
        }

        public func searchContacts(query: String) -> Signal<([EnginePeer], [EnginePeer.Id: EnginePeer.Presence]), NoError> {
            return self.account.postbox.searchContacts(query: query)
            |> map { peers, presences in
                return (peers.map(EnginePeer.init), presences.mapValues(EnginePeer.Presence.init))
            }
        }
        
        public func updateIsContactSynchronizationEnabled(isContactSynchronizationEnabled: Bool) -> Signal<Never, NoError> {
            return self.account.postbox.transaction { transaction -> Void in
                transaction.updatePreferencesEntry(key: PreferencesKeys.contactsSettings, { current in
                    var settings = current?.get(ContactsSettings.self) ?? ContactsSettings.defaultSettings
                    settings.synchronizeContacts = isContactSynchronizationEnabled
                    return PreferencesEntry(settings)
                })
            }
            |> ignoreValues
        }
        
        public func findPeerByLocalContactIdentifier(identifier: String) -> Signal<EnginePeer?, NoError> {
            return self.account.postbox.transaction { transaction -> EnginePeer? in
                var foundPeerId: PeerId?
                transaction.enumerateDeviceContactImportInfoItems({ _, value in
                    if let value = value as? TelegramDeviceContactImportedData {
                        switch value {
                        case let .imported(data, _, peerId):
                            if data.localIdentifiers.contains(identifier) {
                                if let peerId = peerId {
                                    foundPeerId = peerId
                                    return false
                                }
                            }
                        default:
                            break
                        }
                    }
                    return true
                })
                if let foundPeerId = foundPeerId {
                    return transaction.getPeer(foundPeerId).flatMap(EnginePeer.init)
                } else {
                    return nil
                }
            }
        }

        /// Every device contact each user was imported from, the one `findLocalContactIdentifiers` names first, after
        /// each contact sync that changed them (a device contact deleted and saved again gets a new identifier), so
        /// that what the app donated to the system can follow the contact. Nothing before the first sync: contact sync
        /// runs in the app only, after the account's catch-up.
        public func localContactIdentifierUpdates() -> Signal<[EnginePeer.Id: [String]], NoError> {
            return deviceContactLocalIdentifierUpdates(
                postbox: self.account.postbox,
                index: self.account.deviceContactLocalIdentifierIndex,
                importRecordsUpdated: self.account.contactSyncManager.importRecordsUpdated.signal()
            )
        }

        /// The device contact each peer was imported from by contact sync (its `CNContact`
        /// identifier), for the peers that have one: the reverse of `findPeerByLocalContactIdentifier`.
        /// Read from the account's index, which scans the import records only after they change.
        public func findLocalContactIdentifiers(peerIds: [EnginePeer.Id]) -> Signal<[EnginePeer.Id: String], NoError> {
            if peerIds.isEmpty {
                return .single([:])
            }
            let index = self.account.deviceContactLocalIdentifierIndex
            return self.account.postbox.transaction { transaction -> [EnginePeer.Id: String] in
                let localIdentifiers = index.localIdentifiers(transaction: transaction)
                var result: [EnginePeer.Id: String] = [:]
                for peerId in peerIds {
                    if let localIdentifier = localIdentifiers[peerId] {
                        result[peerId] = localIdentifier
                    }
                }
                return result
            }
        }
    }
}
