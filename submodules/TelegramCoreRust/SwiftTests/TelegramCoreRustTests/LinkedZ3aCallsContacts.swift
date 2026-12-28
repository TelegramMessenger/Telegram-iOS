#if RUST_REFERENCE
import EncryptionProvider
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private final class Z3aBignum: NSObject, MTBignum {
    var value: [UInt8] = []
}

private func z3aNorm(_ bytes: [UInt8]) -> [UInt8] {
    Array(bytes.drop(while: { $0 == 0 }))
}

private final class Z3aBignumContext: NSObject, MTBignumContext {
    let power: ([UInt8]) -> [UInt8]

    init(power: @escaping ([UInt8]) -> [UInt8]) {
        self.power = power
    }

    private func read(_ number: MTBignum) -> [UInt8] {
        (number as! Z3aBignum).value
    }

    private func write(_ number: MTBignum, _ bytes: [UInt8]) {
        (number as! Z3aBignum).value = z3aNorm(bytes)
    }

    func create() -> MTBignum { Z3aBignum() }
    func clone(_ other: MTBignum) -> MTBignum {
        let r = Z3aBignum()
        r.value = self.read(other)
        return r
    }
    func setConstantTime(_ other: MTBignum) {}
    func assignWord(to bignum: MTBignum, value: UInt) {
        self.write(bignum, (0 ..< 8).reversed().map { UInt8(truncatingIfNeeded: value >> (UInt($0) * 8)) })
    }
    func assignHex(to bignum: MTBignum, value: String) { preconditionFailure() }
    func assignBin(to bignum: MTBignum, value: Data) {
        (bignum as! Z3aBignum).value = [UInt8](value)
    }
    func assignOne(to bignum: MTBignum) { self.write(bignum, [1]) }
    func assignZero(to bignum: MTBignum) { self.write(bignum, []) }
    func isOne(_ bignum: MTBignum) -> Bool { z3aNorm(self.read(bignum)) == [1] }
    func isZero(_ bignum: MTBignum) -> Bool { z3aNorm(self.read(bignum)).isEmpty }
    func getBin(_ bignum: MTBignum) -> Data { Data(self.read(bignum)) }
    func isPrime(_ bignum: MTBignum, numberOfChecks: Int32) -> Int32 { 1 }
    func compare(_ a: MTBignum, with b: MTBignum) -> Int32 {
        let lhs = z3aNorm(self.read(a))
        let rhs = z3aNorm(self.read(b))
        if lhs.count != rhs.count { return lhs.count < rhs.count ? -1 : 1 }
        if lhs == rhs { return 0 }
        return lhs.lexicographicallyPrecedes(rhs) ? -1 : 1
    }
    func modAdd(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { false }
    func modSub(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { false }
    func modMul(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { false }
    func modExp(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        (result as! Z3aBignum).value = self.power(self.read(a))
        return true
    }
    func add(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { false }
    func sub(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool {
        let lhs = z3aNorm(self.read(a))
        let rhs = z3aNorm(self.read(b))
        var output = lhs
        var borrow = 0
        for offset in 0 ..< output.count {
            var digit = Int(output[output.count - 1 - offset]) - borrow - (offset < rhs.count ? Int(rhs[rhs.count - 1 - offset]) : 0)
            borrow = digit < 0 ? 1 : 0
            if digit < 0 { digit += 256 }
            output[output.count - 1 - offset] = UInt8(digit)
        }
        self.write(result, output)
        return true
    }
    func mul(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { false }
    func exp(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool {
        let bits = z3aNorm(self.read(b)).reduce(0) { $0 * 256 + Int($1) }
        var output = [UInt8](repeating: 0, count: bits / 8 + 1)
        output[0] = 1 << (bits % 8)
        self.write(result, output)
        return true
    }
    func modInverse(into result: MTBignum, a: MTBignum, mod: MTBignum) -> Bool { false }
    func modWord(_ a: MTBignum, mod: UInt) -> UInt {
        self.read(a).reduce(UInt(0)) { ($0 * 256 + UInt($1)) % mod }
    }
    func rightShift1Bit(_ result: MTBignum, a: MTBignum) -> Bool {
        let bytes = z3aNorm(self.read(a))
        var out: [UInt8] = []
        var carry: UInt8 = 0
        for b in bytes {
            out.append((b >> 1) | carry)
            carry = (b & 1) << 7
        }
        self.write(result, out)
        return true
    }
    func rsaGetE(_ publicKey: MTRsaPublicKey) -> MTBignum { preconditionFailure() }
    func rsaGetN(_ publicKey: MTRsaPublicKey) -> MTBignum { preconditionFailure() }
}

private final class Z3aCallCrypto: NSObject, EncryptionProvider {
    let gb: [UInt8]
    let shared: [UInt8]

    init(gb: [UInt8], shared: [UInt8]) {
        self.gb = gb
        self.shared = shared
    }

    func createBignumContext() -> MTBignumContext {
        Z3aBignumContext { [gb, shared] base in
            if z3aNorm(base) == [3] { return gb }
            return shared
        }
    }
    func rsaEncrypt(withPublicKey publicKey: String, data: Data) -> Data? { nil }
    func rsaEncryptPKCS1OAEP(withPublicKey publicKey: String, data: Data) -> Data? { nil }
    func parseRSAPublicKey(_ publicKey: String) -> MTRsaPublicKey { preconditionFailure() }
    func macosRSAEncrypt(_ publicKey: String, data: Data) -> Data { preconditionFailure() }
}

private final class Z3aCallKeychain: NSObject, MTKeychain {
    private let lock = NSLock()
    private var values: [String: Any] = [:]

    func setObject(_ object: Any!, forKey aKey: String!, group: String!) {
        lock.lock()
        defer { lock.unlock() }
        values[group + "/" + aKey] = object
    }

    func dictionary(forKey aKey: String!, group: String!) -> [AnyHashable: Any]! {
        lock.lock()
        defer { lock.unlock() }
        return values[group + "/" + aKey] as? [AnyHashable: Any]
    }

    func number(forKey aKey: String!, group: String!) -> NSNumber! {
        lock.lock()
        defer { lock.unlock() }
        return values[group + "/" + aKey] as? NSNumber
    }

    func removeObject(forKey aKey: String!, group: String!) {
        lock.lock()
        defer { lock.unlock() }
        values.removeValue(forKey: group + "/" + aKey)
    }
}

private func z3aBytes(_ value: Any) -> Data {
    Data((value as! [NSNumber]).map(\.uint8Value))
}

func observeLinkedZ3aCallsContacts(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let kind = input["kind"] as! String
    switch kind {
    case "callManagerEdges":
        var result: [String: Any] = [:]
        try host.withAccount { account, engine in
            try host.seedUsers([20, 21], in: account)
            let gb = [UInt8](z3aBytes(input["gb"]!))
            let shared = [UInt8](z3aBytes(input["shared"]!))
            let crypto = Z3aCallCrypto(gb: gb, shared: shared)
            let network = Network.makeForTesting(engine: engine, basePath: account.basePath, encryptionProvider: crypto)
            network.context.keychain = Z3aCallKeychain()
            for (method, replies) in input["replies"] as! [String: [Any]] {
                engine.enqueue(method, replies.map { .value(z3aBytes($0)) })
            }
            let discardUpdates = Atomic<Int>(value: 0)
            let manager = CallSessionManager(
                postbox: account.postbox,
                network: network,
                accountPeerId: account.peerId,
                maxLayer: 92,
                versions: [
                    CallSessionManagerImplementationVersion(version: "5.0.0", supportsVideo: false),
                    CallSessionManagerImplementationVersion(version: "7.0.0", supportsVideo: true)
                ],
                addUpdates: { _ in
                    _ = discardUpdates.modify { $0 + 1 }
                }
            )
            let requestedId = try host.first(manager.request(peerId: PeerId(20), isVideo: false, enableVideo: false))
            let deadline1 = Date().addingTimeInterval(20.0)
            while Date() < deadline1 && engine.payloads("phone.requestCall").count < 1 {
                Thread.sleep(forTimeInterval: 0.01)
            }
            let gAHash = z3aBytes(input["gAHash"]!)
            let proto = Api.PhoneCallProtocol.phoneCallProtocol(.init(flags: 3, minLayer: 65, maxLayer: 92, libraryVersions: ["5.0.0", "7.0.0"]))
            let reqCall = Api.PhoneCall.phoneCallRequested(.init(flags: 0, id: 5001, accessHash: 6001, date: 100, adminId: 21, participantId: 1000, gAHash: Buffer(data: gAHash), protocol: proto))
            let firstDup = Atomic<Bool>(value: false)
            let secondDup = Atomic<Bool>(value: true)
            let g1 = DispatchGroup()
            g1.enter()
            manager.updateSession(reqCall) { pair in
                _ = firstDup.swap(pair != nil)
                g1.leave()
            }
            g1.wait()
            let g2 = DispatchGroup()
            g2.enter()
            manager.updateSession(reqCall) { pair in
                _ = secondDup.swap(pair != nil)
                g2.leave()
            }
            g2.wait()
            let incomingId = CallSessionManager.getStableIncomingUUID(stableId: 5001)
            manager.accept(internalId: incomingId)
            let deadline2 = Date().addingTimeInterval(20.0)
            while Date() < deadline2 && engine.payloads("phone.acceptCall").count < 1 {
                Thread.sleep(forTimeInterval: 0.01)
            }
            let activeWatch = Atomic<Bool>(value: false)
            let watchDisp = manager.callState(internalId: incomingId).start(next: { session in
                if case .active = session.state {
                    _ = activeWatch.swap(true)
                }
            })
            let deadline3 = Date().addingTimeInterval(20.0)
            while Date() < deadline3 && !activeWatch.with({ $0 }) {
                Thread.sleep(forTimeInterval: 0.01)
            }
            watchDisp.dispose()
            _ = try host.first(manager.ringingStates())
            manager.createConferenceIfNecessary(internalId: incomingId)
            let deadline4 = Date().addingTimeInterval(20.0)
            while Date() < deadline4 && discardUpdates.with({ $0 }) < 1 {
                Thread.sleep(forTimeInterval: 0.01)
            }
            _ = try host.first(manager.ringingStates())
            _ = try host.first(manager.ringingStates())
            _ = requestedId
            result = [
                "firstIncoming": firstDup.with { $0 },
                "secondIncoming": secondDup.with { $0 },
                "requestCallCount": engine.payloads("phone.requestCall").count,
                "discardCallCount": engine.payloads("phone.discardCall").count
            ]
        }
        return result
    case "contactSyncDedupAndNil":
        var result: [String: Any] = [:]
        try host.withAccount { account, engine in
            for (method, replies) in input["replies"] as! [String: [Any]] {
                engine.enqueue(method, replies.map { .value(z3aBytes($0)) })
            }
            _ = try host.first(account.postbox.transaction { tx -> Bool in
                tx.setState(AuthorizedAccountState(
                    isTestingEnvironment: true,
                    masterDatacenterId: 2,
                    peerId: account.peerId,
                    state: AuthorizedAccountState.State(pts: 1, qts: 0, date: 1, seq: 0),
                    invalidatedChannels: []
                ))
                return true
            })
            let manager = ContactSyncManager(
                postbox: account.postbox,
                network: account.network,
                accountPeerId: account.peerId,
                stateManager: account.stateManager
            )
            let c1: [DeviceContactNormalizedPhoneNumber: ImportableDeviceContactData] = [
                DeviceContactNormalizedPhoneNumber(rawValue: "+15550009991"): ImportableDeviceContactData(firstName: "One", lastName: "", localIdentifiers: ["a"])
            ]
            let doubleSignal = Signal<[DeviceContactNormalizedPhoneNumber: ImportableDeviceContactData], NoError> { subscriber in
                subscriber.putNext(c1)
                subscriber.putNext([:])
                return EmptyDisposable
            }
            manager.beginSync(importableContacts: doubleSignal)
            account.stateManager.reset()
            let deadline = Date().addingTimeInterval(20.0)
            while Date() < deadline && engine.payloads("contacts.getContacts").count < 1 {
                Thread.sleep(forTimeInterval: 0.01)
            }
            _ = try host.first(account.postbox.transaction { _ in true })
            result = [
                "statuses": engine.payloads("contacts.getStatuses").count,
                "contacts": engine.payloads("contacts.getContacts").count,
                "imports": engine.payloads("contacts.importContacts").count
            ]
        }
        return result
    case "contactSyncDebugUuid":
        var result: [String: Any] = [:]
        try host.withAccount { account, engine in
            for (method, replies) in input["replies"] as! [String: [Any]] {
                engine.enqueue(method, replies.map { .value(z3aBytes($0)) })
            }
            let existingId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(301))
            let existing = TelegramUser(
                id: existingId,
                accessHash: .personal(1301),
                firstName: "Ann",
                lastName: "Lee",
                username: nil,
                phone: "15550001111",
                photo: [],
                botInfo: nil,
                restrictionInfo: nil,
                flags: [],
                emojiStatus: nil,
                usernames: [],
                storiesHidden: nil,
                nameColor: nil,
                backgroundEmojiId: nil,
                profileColor: nil,
                profileBackgroundEmojiId: nil,
                subscriberCount: nil,
                verificationIconFileId: nil
            )
            _ = try host.first(account.postbox.transaction { tx -> Bool in
                tx.setState(AuthorizedAccountState(
                    isTestingEnvironment: true,
                    masterDatacenterId: 2,
                    peerId: account.peerId,
                    state: AuthorizedAccountState.State(pts: 1, qts: 0, date: 1, seq: 0),
                    invalidatedChannels: []
                ))
                updatePeersCustom(transaction: tx, peers: [existing], update: { _, updated in updated })
                tx.replaceContactPeerIds(Set([existingId]))
                return true
            })
            let manager = ContactSyncManager(
                postbox: account.postbox,
                network: account.network,
                accountPeerId: account.peerId,
                stateManager: account.stateManager
            )
            let updatedCount = Atomic<Int>(value: 0)
            let disp = manager.importRecordsUpdated.signal().start(next: {
                _ = updatedCount.modify { $0 + 1 }
            })
            defer { disp.dispose() }
            let debugId = "5DFF1D6F-8C0A-48C9-800D-F4BEC59C0E50"
            let deviceContacts: [DeviceContactNormalizedPhoneNumber: ImportableDeviceContactData] = [
                DeviceContactNormalizedPhoneNumber(rawValue: "15550001111"): ImportableDeviceContactData(firstName: "Ann", lastName: "Lee", localIdentifiers: [debugId]),
                DeviceContactNormalizedPhoneNumber(rawValue: "+15550002222"): ImportableDeviceContactData(firstName: "Bob", lastName: "Ray", localIdentifiers: [debugId])
            ]
            manager.beginSync(importableContacts: .single(deviceContacts))
            account.stateManager.reset()
            let deadline = Date().addingTimeInterval(20.0)
            while Date() < deadline && updatedCount.with({ $0 }) < 1 {
                Thread.sleep(forTimeInterval: 0.01)
            }
            let storedCount = try host.first(account.postbox.transaction { tx -> Int in
                var n = 0
                tx.enumerateDeviceContactImportInfoItems { _, _ in
                    n += 1
                    return true
                }
                return n
            })
            result = [
                "importRequests": engine.payloads("contacts.importContacts").count,
                "storedCount": storedCount
            ]
        }
        return result
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif
