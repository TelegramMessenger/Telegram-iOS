import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import NetworkPrimitives

public final class TelegramBirthday: Codable, Equatable {
    private enum CodingKeys: String, CodingKey {
        case day
        case month
        case year
    }
    
    public let day: Int32
    public let month: Int32
    public let year: Int32?
    
    public init(day: Int32, month: Int32, year: Int32?) {
        self.day = day
        self.month = month
        self.year = year
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        
        self.day = try container.decode(Int32.self, forKey: .day)
        self.month = try container.decode(Int32.self, forKey: .month)
        self.year = try container.decodeIfPresent(Int32.self, forKey: .year)
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        
        try container.encode(self.day, forKey: .day)
        try container.encode(self.month, forKey: .month)
        try container.encodeIfPresent(self.year, forKey: .year)
    }
    
    public static func ==(lhs: TelegramBirthday, rhs: TelegramBirthday) -> Bool {
        if lhs === rhs {
            return true
        }
        
        if lhs.day != rhs.day {
            return false
        }
        if lhs.month != rhs.month {
            return false
        }
        if lhs.year != rhs.year {
            return false
        }
        
        return true
    }
}

extension TelegramBirthday {
    convenience init(apiBirthday: Api.Birthday) {
        switch apiBirthday {
        case let .birthday(birthdayData):
            let (_, day, month, year) = (birthdayData.flags, birthdayData.day, birthdayData.month, birthdayData.year)
            self.init(
                day: day,
                month: month,
                year: year
            )
        }
    }
    
    var apiBirthday: Api.Birthday {
        var flags: Int32 = 0
        if let _ = self.year {
            flags |= (1 << 0)
        }
        return .birthday(Api.Birthday.Cons_birthday(flags: flags, day: self.day, month: self.month, year: self.year))
    }
}

public enum UpdateBirthdayError {
    case generic
    case flood
}

private final class AccountBirthdayRequestDependencyTag: NetworkRequestDependencyTag {
    func shouldDependOn(other: NetworkRequestDependencyTag) -> Bool {
        return other is AccountBirthdayRequestDependencyTag
    }
}

func _internal_updateBirthday(account: Account, birthday: TelegramBirthday?) -> Signal<Never, UpdateBirthdayError> {
    var flags: Int32 = 0
    if let _ = birthday {
        flags |= (1 << 0)
    }
    let postbox = account.postbox
    let accountPeerId = account.peerId
    return account.network.request(Api.functions.account.updateBirthday(flags: flags, birthday: birthday?.apiBirthday), tag: AccountBirthdayRequestDependencyTag(), automaticFloodWait: false)
    |> mapError { error -> UpdateBirthdayError in
        if error.errorDescription.hasPrefix("FLOOD_WAIT") {
            return .flood
        } else {
            return .generic
        }
    }
    |> then(.fail(.generic))
    |> take(1)
    |> mapToSignal { result -> Signal<Never, UpdateBirthdayError> in
        guard case .boolTrue = result else { return .fail(.generic) }
        return postbox.transaction { transaction -> Void in
            transaction.updatePeerCachedData(peerIds: Set([accountPeerId]), update: { _, current in
                let current = current as? CachedUserData ?? CachedUserData()
                return current.withUpdatedBirthday(birthday)
            })
        }
        |> castError(UpdateBirthdayError.self)
        |> ignoreValues
    }
}

/// The contacts' birthdays of a `contacts.getBirthdays` answer, their users stored; nil for an answer of another kind.
private func storeContactBirthdays(transaction: Transaction, accountPeerId: PeerId, result: Api.contacts.ContactBirthdays) -> [EnginePeer.Id: TelegramBirthday]? {
    guard case let .contactBirthdays(contactBirthdaysData) = result else {
        return nil
    }
    let (contactBirthdays, users) = (contactBirthdaysData.contacts, contactBirthdaysData.users)
    updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: AccumulatedPeers(users: users))
    
    var birthdays: [EnginePeer.Id: TelegramBirthday] = [:]
    for contactBirthday in contactBirthdays {
        if case let .contactBirthday(contactBirthdayData) = contactBirthday {
            let (contactId, birthday) = (contactBirthdayData.contactId, contactBirthdayData.birthday)
            let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(contactId))
            if peerId == accountPeerId {
                continue
            }
            birthdays[peerId] = TelegramBirthday(apiBirthday: birthday)
        }
    }
    return birthdays
}

/// One refresh of the contacts' birthdays (launch sync time, Part 4b): `contacts.getBirthdays`, the users stored and the
/// birthdays handed to `apply` (the account's event hub), then the outcome; an error applies nothing.
func synchronizeContactBirthdaysOnce(postbox: Postbox, network: Network, accountPeerId: PeerId, apply: @escaping ([EnginePeer.Id: TelegramBirthday]) -> Void) -> Signal<RefreshOutcome, NoError> {
    return refreshAnswer(network.request(Api.functions.contacts.getBirthdays()))
    |> mapToSignal { answer -> Signal<RefreshOutcome, NoError> in
        switch answer {
        case let .error(error):
            return .single(refreshOutcome(failure: error))
        case let .value(result):
            return postbox.transaction { transaction -> RefreshOutcome in
                if let birthdays = storeContactBirthdays(transaction: transaction, accountPeerId: accountPeerId, result: result) {
                    apply(birthdays)
                }
                return .answered(nextMillis: nil)
            }
        }
    }
}

func managedContactBirthdays(stateManager: AccountStateManager) -> Signal<Never, NoError> {
    let poll = stateManager.network.request(Api.functions.contacts.getBirthdays())
    |> retryRequestIfNotFrozen
    |> mapToSignal { result -> Signal<Never, NoError> in
        guard let result else {
            return .complete()
        }
        return stateManager.postbox.transaction { transaction -> Void in
            if let birthdays = storeContactBirthdays(transaction: transaction, accountPeerId: stateManager.accountPeerId, result: result) {
                stateManager.modifyContactBirthdays({ _ in
                    return birthdays
                })
            }
        }
        |> ignoreValues
    }
    return (poll |> then(.complete() |> suspendAwareDelay(8.0 * 60.0 * 60.0, queue: Queue.concurrentDefaultQueue()))) |> restart
}
