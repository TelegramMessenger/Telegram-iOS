import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// SIM binding Part 3: `auth.authorizationSignUpRequired`'s `sim_check_required` reaches the app. The sign-up state
/// keeps it, and the sign-up's own transaction sets the app's notice, which the app reads after the first frame.
final class SimBindSignUpTests: StateSyncTestCase {
    private struct Marker: Codable, Equatable {
        var value: Int32
    }

    private var noticeKey: NoticeEntryKey {
        let namespace = ValueBoxKey(length: 4)
        namespace.setInt32(0, value: 7)
        let key = ValueBoxKey(length: 4)
        key.setInt32(0, value: 102)
        return NoticeEntryKey(namespace: namespace, key: key)
    }

    private func roundTrip(_ contents: UnauthorizedAccountStateContents) -> UnauthorizedAccountStateContents {
        let encoder = PostboxEncoder()
        contents.encode(encoder)
        return UnauthorizedAccountStateContents(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())))
    }

    func testTheSignUpStateKeepsSimCheckRequired() {
        let contents: UnauthorizedAccountStateContents = .signUp(number: "919800000000", codeHash: "hash", firstName: "A", lastName: "B", termsOfService: nil, syncContacts: true, simCheckRequired: true)
        let decoded = self.roundTrip(contents)
        XCTAssertEqual(decoded, contents)
        guard case let .signUp(_, _, _, _, _, _, simCheckRequired) = decoded else {
            return XCTFail("not a sign-up state")
        }
        XCTAssertTrue(simCheckRequired)

        let without: UnauthorizedAccountStateContents = .signUp(number: "919800000000", codeHash: "hash", firstName: "A", lastName: "B", termsOfService: nil, syncContacts: true, simCheckRequired: false)
        XCTAssertNotEqual(without, contents)
        XCTAssertEqual(self.roundTrip(without), without)
    }

    func testAnOldSignUpStateReadsFalse() {
        // Part 2's keys only, as a build before this one saved it.
        let encoder = PostboxEncoder()
        encoder.encodeInt32(5, forKey: "v")
        encoder.encodeString("919800000000", forKey: "n")
        encoder.encodeString("hash", forKey: "h")
        encoder.encodeString("A", forKey: "f")
        encoder.encodeString("B", forKey: "l")
        encoder.encodeNil(forKey: "tos")
        encoder.encodeInt32(1, forKey: "syncContacts")
        let decoded = UnauthorizedAccountStateContents(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())))
        guard case let .signUp(number, codeHash, firstName, lastName, termsOfService, syncContacts, simCheckRequired) = decoded else {
            return XCTFail("not a sign-up state")
        }
        XCTAssertEqual(number, "919800000000")
        XCTAssertEqual(codeHash, "hash")
        XCTAssertEqual(firstName, "A")
        XCTAssertEqual(lastName, "B")
        XCTAssertNil(termsOfService)
        XCTAssertTrue(syncContacts)
        XCTAssertFalse(simCheckRequired)
    }

    func testTheSignUpFlagBit() {
        XCTAssertTrue(authorizationSignUpSimCheckRequired(flags: 1 << 1))
        XCTAssertTrue(authorizationSignUpSimCheckRequired(flags: (1 << 1) | (1 << 0)))
        XCTAssertFalse(authorizationSignUpSimCheckRequired(flags: 1 << 0))
        XCTAssertFalse(authorizationSignUpSimCheckRequired(flags: 0))
    }

    func testASignUpWithSimCheckSetsTheNotice() {
        let key = self.noticeKey
        let stored = self.fixture.wait(self.fixture.postbox.transaction { transaction -> Marker? in
            setSignUpSimCheckNotice(transaction: transaction, simCheckRequired: true, notice: {
                return CodableEntry(Marker(value: 1)).flatMap { (key, $0) }
            })
            return transaction.getNoticeEntry(key: key)?.get(Marker.self)
        })
        XCTAssertEqual(stored ?? nil, Marker(value: 1))
    }

    func testASignUpWithoutSimCheckSetsNone() {
        let key = self.noticeKey
        var asked = false
        let stored = self.fixture.wait(self.fixture.postbox.transaction { transaction -> Marker? in
            setSignUpSimCheckNotice(transaction: transaction, simCheckRequired: false, notice: {
                asked = true
                return CodableEntry(Marker(value: 1)).flatMap { (key, $0) }
            })
            return transaction.getNoticeEntry(key: key)?.get(Marker.self)
        })
        XCTAssertNil(stored ?? nil)
        XCTAssertFalse(asked)
    }
}
