import Foundation
import XCTest
import Postbox
import SwiftSignalKit
@testable import TelegramCore

/// The account's index from a user to the device contact contact sync imported it from, which a
/// message donation reads on every send to a contact (#347). One scan builds it and it is kept, but
/// never past a change of the import records.
final class DeviceContactLocalIdentifierIndexTests: XCTestCase {
    private var store: TestPostbox!
    private let juan = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1001))
    private let marie = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1002))

    override func setUpWithError() throws {
        try super.setUpWithError()
        self.store = try TestPostbox(name: "device-contact-local-identifier-index")
    }

    override func tearDownWithError() throws {
        self.store?.close()
        self.store = nil
        try super.tearDownWithError()
    }

    /// What contact sync leaves behind for a number it imported: keyed by the number as the
    /// device stores it, holding the user the server answered with.
    private func recordImport(of number: String, as peerId: PeerId?, localIdentifiers: [String]) {
        let normalizedNumber = DeviceContactNormalizedPhoneNumber(rawValue: number)
        let key = TelegramDeviceContactImportIdentifier.phoneNumber(normalizedNumber).key
        let data = ImportableDeviceContactData(firstName: "", lastName: "", localIdentifiers: localIdentifiers)
        self.store.transaction { transaction in
            transaction.setDeviceContactImportInfo(
                key,
                value: TelegramDeviceContactImportedData.imported(data: data, importedByCount: 0, peerId: peerId)
            )
        }
    }

    private func localIdentifiers(_ index: DeviceContactLocalIdentifierIndex) -> [PeerId: String]? {
        return self.store.transaction { transaction in
            return index.localIdentifiers(transaction: transaction)
        }
    }

    func testEachUserGetsTheDeviceContactItWasImportedFrom() {
        self.recordImport(of: "600 00 00 00", as: self.juan, localIdentifiers: ["juan-card"])
        self.recordImport(of: "+33 6 12 34 56 78", as: self.marie, localIdentifiers: ["marie-card", "marie-other"])
        self.recordImport(of: "+1 555 000 0000", as: nil, localIdentifiers: ["nobody"])

        XCTAssertEqual(self.localIdentifiers(DeviceContactLocalIdentifierIndex()), [
            self.juan: "juan-card",
            self.marie: "marie-card"
        ])
    }

    /// A user imported from two numbers gets the smaller device contact, not the first record's (key order).
    func testUserImportedFromTwoNumbersGetsTheSmallestCard() {
        self.recordImport(of: "+34 600 00 00 00", as: self.juan, localIdentifiers: ["juan-work"])
        self.recordImport(of: "600 00 00 00", as: self.juan, localIdentifiers: ["juan-home"])

        XCTAssertEqual(self.localIdentifiers(DeviceContactLocalIdentifierIndex()), [self.juan: "juan-home"])
    }

    /// A number saved on two cards: contact sync keeps a different subset of them from one launch to the next (it
    /// collects them while walking a dictionary), but always the smallest, which is the card the index names, so a
    /// donation keeps naming the same card across launches.
    func testNumberOnTwoCardsNamesTheSameCardWhicheverSubsetASyncKept() {
        let index = DeviceContactLocalIdentifierIndex()
        self.recordImport(of: "600 00 00 00", as: self.juan, localIdentifiers: ["juan-b", "juan-a"])
        XCTAssertEqual(self.localIdentifiers(index), [self.juan: "juan-a"])
        XCTAssertEqual(self.allLocalIdentifiers(index), [self.juan: ["juan-a", "juan-b"]])

        self.recordImport(of: "600 00 00 00", as: self.juan, localIdentifiers: ["juan-a"])
        XCTAssertEqual(self.localIdentifiers(index), [self.juan: "juan-a"])
        XCTAssertEqual(self.allLocalIdentifiers(index), [self.juan: ["juan-a"]])
    }

    /// The index is kept between lookups; each write to the records, and clearing them ("Delete
    /// Synced Contacts"), must show in the next one.
    func testKeptIndexFollowsTheImportRecords() {
        let index = DeviceContactLocalIdentifierIndex()
        self.recordImport(of: "600 00 00 00", as: self.juan, localIdentifiers: ["juan-card"])
        XCTAssertEqual(self.localIdentifiers(index), [self.juan: "juan-card"])

        self.recordImport(of: "+33 6 12 34 56 78", as: self.marie, localIdentifiers: ["marie-card"])
        XCTAssertEqual(self.localIdentifiers(index), [self.juan: "juan-card", self.marie: "marie-card"])

        self.recordImport(of: "600 00 00 00", as: self.juan, localIdentifiers: ["juan-new-card"])
        XCTAssertEqual(self.localIdentifiers(index), [self.juan: "juan-new-card", self.marie: "marie-card"])

        self.store.transaction { transaction in
            transaction.clearDeviceContactImportInfoIdentifiers()
        }
        XCTAssertEqual(self.localIdentifiers(index), [:])
    }

    /// The index rebuilds only when the records' version moves, so reads (the index's own included) must leave it
    /// alone, while a write and the clear move it. This is what keeps a send from scanning the records.
    func testOnlyWritesMoveTheImportRecordsVersion() {
        let index = DeviceContactLocalIdentifierIndex()
        self.recordImport(of: "600 00 00 00", as: self.juan, localIdentifiers: ["juan-card"])
        let afterWrite = self.store.transaction { $0.getDeviceContactImportInfoVersion() }
        XCTAssertEqual(self.localIdentifiers(index), [self.juan: "juan-card"])
        XCTAssertEqual(self.localIdentifiers(index), [self.juan: "juan-card"])
        let afterReads = self.store.transaction { $0.getDeviceContactImportInfoVersion() }
        XCTAssertEqual(afterReads, afterWrite)

        self.recordImport(of: "+33 6 12 34 56 78", as: self.marie, localIdentifiers: ["marie-card"])
        let afterSecondWrite = self.store.transaction { $0.getDeviceContactImportInfoVersion() }
        XCTAssertNotEqual(afterSecondWrite, afterReads)

        self.store.transaction { transaction in
            transaction.clearDeviceContactImportInfoIdentifiers()
        }
        let afterClear = self.store.transaction { $0.getDeviceContactImportInfoVersion() }
        XCTAssertNotEqual(afterClear, afterSecondWrite)
    }

    private func allLocalIdentifiers(_ index: DeviceContactLocalIdentifierIndex) -> [PeerId: [String]]? {
        return self.store.transaction { transaction in
            return index.allLocalIdentifiers(transaction: transaction)
        }
    }

    /// Every card of each user, once each and in identifier order, the first being the one `localIdentifiers` names:
    /// a number saved on several cards, and a user imported from several numbers.
    func testEveryCardOfAUserIsListedSmallestFirst() {
        self.recordImport(of: "+34 600 00 00 00", as: self.juan, localIdentifiers: ["juan-work", "juan-international"])
        self.recordImport(of: "600 00 00 00", as: self.juan, localIdentifiers: ["juan-national", "juan-work"])
        self.recordImport(of: "+33 6 12 34 56 78", as: self.marie, localIdentifiers: [])
        let index = DeviceContactLocalIdentifierIndex()

        XCTAssertEqual(self.allLocalIdentifiers(index), [self.juan: ["juan-international", "juan-national", "juan-work"]])
        XCTAssertEqual(self.localIdentifiers(index), [self.juan: "juan-international"])
    }

    /// What the donations follow (`localContactIdentifierUpdates`): every user's cards after each contact sync that
    /// changed them. Nothing is read before the first sync (the scan stays off the account's launch); a card deleted
    /// and saved again is imported under a new identifier; a sync that changed nothing emits nothing.
    func testUpdatesFollowACardSavedAgainAfterEachSync() {
        let index = DeviceContactLocalIdentifierIndex()
        let syncs = ValuePipe<Void>()
        let emitted = Atomic<[[PeerId: [String]]]>(value: [])
        self.recordImport(of: "600 00 00 00", as: self.juan, localIdentifiers: ["juan-card"])

        let disposable = deviceContactLocalIdentifierUpdates(postbox: self.store.postbox, index: index, importRecordsUpdated: syncs.signal()).start(next: { value in
            let _ = emitted.modify { $0 + [value] }
        })
        defer {
            disposable.dispose()
        }
        // A transaction runs after the ones queued before it, the updates' reads included.
        func settle() {
            self.store.transaction { _ in }
        }
        settle()
        XCTAssertEqual(emitted.with { $0 }, [])

        // The launch's first sync.
        syncs.putNext(Void())
        settle()
        XCTAssertEqual(emitted.with { $0 }, [[self.juan: ["juan-card"]]])

        // Deleted from the address book: the sync drops its record.
        self.store.transaction { transaction in
            transaction.setDeviceContactImportInfo(TelegramDeviceContactImportIdentifier.phoneNumber(DeviceContactNormalizedPhoneNumber(rawValue: "600 00 00 00")).key, value: nil)
        }
        syncs.putNext(Void())
        settle()
        // Saved again: a new card for the same number.
        self.recordImport(of: "600 00 00 00", as: self.juan, localIdentifiers: ["juan-new-card"])
        syncs.putNext(Void())
        settle()
        syncs.putNext(Void())
        settle()

        XCTAssertEqual(emitted.with { $0 }, [
            [self.juan: ["juan-card"]],
            [:],
            [self.juan: ["juan-new-card"]]
        ])
    }
}
