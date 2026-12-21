import Foundation
import XCTest
import TelegramCore
@testable import TelegramIntents

/// Which message and call donations the app makes again when a user's device contact changes: a card deleted and
/// saved again gets a new identifier, which the donations made before do not name, so the Contacts app stops
/// offering Telegram under Message and Call for it (#347).
final class ContactIntentDonationsTests: XCTestCase {
    private let account = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(1))
    private let otherAccount = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(2))
    private let kate = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(1001))
    private let john = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(1002))

    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        self.suiteName = "ContactIntentDonationsTests-\(UUID().uuidString)"
        self.defaults = UserDefaults(suiteName: self.suiteName)
    }

    override func tearDown() {
        self.defaults.removePersistentDomain(forName: self.suiteName)
        self.defaults = nil
        super.tearDown()
    }

    private func record(_ kind: ContactIntentDonationKind, _ peerId: EnginePeer.Id, _ localContactIdentifier: String?, account: EnginePeer.Id? = nil) -> ContactIntentDonationRecord {
        return ContactIntentDonationRecord(kind: kind, accountPeerId: (account ?? self.account).toInt64(), peerId: peerId.toInt64(), localContactIdentifier: localContactIdentifier, timestamp: 0.0)
    }

    // MARK: - Selection

    func testUserWhoseCardWasSavedAgainIsDonatedAgain() {
        let records = [self.record(.sendMessage, self.kate, "kate-old"), self.record(.sendMessage, self.john, "john-card")]

        let refreshes = contactIntentDonationsToRefresh(records: records, accountPeerId: self.account, localContactIdentifiers: [
            self.kate: ["kate-new"],
            self.john: ["john-card"]
        ])

        XCTAssertEqual(refreshes, [self.record(.sendMessage, self.kate, "kate-old")])
    }

    func testCallDonationsFollowTheCardAsMessagesDo() {
        let records = [self.record(.sendMessage, self.kate, "kate-old"), self.record(.startCall, self.kate, "kate-old")]

        let refreshes = contactIntentDonationsToRefresh(records: records, accountPeerId: self.account, localContactIdentifiers: [self.kate: ["kate-new"]])

        XCTAssertEqual(refreshes.map(\.kind), [.sendMessage, .startCall])
    }

    /// Deleting the card and saving it again reaches contact sync as two changes: nothing is donated while the user
    /// has no card, and the new card is donated once it appears.
    func testUserWithoutACardNowIsNotDonatedUntilTheNewCardAppears() {
        let records = [self.record(.sendMessage, self.kate, "kate-old")]

        XCTAssertEqual(contactIntentDonationsToRefresh(records: records, accountPeerId: self.account, localContactIdentifiers: [:]), [])
        XCTAssertEqual(contactIntentDonationsToRefresh(records: records, accountPeerId: self.account, localContactIdentifiers: [self.kate: ["kate-new"]]).count, 1)
    }

    /// A donation made before the card was saved, or before the donations named cards at all, names none.
    func testDonationThatNamedNoCardIsDonatedOnceTheUserHasOne() {
        let records = [self.record(.sendMessage, self.kate, nil)]

        XCTAssertEqual(contactIntentDonationsToRefresh(records: records, accountPeerId: self.account, localContactIdentifiers: [self.kate: ["kate-card"]]).count, 1)
    }

    func testAnotherAccountsDonationsAreLeftToThatAccount() {
        let records = [self.record(.sendMessage, self.kate, "kate-old", account: self.otherAccount)]

        XCTAssertEqual(contactIntentDonationsToRefresh(records: records, accountPeerId: self.account, localContactIdentifiers: [self.kate: ["kate-new"]]), [])
    }

    func testUsersTheAppNeverDonatedForAreNotDonated() {
        XCTAssertEqual(contactIntentDonationsToRefresh(records: [], accountPeerId: self.account, localContactIdentifiers: [self.kate: ["kate-card"]]), [])
    }

    /// A number saved on several cards keeps a different subset of them from one launch to the next: a donation naming
    /// any card still listed is not made again, one naming none of them is.
    func testUserOnSeveralCardsIsDonatedAgainOnlyWhenTheNamedCardIsGone() {
        let records = [self.record(.sendMessage, self.kate, "kate-home")]

        XCTAssertEqual(contactIntentDonationsToRefresh(records: records, accountPeerId: self.account, localContactIdentifiers: [self.kate: ["kate-work", "kate-home"]]), [])
        XCTAssertEqual(contactIntentDonationsToRefresh(records: records, accountPeerId: self.account, localContactIdentifiers: [self.kate: ["kate-work", "kate-new"]]).count, 1)
    }

    // MARK: - Ledger

    func testLedgerKeepsTheLatestDonationOfEachKindPerUser() {
        let ledger = ContactIntentDonationLedger(defaults: self.defaults)
        ledger.recordDonation(kind: .sendMessage, accountPeerId: self.account, peerId: self.kate, localContactIdentifier: "kate-old", timestamp: 1.0)
        ledger.recordDonation(kind: .startCall, accountPeerId: self.account, peerId: self.kate, localContactIdentifier: "kate-old", timestamp: 2.0)
        ledger.recordDonation(kind: .sendMessage, accountPeerId: self.account, peerId: self.kate, localContactIdentifier: "kate-new", timestamp: 3.0)

        XCTAssertEqual(ContactIntentDonationLedger(defaults: self.defaults).records, [
            ContactIntentDonationRecord(kind: .startCall, accountPeerId: self.account.toInt64(), peerId: self.kate.toInt64(), localContactIdentifier: "kate-old", timestamp: 2.0),
            ContactIntentDonationRecord(kind: .sendMessage, accountPeerId: self.account.toInt64(), peerId: self.kate.toInt64(), localContactIdentifier: "kate-new", timestamp: 3.0)
        ])
    }

    func testLedgerDropsTheOldestDonationsPastItsSize() {
        let ledger = ContactIntentDonationLedger(defaults: self.defaults, maxCount: 2)
        ledger.recordDonation(kind: .sendMessage, accountPeerId: self.account, peerId: self.kate, localContactIdentifier: "kate-card", timestamp: 1.0)
        ledger.recordDonation(kind: .startCall, accountPeerId: self.account, peerId: self.kate, localContactIdentifier: "kate-card", timestamp: 2.0)
        ledger.recordDonation(kind: .sendMessage, accountPeerId: self.account, peerId: self.john, localContactIdentifier: "john-card", timestamp: 3.0)

        XCTAssertEqual(ledger.records.map(\.timestamp), [2.0, 3.0])
    }

    /// Choosing the refreshes changes nothing: the donation, once made, writes its record again, so one that did not
    /// happen (the chat archived since, the intents settings asking for shared chats only) is chosen again.
    func testRefreshStaysUntilTheDonationIsMade() {
        let ledger = ContactIntentDonationLedger(defaults: self.defaults)
        ledger.recordDonation(kind: .sendMessage, accountPeerId: self.account, peerId: self.kate, localContactIdentifier: "kate-old")
        ledger.recordDonation(kind: .startCall, accountPeerId: self.account, peerId: self.john, localContactIdentifier: "john-card")
        let current = [self.kate: ["kate-new"], self.john: ["john-card"]]

        XCTAssertEqual(ledger.refreshes(accountPeerId: self.account, localContactIdentifiers: current).map(\.peerId), [self.kate.toInt64()])
        XCTAssertEqual(ledger.refreshes(accountPeerId: self.account, localContactIdentifiers: current).map(\.peerId), [self.kate.toInt64()])

        ledger.recordDonation(kind: .sendMessage, accountPeerId: self.account, peerId: self.kate, localContactIdentifier: "kate-new")
        XCTAssertEqual(ledger.refreshes(accountPeerId: self.account, localContactIdentifiers: current), [])
    }

    /// A refresh drops the message records of a user who is no longer a contact, that account's only.
    func testRemovingAnAccountsDonationsLeavesTheOtherAccounts() {
        let ledger = ContactIntentDonationLedger(defaults: self.defaults)
        ledger.recordDonation(kind: .sendMessage, accountPeerId: self.account, peerId: self.kate, localContactIdentifier: "kate-card")
        ledger.recordDonation(kind: .startCall, accountPeerId: self.account, peerId: self.kate, localContactIdentifier: "kate-card")
        ledger.recordDonation(kind: .sendMessage, accountPeerId: self.otherAccount, peerId: self.kate, localContactIdentifier: "kate-card")
        ledger.removeDonations(kinds: [.sendMessage], peerId: self.kate, accountPeerId: self.account)

        XCTAssertEqual(ledger.records.map { [$0.kind.rawValue, String($0.accountPeerId)] }, [
            [ContactIntentDonationKind.startCall.rawValue, String(self.account.toInt64())],
            [ContactIntentDonationKind.sendMessage.rawValue, String(self.otherAccount.toInt64())]
        ])
    }

    /// What the system no longer has (a chat's donations deleted, or all of them) is not donated again.
    func testDeletedDonationsAreNotDonatedAgain() {
        let ledger = ContactIntentDonationLedger(defaults: self.defaults)
        ledger.recordDonation(kind: .sendMessage, accountPeerId: self.account, peerId: self.kate, localContactIdentifier: "kate-old")
        ledger.recordDonation(kind: .startCall, accountPeerId: self.account, peerId: self.kate, localContactIdentifier: "kate-old")
        ledger.recordDonation(kind: .shareMessage, accountPeerId: self.account, peerId: self.kate, localContactIdentifier: "kate-old")
        ledger.removeDonations(kinds: [.sendMessage, .shareMessage], peerId: self.kate)

        XCTAssertEqual(ledger.refreshes(accountPeerId: self.account, localContactIdentifiers: [self.kate: ["kate-new"]]).map(\.kind), [.startCall])

        ledger.recordDonation(kind: .sendMessage, accountPeerId: self.account, peerId: self.john, localContactIdentifier: "john-old")
        ledger.removeAll()
        XCTAssertEqual(ledger.refreshes(accountPeerId: self.account, localContactIdentifiers: [self.john: ["john-new"]]), [])
    }

    /// While the intents settings ask for shared chats only, a chat's message donates nothing, so a shared message's
    /// donation is made again as a shared one.
    func testSharedMessageIsDonatedAgainAsShared() {
        let ledger = ContactIntentDonationLedger(defaults: self.defaults)
        ledger.recordDonation(kind: .shareMessage, accountPeerId: self.account, peerId: self.kate, localContactIdentifier: "kate-old")

        XCTAssertEqual(ledger.refreshes(accountPeerId: self.account, localContactIdentifiers: [self.kate: ["kate-new"]]).map(\.kind), [.shareMessage])
    }

    func testLoggedOutAccountsRecordsAreRemoved() {
        let ledger = ContactIntentDonationLedger(defaults: self.defaults)
        ledger.recordDonation(kind: .startCall, accountPeerId: self.otherAccount, peerId: self.kate, localContactIdentifier: "kate-card")
        ledger.recordDonation(kind: .startCall, accountPeerId: self.account, peerId: self.john, localContactIdentifier: "john-card")
        ledger.removeAll(accountPeerId: self.otherAccount)

        XCTAssertEqual(ContactIntentDonationLedger(defaults: self.defaults).records.map(\.accountPeerId), [self.account.toInt64()])
    }

    /// Every send to a chat donates: the same card within a day is not written again, another card is at once.
    func testRepeatedDonationsWriteOnlyWhatChanged() {
        let ledger = ContactIntentDonationLedger(defaults: self.defaults)
        ledger.recordDonation(kind: .sendMessage, accountPeerId: self.account, peerId: self.kate, localContactIdentifier: "kate-card", timestamp: 0.0)
        ledger.recordDonation(kind: .sendMessage, accountPeerId: self.account, peerId: self.kate, localContactIdentifier: "kate-card", timestamp: 60.0)
        XCTAssertEqual(ContactIntentDonationLedger(defaults: self.defaults).records.map(\.timestamp), [0.0])

        ledger.recordDonation(kind: .sendMessage, accountPeerId: self.account, peerId: self.kate, localContactIdentifier: "kate-card", timestamp: 2.0 * 24.0 * 60.0 * 60.0)
        XCTAssertEqual(ContactIntentDonationLedger(defaults: self.defaults).records.map(\.timestamp), [2.0 * 24.0 * 60.0 * 60.0])

        ledger.recordDonation(kind: .sendMessage, accountPeerId: self.account, peerId: self.kate, localContactIdentifier: "kate-new", timestamp: 2.0 * 24.0 * 60.0 * 60.0 + 1.0)
        XCTAssertEqual(ContactIntentDonationLedger(defaults: self.defaults).records.map(\.localContactIdentifier), ["kate-new"])
    }
}
