#if RUST_REFERENCE
import EncryptionProvider
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private final class Z4EmNumber: NSObject, MTBignum {
    var limbs: [UInt32] = []
}

private func z4EmLimbs(_ value: MTBignum) -> [UInt32] {
    (value as! Z4EmNumber).limbs
}

private func z4EmAssign(_ value: MTBignum, _ limbs: [UInt32]) -> Bool {
    (value as! Z4EmNumber).limbs = limbs
    return true
}

private func z4EmTrim(_ value: [UInt32]) -> [UInt32] {
    var out = value
    while out.last == 0 { out.removeLast() }
    return out
}

private func z4EmCmp(_ a: [UInt32], _ b: [UInt32]) -> Int32 {
    if a.count != b.count { return a.count < b.count ? -1 : 1 }
    for i in stride(from: a.count - 1, through: 0, by: -1) where a[i] != b[i] {
        return a[i] < b[i] ? -1 : 1
    }
    return 0
}

private func z4EmAdd(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
    var out: [UInt32] = []
    var carry: UInt64 = 0
    for i in 0 ..< max(a.count, b.count) {
        let v = UInt64(i < a.count ? a[i] : 0) + UInt64(i < b.count ? b[i] : 0) + carry
        out.append(UInt32(truncatingIfNeeded: v))
        carry = v >> 32
    }
    out.append(UInt32(carry))
    return z4EmTrim(out)
}

private func z4EmSub(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
    var out = a
    var borrow: UInt32 = 0
    for i in 0 ..< out.count {
        let (f, fb) = out[i].subtractingReportingOverflow(i < b.count ? b[i] : 0)
        let (s, sb) = f.subtractingReportingOverflow(borrow)
        out[i] = s
        borrow = (fb || sb) ? 1 : 0
    }
    return z4EmTrim(out)
}

private func z4EmMul(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
    var out = [UInt32](repeating: 0, count: a.count + b.count)
    for i in 0 ..< a.count {
        var carry: UInt64 = 0
        for j in 0 ..< b.count {
            let v = UInt64(a[i]) &* UInt64(b[j]) &+ UInt64(out[i + j]) &+ carry
            out[i + j] = UInt32(truncatingIfNeeded: v)
            carry = v >> 32
        }
        out[i + b.count] = UInt32(truncatingIfNeeded: carry)
    }
    return z4EmTrim(out)
}

private func z4EmRem(_ value: [UInt32], _ modulus: [UInt32]) -> [UInt32] {
    var out: [UInt32] = []
    for index in stride(from: value.count * 32 - 1, through: 0, by: -1) {
        var carry = (value[index / 32] >> UInt32(index % 32)) & 1
        for i in 0 ..< out.count {
            let next = out[i] >> 31
            out[i] = (out[i] << 1) | carry
            carry = next
        }
        if carry != 0 { out.append(carry) }
        if z4EmCmp(out, modulus) >= 0 { out = z4EmSub(out, modulus) }
    }
    return out
}

private func z4EmMont(_ value: [UInt32], _ modulus: [UInt32], _ factor: UInt32) -> [UInt32] {
    let width = modulus.count
    var total = value + [UInt32](repeating: 0, count: 2 * width + 1 - value.count)
    for i in 0 ..< width {
        let m = UInt64(total[i] &* factor)
        var carry: UInt64 = 0
        for j in 0 ..< width {
            let v = UInt64(total[i + j]) &+ m &* UInt64(modulus[j]) &+ carry
            total[i + j] = UInt32(truncatingIfNeeded: v)
            carry = v >> 32
        }
        var k = i + width
        while carry != 0 {
            let v = UInt64(total[k]) &+ carry
            total[k] = UInt32(truncatingIfNeeded: v)
            carry = v >> 32
            k += 1
        }
    }
    let out = z4EmTrim(Array(total[width...]))
    return z4EmCmp(out, modulus) >= 0 ? z4EmSub(out, modulus) : out
}

private func z4EmPow(_ base: [UInt32], _ exp: [UInt32], _ modulus: [UInt32]) -> [UInt32] {
    var inv: UInt32 = 1
    for _ in 0 ..< 5 { inv = inv &* (2 &- modulus[0] &* inv) }
    let factor = 0 &- inv
    var radix = [UInt32](repeating: 0, count: 2 * modulus.count)
    radix.append(1)
    var sq = z4EmMont(z4EmMul(z4EmRem(base, modulus), z4EmRem(radix, modulus)), modulus, factor)
    var out = z4EmMont(z4EmRem(radix, modulus), modulus, factor)
    for i in 0 ..< exp.count * 32 {
        if (exp[i / 32] >> UInt32(i % 32)) & 1 != 0 {
            out = z4EmMont(z4EmMul(out, sq), modulus, factor)
        }
        sq = z4EmMont(z4EmMul(sq, sq), modulus, factor)
    }
    return z4EmMont(out, modulus, factor)
}

private final class Z4EmArithmetic: NSObject, MTBignumContext {
    func create() -> MTBignum { Z4EmNumber() }
    func clone(_ other: MTBignum) -> MTBignum { preconditionFailure() }
    func setConstantTime(_ other: MTBignum) {}
    func assignWord(to bignum: MTBignum, value: UInt) {
        _ = z4EmAssign(bignum, z4EmTrim([UInt32(truncatingIfNeeded: value), UInt32(truncatingIfNeeded: value >> 32)]))
    }
    func assignHex(to bignum: MTBignum, value: String) { preconditionFailure() }
    func assignBin(to bignum: MTBignum, value: Data) {
        var out = [UInt32](repeating: 0, count: (value.count + 3) / 4)
        for (i, byte) in value.reversed().enumerated() {
            out[i / 4] |= UInt32(byte) << UInt32(8 * (i % 4))
        }
        _ = z4EmAssign(bignum, z4EmTrim(out))
    }
    func assignOne(to bignum: MTBignum) { self.assignWord(to: bignum, value: 1) }
    func assignZero(to bignum: MTBignum) { self.assignWord(to: bignum, value: 0) }
    func isOne(_ bignum: MTBignum) -> Bool { z4EmLimbs(bignum) == [1] }
    func isZero(_ bignum: MTBignum) -> Bool { z4EmLimbs(bignum).isEmpty }
    func getBin(_ bignum: MTBignum) -> Data {
        var out = Data()
        for limb in z4EmLimbs(bignum).reversed() {
            for shift in [24, 16, 8, 0] {
                let byte = UInt8(truncatingIfNeeded: limb >> UInt32(shift))
                if byte != 0 || !out.isEmpty { out.append(byte) }
            }
        }
        return out
    }
    func isPrime(_ bignum: MTBignum, numberOfChecks: Int32) -> Int32 { preconditionFailure() }
    func compare(_ a: MTBignum, with b: MTBignum) -> Int32 { z4EmCmp(z4EmLimbs(a), z4EmLimbs(b)) }
    func modAdd(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        z4EmAssign(result, z4EmRem(z4EmAdd(z4EmLimbs(a), z4EmLimbs(b)), z4EmLimbs(mod)))
    }
    func modSub(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        let f = z4EmRem(z4EmLimbs(a), z4EmLimbs(mod))
        let s = z4EmRem(z4EmLimbs(b), z4EmLimbs(mod))
        return z4EmAssign(result, z4EmCmp(f, s) >= 0 ? z4EmSub(f, s) : z4EmSub(z4EmAdd(f, z4EmLimbs(mod)), s))
    }
    func modMul(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        z4EmAssign(result, z4EmRem(z4EmMul(z4EmLimbs(a), z4EmLimbs(b)), z4EmLimbs(mod)))
    }
    func modExp(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        z4EmAssign(result, z4EmPow(z4EmLimbs(a), z4EmLimbs(b), z4EmLimbs(mod)))
    }
    func add(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { z4EmAssign(result, z4EmAdd(z4EmLimbs(a), z4EmLimbs(b))) }
    func sub(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { z4EmAssign(result, z4EmSub(z4EmLimbs(a), z4EmLimbs(b))) }
    func mul(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { z4EmAssign(result, z4EmMul(z4EmLimbs(a), z4EmLimbs(b))) }
    func exp(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool {
        var sq = z4EmLimbs(a)
        var val: [UInt32] = [1]
        var rem = z4EmLimbs(b).first ?? 0
        while rem != 0 {
            if rem & 1 != 0 { val = z4EmMul(val, sq) }
            rem >>= 1
            if rem != 0 { sq = z4EmMul(sq, sq) }
        }
        return z4EmAssign(result, val)
    }
    func modInverse(into result: MTBignum, a: MTBignum, mod: MTBignum) -> Bool { preconditionFailure() }
    func modWord(_ a: MTBignum, mod: UInt) -> UInt {
        var r: UInt64 = 0
        for limb in z4EmLimbs(a).reversed() { r = (r << 32 | UInt64(limb)) % UInt64(mod) }
        return UInt(r)
    }
    func rightShift1Bit(_ result: MTBignum, a: MTBignum) -> Bool { preconditionFailure() }
    func rsaGetE(_ publicKey: MTRsaPublicKey) -> MTBignum { preconditionFailure() }
    func rsaGetN(_ publicKey: MTRsaPublicKey) -> MTBignum { preconditionFailure() }
}

private final class Z4EmCrypto: NSObject, EncryptionProvider {
    func createBignumContext() -> MTBignumContext { Z4EmArithmetic() }
    func rsaEncrypt(withPublicKey publicKey: String, data: Data) -> Data? { preconditionFailure() }
    func rsaEncryptPKCS1OAEP(withPublicKey publicKey: String, data: Data) -> Data? { preconditionFailure() }
    func parseRSAPublicKey(_ publicKey: String) -> MTRsaPublicKey { preconditionFailure() }
    func macosRSAEncrypt(_ publicKey: String, data: Data) -> Data { preconditionFailure() }
}

private final class Z4EmKeychain: NSObject, MTKeychain {
    func setObject(_ object: Any!, forKey aKey: String!, group: String!) {}
    func dictionary(forKey aKey: String!, group: String!) -> [AnyHashable: Any]! { nil }
    func number(forKey aKey: String!, group: String!) -> NSNumber! { nil }
    func removeObject(forKey aKey: String!, group: String!) {}
}

private func z4EmChannel(id: PeerId) -> TelegramChannel {
    TelegramChannel(
        id: id,
        accessHash: .personal(id.id._internalGetInt64Value() + 5000),
        title: "Ch",
        username: nil,
        photo: [],
        creationDate: 0,
        version: 1,
        participationStatus: .member,
        info: .group(TelegramChannelGroupInfo(flags: [])),
        flags: [],
        restrictionInfo: nil,
        adminRights: nil,
        bannedRights: nil,
        defaultBannedRights: nil,
        usernames: [],
        storiesHidden: nil,
        nameColor: nil,
        backgroundEmojiId: nil,
        profileColor: nil,
        profileBackgroundEmojiId: nil,
        emojiStatus: nil,
        approximateBoostLevel: nil,
        subscriptionUntilDate: nil,
        verificationIconFileId: nil,
        sendPaidMessageStars: nil,
        linkedMonoforumId: nil,
        linkedCommunityId: nil
    )
}

private final class Z4EmCallbackPhase {
    let name: String
    let registered: XCTestExpectation
    let gate = DispatchGroup()

    init(_ name: String) {
        self.name = name
        self.registered = XCTestExpectation(description: "\(name) registered")
        self.gate.enter()
    }
}

private final class Z4EmEngine: NetworkEngineFactory, NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
    let script = ScriptedEngine()
    let kind: NetworkEngineKind = .rust
    let datacenterId = 2
    var requestService: NetworkEngineRequestService { self }
    let events = Atomic<[String]>(value: [])
    private let phases = Atomic<[String: [Z4EmCallbackPhase]]>(value: [:])
    static let password = "account.getPassword"
    static let answer = "messages.getBotCallbackAnswer"

    func makeEngine(context: MTContext) -> NetworkEngine { self }
    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession { self }
    func setPaused(_ paused: Bool) {}
    func setOnline(_ online: Bool) {}
    func awaitLaunchLead() {}
    func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
    func stop() {}

    func record(_ event: String) {
        _ = self.events.modify { $0 + [event] }
    }

    func prepare(_ method: String, name: String, value: Any) -> Z4EmCallbackPhase {
        let phase = Z4EmCallbackPhase(name)
        let reply: ScriptedEngine.Reply
        if let error = value as? String {
            reply = .gatedError(phase.gate, 400, error)
        } else {
            reply = .after(phase.gate, delay: .nanoseconds(0), Data(value as! [UInt8]))
        }
        self.script.enqueue(method, [reply])
        _ = self.phases.modify { current in
            var next = current
            next[method, default: []].append(phase)
            return next
        }
        return phase
    }

    func add(_ request: NetworkEngineRequest) -> Disposable {
        guard let method = request.shortMetadata.functionName,
              method == Self.password || method == Self.answer else {
            return self.script.add(request)
        }
        var phase: Z4EmCallbackPhase?
        _ = self.phases.modify { current in
            var next = current
            if next[method]?.isEmpty == false { phase = next[method]?.removeFirst() }
            return next
        }
        guard let phase else {
            self.record("unexpected callback request")
            return self.script.add(request)
        }
        let wrapped = NetworkEngineRequest(
            payload: request.payload, metadata: request.metadata, shortMetadata: request.shortMetadata,
            parse: request.parse, options: request.options, shouldContinueAfterError: request.shouldContinueAfterError,
            dependsOn: request.dependsOn, acknowledged: request.acknowledged, progress: request.progress,
            completed: { [weak self] result in
                self?.record("\(phase.name) delivered")
                request.completed(result)
            }
        )
        let disposable = self.script.add(wrapped)
        self.record("\(phase.name) registered")
        phase.registered.fulfill()
        return disposable
    }
}

private func z4EmCallback(
    account: Account, engine: Z4EmEngine, messageId: MessageId, name: String, phases: [Z4EmCallbackPhase]
) throws -> String {
    let deadline = ProcessInfo.processInfo.systemUptime + 20
    let done = XCTestExpectation(description: name)
    let outcome = Atomic(value: "")
    let subscription = _internal_requestMessageActionCallback(account: account, messageId: messageId, isGame: false, password: "secret", data: nil).start(next: {
        _ = outcome.swap("next:\($0)")
        engine.record("\(name) next")
        done.fulfill()
    }, error: {
        _ = outcome.swap("err:\($0)")
        engine.record("\(name) error")
        done.fulfill()
    })
    var released = 0
    defer {
        subscription.dispose()
        for phase in phases.dropFirst(released) { phase.gate.leave() }
    }
    func wait(_ event: XCTestExpectation) throws {
        guard XCTWaiter.wait(for: [event], timeout: max(0, deadline - ProcessInfo.processInfo.systemUptime)) == .completed else {
            let trace = engine.events.with { $0.joined(separator: ", ") }
            FileHandle.standardError.write(Data("CALLBACK_ISOLATION \(event.description): \(trace)\n".utf8))
            throw CocoaError(.coderInvalidValue)
        }
    }
    for phase in phases {
        try wait(phase.registered)
        engine.record("\(phase.name) released")
        phase.gate.leave()
        released += 1
    }
    try wait(done)
    return outcome.with { $0 }
}

private func z4EmWithCryptoAccount(host: OfflineAccountCase, phased: Bool, _ body: (Account, Z4EmEngine) throws -> Void) throws {
    _ = contractLogger
    initializeAccountManagement()
    let tempRoot = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
    let directory = tempRoot.appendingPathComponent("z4-em-crypto-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: try XCTUnwrap(.init(data: Data(count: 32))), salt: try XCTUnwrap(.init(data: Data(count: 16))))
    let postbox = try host.first(openPostbox(basePath: directory.appendingPathComponent("postbox").path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 7200, isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: false, removeDatabaseOnError: false)
    |> mapToSignal { result -> Signal<Postbox, NoError> in
        if case let .postbox(postbox) = result { return .single(postbox) }
        return .complete()
    })
    let manager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.appendingPathComponent("accounts").path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
    let observer = Z4EmEngine()
    let engine: NetworkEngine & NetworkEngineFactory = phased ? observer : observer.script
    let crypto = Z4EmCrypto()
    let network = Network.makeForTesting(engine: engine, basePath: directory.path, encryptionProvider: crypto)
    network.context.keychain = Z4EmKeychain()
    let arguments = NetworkInitializationArguments(apiId: 1, apiHash: "fixture", languagesCategory: "", appVersion: "1", voipMaxLayer: 0, voipVersions: [], appData: .single(nil), externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .single(nil) }, autolockDeadine: .single(nil), encryptionProvider: crypto, deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: engine)
    let auxiliary = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
    var account: Account? = Account(accountManager: manager, id: AccountRecordId(rawValue: 1), basePath: directory.path, testingEnvironment: true, postbox: postbox, network: network, networkArguments: arguments, peerId: PeerId(1000), auxiliaryMethods: auxiliary, supplementary: true, isSupportUser: false)
    defer {
        account = nil
        host.drainManager(manager)
        _ = try? host.first(postbox.transaction { _ in true })
        _ = try? host.first(postbox.mediaBox.storageBox.all())
        _ = try? host.first(postbox.mediaBox.cacheStorageBox.all())
        postbox.mediaBox.dataQueue.sync {}
        Postbox.sharedQueue.sync {}
    }
    try body(try XCTUnwrap(account), observer)
}

private func z4EmStep(_ action: [String: Any], account: Account, host: OfflineAccountCase, chanId: PeerId, group: TelegramGroup, engine: Z4EmEngine, replies: [String: [Any]]) throws -> Any {
    let messages = TelegramEngine(account: account).messages
    switch action["op"] as! String {
    case "pendingStorySignals":
        let mgr = AccountManager<TelegramAccountManagerTypes>(basePath: account.basePath + "/z4em-full", isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { v, _ in v }, finishInitialization: {}))
        var full: Account? = Account(accountManager: mgr, id: AccountRecordId(rawValue: 4), basePath: account.basePath, testingEnvironment: true, postbox: account.postbox, network: account.network, networkArguments: account.networkArguments, peerId: account.peerId, auxiliaryMethods: account.auxiliaryMethods, supplementary: false, isSupportUser: false)
        let eng = TelegramEngine(account: full!).messages
        let d0 = eng.allStoriesUploadEvents().start()
        d0.dispose()
        let p1 = try host.first(eng.allStoriesUploadProgress()).count
        let p2 = try host.first(eng.pendingStoryUploads()).count
        let p3 = try host.first(eng.pendingStoryUploadStatuses()).count
        let p4 = try host.first(eng.storyUploadProgress(stableId: 1))
        full = nil
        host.drainManager(mgr)
        return [p1, p2, p3, Int(p4)]
    case "reportMusic":
        let resource = CloudDocumentMediaResource(datacenterId: 2, fileId: 901, accessHash: 902, size: 100, fileReference: Data([7, 8]), fileName: "song.mp3")
        let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 901), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/mpeg", size: 100, attributes: [], alternativeRepresentations: [])
        let ref = FileMediaReference.standalone(media: file)
        let ok1 = try host.terminal(messages.reportMusicListened(file: ref, duration: 42))
        let ok2 = try host.terminal(messages.reportMusicListened(file: ref, duration: 15))
        return [ok1, ok2]
    case "polls":
        let pollId = MediaId(namespace: Namespaces.Media.CloudPoll, id: 555)
        let opt = TelegramMediaPollOption(text: "A", entities: [], opaqueIdentifier: Data([1]), date: nil, addedBy: nil)
        let results = TelegramMediaPollResults(voters: nil, totalVoters: 0, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false)
        let poll = TelegramMediaPoll(pollId: pollId, publicity: .anonymous, kind: .poll(multipleAnswers: true), text: "Q", textEntities: [], options: [opt], correctAnswers: nil, results: results, isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
        let msgId = MessageId(peerId: PeerId(41), namespace: Namespaces.Message.Cloud, id: 30)
        _ = try host.first(account.postbox.transaction { transaction in
            let msg = StoreMessage(id: msgId, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: PeerId(1000), text: "", attributes: [], media: [poll])
            _ = transaction.addMessages([msg], location: .Random)
        })
        let doneVote = host.expectation(description: "vote")
        var votedKind = ""
        let dv = _internal_requestMessageSelectPollOption(account: account, messageId: msgId, opaqueIdentifiers: [Data([1])]).start(next: { value in
            if let value {
                votedKind = "\(value.publicity):\(value.kind)"
            }
            doneVote.fulfill()
        })
        host.wait(for: [doneVote], timeout: 20)
        dv.dispose()
        let closedOk = try host.terminal(_internal_requestClosePoll(postbox: account.postbox, network: account.network, stateManager: account.stateManager, messageId: msgId))
        return [votedKind, closedOk] as [Any]
    case "callbackPassword":
        let msgId = MessageId(peerId: PeerId(41), namespace: Namespaces.Message.Cloud, id: 40)
        let badDone = host.expectation(description: "cbBad")
        var badRes = ""
        let d1 = _internal_requestMessageActionCallback(account: account, messageId: msgId, isGame: false, password: "secret", data: nil).start(next: {
            badRes = "next:\($0)"
            badDone.fulfill()
        }, error: {
            badRes = "err:\($0)"
            badDone.fulfill()
        })
        host.wait(for: [badDone], timeout: 20)
        d1.dispose()
        let okDone = host.expectation(description: "cbOk")
        var okRes = ""
        let d2 = _internal_requestMessageActionCallback(account: account, messageId: msgId, isGame: false, password: "secret", data: nil).start(next: {
            okRes = "next:\($0)"
            okDone.fulfill()
        }, error: {
            okRes = "err:\($0)"
            okDone.fulfill()
        })
        host.wait(for: [okDone], timeout: 20)
        d2.dispose()
        return [badRes, okRes]
    case "callbackPhases":
        let msgId = MessageId(peerId: PeerId(41), namespace: Namespaces.Message.Cloud, id: 40)
        guard let passwords = replies[Z4EmEngine.password], passwords.count == 2,
              let answers = replies[Z4EmEngine.answer], answers.count == 1 else {
            throw CocoaError(.coderInvalidValue)
        }
        let bad = engine.prepare(Z4EmEngine.password, name: "cbBad password", value: passwords[0])
        let badRes = try z4EmCallback(account: account, engine: engine, messageId: msgId, name: "cbBad", phases: [bad])
        let good = engine.prepare(Z4EmEngine.password, name: "cbOk password", value: passwords[1])
        let answer = engine.prepare(Z4EmEngine.answer, name: "cbOk answer", value: answers[0])
        let okRes = try z4EmCallback(account: account, engine: engine, messageId: msgId, name: "cbOk", phases: [good, answer])
        return [badRes, okRes]
    case "exportLinkAndFactCheck":
        let link = try host.first(_internal_exportMessageLink(postbox: account.postbox, network: account.network, peerId: PeerId(41), messageId: MessageId(peerId: PeerId(41), namespace: Namespaces.Message.Cloud, id: 1)))
        let fcDone = try host.terminal(_internal_getMessagesFactCheckByPeerId(account: account, peerId: PeerId(41), messageIds: []))
        return [link as Any, fcDone] as [Any]
    case "chatListEntries":
        let groupId = group.id
        let idx = ChatListIndex(pinningIndex: nil, messageIndex: MessageIndex(id: MessageId(peerId: groupId, namespace: 0, id: 1), timestamp: 100))
        let data = ChatListEntry.MessageEntryData(index: idx, messages: [], readState: nil, isRemovedFromTotalUnreadCount: false, embeddedInterfaceState: nil, renderedPeer: RenderedPeer(peer: group), presence: nil, messageCounters: [:], forumTopicData: nil, topForumTopics: [], hasFailed: false, isContact: false, autoremoveTimeout: nil, storyStats: nil, extractedCachedData: AnyHashable(ExtractedChatListItemCachedData(isPremiumRequiredToMessage: true, isSpam: false)))
        let validEntry = ChatListEntry.MessageEntry(data)
        let holeEntry = ChatListEntry.HoleEntry(ChatListHole(index: MessageIndex(id: MessageId(peerId: groupId, namespace: 0, id: 2), timestamp: 99)))
        let groupItem = EngineChatList.Item(validEntry, accountPeerId: account.peerId, isPremium: false, displayAsTopicList: false)
        let holeItem = EngineChatList.Item(holeEntry, accountPeerId: account.peerId, isPremium: false, displayAsTopicList: false)
        return [groupItem?.isPremiumRequiredToMessage as Any, holeItem == nil] as [Any]
    case "sendAsPeers":
        let p1 = try host.first(_internal_peerSendAsAvailablePeers(accountPeerId: account.peerId, network: account.network, postbox: account.postbox, peerId: chanId))
        let p2 = try host.first(_internal_liveStorySendAsAvailablePeers(account: account, peerId: chanId))
        return [p1.count, p2.count]
    default:
        throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedZ4EngineMisc(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var payloads: [String: [Any]] = [:]
    var callbackEvents: [String] = []
    let phased = (input["actions"] as? [[String: Any]])?.contains { $0["op"] as? String == "callbackPhases" } == true
    try z4EmWithCryptoAccount(host: host, phased: phased) { account, network in
        try host.seedUsers([41, 42, 1000], in: account)
        let chanId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(75))
        let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(65))
        let group = TelegramGroup(id: groupId, title: "Grp", photo: [], participantCount: 2, role: .creator(rank: nil), membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 1)
        _ = try host.first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: [z4EmChannel(id: chanId), group], update: { _, updated in updated })
        })
        let replies = input["replies"] as? [String: [Any]] ?? [:]
        for (method, values) in replies where !phased || method != Z4EmEngine.password && method != Z4EmEngine.answer {
            network.script.enqueue(method, values.map { value in
                if let err = value as? String { return .error(err) }
                return .value(Data(value as! [UInt8]))
            })
        }
        for action in input["actions"] as! [[String: Any]] {
            trace.append(try z4EmStep(action, account: account, host: host, chanId: chanId, group: group, engine: network, replies: replies))
        }
        for method in input["methods"] as? [String] ?? [] {
            let requests = network.script.payloads(method)
            payloads[method] = phased && (method == Z4EmEngine.password || method == Z4EmEngine.answer)
                ? requests.map { _ in NSNull() } : requests.map { Array($0) }
        }
        callbackEvents = network.events.with { $0 }
    }
    if phased { return ["trace": trace, "rpc": payloads, "callbackEvents": callbackEvents] }
    return ["trace": trace, "rpc": payloads]
}
#endif
