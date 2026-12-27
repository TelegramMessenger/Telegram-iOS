import EncryptionProvider
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

final class SessionContractEncryptionProvider: NSObject, EncryptionProvider {
    func createBignumContext() -> MTBignumContext { preconditionFailure("The scripted transport never performs cryptography") }
    func rsaEncrypt(withPublicKey publicKey: String, data: Data) -> Data? { preconditionFailure("The scripted transport never performs cryptography") }
    func rsaEncryptPKCS1OAEP(withPublicKey publicKey: String, data: Data) -> Data? { preconditionFailure("The scripted transport never performs cryptography") }
    func parseRSAPublicKey(_ publicKey: String) -> MTRsaPublicKey { preconditionFailure("The scripted transport never performs cryptography") }
    func macosRSAEncrypt(_ publicKey: String, data: Data) -> Data { preconditionFailure("The scripted transport never performs cryptography") }
}

enum SessionContractReply {
    case payload(Data)
    case error(Int32, String)
}

final class SessionContractTransport: NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
    let kind: NetworkEngineKind = .rust
    let datacenterId = 2
    var requestService: NetworkEngineRequestService { self }

    private let replies: [SessionContractReply]
    private let observed = Atomic<[Data]>(value: [])
    var requests: [Data] { observed.with { $0 } }

    init(replies: [SessionContractReply]) {
        self.replies = replies
    }

    func makeNetwork() -> Network {
        _ = contractLogger
        return Network.makeForTesting(engine: self, basePath: "", encryptionProvider: SessionContractEncryptionProvider())
    }

    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession { self }
    func setPaused(_ paused: Bool) {}
    func setOnline(_ online: Bool) {}
    func awaitLaunchLead() {}
    func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
    func stop() {}

    func add(_ request: NetworkEngineRequest) -> Disposable {
        let index = observed.modify { $0 + [request.payload] }.count - 1
        let info = NetworkEngineResponseInfo(timestamp: 100, networkType: 0, duration: 0)
        guard replies.indices.contains(index) else {
            XCTFail("Unexpected scripted request at index \(index)")
            request.completed(.failure(.init(error: MTRpcError(errorCode: 400, errorDescription: "UNEXPECTED_REQUEST"), info: info)))
            return ActionDisposable {}
        }
        switch replies[index] {
        case let .payload(payload):
            if let result = request.parse(payload) {
                request.completed(.success(.init(result: result, info: info)))
            } else {
                XCTFail("Scripted response did not decode at index \(index)")
                request.completed(.failure(.init(error: MTRpcError(errorCode: 400, errorDescription: "INVALID_FIXTURE"), info: info)))
            }
        case let .error(code, description):
            request.completed(.failure(.init(error: MTRpcError(errorCode: code, errorDescription: description), info: info)))
        }
        return ActionDisposable {}
    }
}

final class SessionModelContracts: XCTestCase {
    func testActiveSessionStateEqualityIncludesLoadingTTLOrderAndSessionChanges() {
        let current = activeSession(hash: 0, device: "Current", flags: 0)
        let remote = activeSession(hash: 9_007_199_254_740_993, device: "Laptop", flags: 2)
        let state = ActiveSessionsContextState(isLoadingMore: false, sessions: [current, remote], ttlDays: 90)

        XCTAssertEqual(state, ActiveSessionsContextState(isLoadingMore: false, sessions: [current, remote], ttlDays: 90))
        XCTAssertNotEqual(state, ActiveSessionsContextState(isLoadingMore: true, sessions: [current, remote], ttlDays: 90))
        XCTAssertNotEqual(state, ActiveSessionsContextState(isLoadingMore: false, sessions: [current, remote], ttlDays: 91))
        XCTAssertNotEqual(state, ActiveSessionsContextState(isLoadingMore: false, sessions: [remote, current], ttlDays: 90))
        XCTAssertNotEqual(state, ActiveSessionsContextState(isLoadingMore: false, sessions: [current], ttlDays: 90))
        XCTAssertNotEqual(state, ActiveSessionsContextState(isLoadingMore: false, sessions: [current, remote.withUpdatedAcceptsIncomingCalls(false)], ttlDays: 90))
        XCTAssertEqual(state.sessions.map(\.hash), [0, 9_007_199_254_740_993])
        XCTAssertEqual(state.sessions.map(\.isCurrent), [true, false])
        XCTAssertEqual(state.sessions.map { $0.flags.rawValue }, [24, 26])
    }

    func testWebSessionStateEqualityDistinguishesSessionsPeersAndLoading() {
        let bot = PeerId(200)
        let anotherBot = PeerId(201)
        let first = webAuthorization()
        let second = webAuthorization(hash: -42, botId: anotherBot, domain: "other.example")
        let peers: [PeerId: EnginePeer] = [bot: .user(webBot(id: bot, name: "First")), anotherBot: .user(webBot(id: anotherBot, name: "Second"))]
        let state = WebSessionsContextState(isLoadingMore: false, sessions: [first, second], peers: peers)
        let equivalent: [PeerId: EnginePeer] = [anotherBot: .user(webBot(id: anotherBot, name: "Second")), bot: .user(webBot(id: bot, name: "First"))]

        XCTAssertEqual(state, WebSessionsContextState(isLoadingMore: false, sessions: [first, second], peers: equivalent))
        XCTAssertNotEqual(state, WebSessionsContextState(isLoadingMore: true, sessions: [first, second], peers: peers))
        XCTAssertNotEqual(state, WebSessionsContextState(isLoadingMore: false, sessions: [second, first], peers: peers))
        XCTAssertNotEqual(state, WebSessionsContextState(isLoadingMore: false, sessions: [first], peers: peers))
        XCTAssertNotEqual(state, WebSessionsContextState(isLoadingMore: false, sessions: [first, second], peers: [:]))
        var editedPeers = peers
        editedPeers[bot] = .user(webBot(id: bot, name: "Renamed"))
        XCTAssertNotEqual(state, WebSessionsContextState(isLoadingMore: false, sessions: [first, second], peers: editedPeers))
    }

    func testWebAuthorizationComparesEveryPresentedField() {
        let original = webAuthorization()
        let unequal = [
            webAuthorization(hash: 42), webAuthorization(botId: PeerId(201)), webAuthorization(domain: "new.example"),
            webAuthorization(browser: "Browser B"), webAuthorization(platform: "Desktop B"),
            webAuthorization(dateCreated: 201), webAuthorization(dateActive: 301),
            webAuthorization(ip: "2001:db8::2"), webAuthorization(region: "Elsewhere")
        ]
        XCTAssertEqual(original, webAuthorization())
        for candidate in unequal { XCTAssertNotEqual(original, candidate) }
    }

    func testPendingEmailDistinguishesAbsentCodeLengthFromZero() {
        let pending = TwoStepVerificationPendingEmail(pattern: "r***@example.org", codeLength: nil)

        XCTAssertEqual(pending, TwoStepVerificationPendingEmail(pattern: "r***@example.org", codeLength: nil))
        XCTAssertNotEqual(pending, TwoStepVerificationPendingEmail(pattern: "ré***@example.org", codeLength: nil))
        XCTAssertNotEqual(pending, TwoStepVerificationPendingEmail(pattern: "r***@example.org", codeLength: 0))
        XCTAssertNotEqual(TwoStepVerificationPendingEmail(pattern: "r***@example.org", codeLength: 5),
                          TwoStepVerificationPendingEmail(pattern: "r***@example.org", codeLength: 6))
    }

    func testTemporaryPasswordTokenCodecNormalizesBiometricFieldAndKeepsRawBytes() throws {
        let legacy = Data(#"{"t":"AP+A","d":2147483647,"b":-2}"#.utf8)
        let decoded = try JSONDecoder().decode(TemporaryTwoStepPasswordToken.self, from: legacy)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(decoded)) as? [String: Any])

        XCTAssertEqual(decoded.token, Data([0, 255, 128]))
        XCTAssertEqual(decoded.validUntilDate, 2_147_483_647)
        XCTAssertTrue(decoded.requiresBiometrics)
        XCTAssertEqual(Set(object.keys), ["t", "d", "b"])
        XCTAssertEqual(object["t"] as? String, "AP+A")
        XCTAssertEqual(object["d"] as? Int32, 2_147_483_647)
        XCTAssertEqual(object["b"] as? Int32, 1)

        let unprotected = TemporaryTwoStepPasswordToken(token: Data(), validUntilDate: -1, requiresBiometrics: false)
        let unprotectedFields = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(unprotected)) as? [String: Any])
        XCTAssertEqual(unprotectedFields["b"] as? Int32, 0)
        XCTAssertEqual(unprotectedFields["t"] as? String, "")
        XCTAssertEqual(try JSONDecoder().decode(TemporaryTwoStepPasswordToken.self, from: Data(#"{"t":"","d":-1,"b":0}"#.utf8)), unprotected)
        for invalid in [#"{"t":"AP+A","d":1}"#, #"{"t":"??","d":1,"b":0}"#, #"{"t":"","d":2147483648,"b":1}"#] {
            XCTAssertThrowsError(try JSONDecoder().decode(TemporaryTwoStepPasswordToken.self, from: Data(invalid.utf8)))
        }
    }

    func testTemporaryPasswordTokenEqualityDistinguishesEachField() {
        let token = TemporaryTwoStepPasswordToken(token: Data([7]), validUntilDate: 101, requiresBiometrics: true)
        XCTAssertEqual(token, TemporaryTwoStepPasswordToken(token: Data([7]), validUntilDate: 101, requiresBiometrics: true))
        XCTAssertNotEqual(token, TemporaryTwoStepPasswordToken(token: Data([8]), validUntilDate: 101, requiresBiometrics: true))
        XCTAssertNotEqual(token, TemporaryTwoStepPasswordToken(token: Data([7]), validUntilDate: 102, requiresBiometrics: true))
        XCTAssertNotEqual(token, TemporaryTwoStepPasswordToken(token: Data([7]), validUntilDate: 101, requiresBiometrics: false))
    }

    func testSavedTemporaryPasswordIsReplacedAndRemovedAtTheSameCacheKey() throws {
        initializeAccountManagement()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("session-contract-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false,
                                                       key: try XCTUnwrap(.init(data: Data(count: 32))),
                                                       salt: try XCTUnwrap(.init(data: Data(count: 16))))
        let opened = openPostbox(basePath: directory.path, seedConfiguration: telegramPostboxSeedConfiguration,
                                 encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 100,
                                 isMainProcess: true, isTemporary: true, isReadOnly: false, useCopy: false,
                                 useCaches: false, removeDatabaseOnError: false)
            |> filter { result in
                if case .upgrading = result { return false }
                return true
            }
            |> take(1)
        defer { Postbox.sharedQueue.sync {} }
        guard case let .postbox(postbox) = try XCTUnwrap(receive(opened).values.first) else {
            return XCTFail("Could not open the isolated Postbox")
        }
        let first = TemporaryTwoStepPasswordToken(token: Data([17]), validUntilDate: 100, requiresBiometrics: true)
        let next = TemporaryTwoStepPasswordToken(token: Data([24, 0]), validUntilDate: 110, requiresBiometrics: false)
        let absent = receive(_internal_cachedTwoStepPasswordToken(postbox: postbox)).values
        XCTAssertEqual(absent, [nil])
        XCTAssertTrue(receive(_internal_cacheTwoStepPasswordToken(postbox: postbox, token: first)).completed)
        XCTAssertEqual(receive(_internal_cachedTwoStepPasswordToken(postbox: postbox)).values, [first])
        XCTAssertTrue(receive(_internal_cacheTwoStepPasswordToken(postbox: postbox, token: next)).completed)
        XCTAssertEqual(receive(_internal_cachedTwoStepPasswordToken(postbox: postbox)).values, [next])
        let entry = postbox.transaction { transaction in
            let key = ValueBoxKey(length: 1)
            key.setUInt8(0, value: 0)
            return transaction.retrieveItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedTwoStepToken, key: key))?
                .get(TemporaryTwoStepPasswordToken.self)
        }
        XCTAssertEqual(receive(entry).values, [next])
        XCTAssertTrue(receive(_internal_cacheTwoStepPasswordToken(postbox: postbox, token: nil)).completed)
        XCTAssertEqual(receive(_internal_cachedTwoStepPasswordToken(postbox: postbox)).values, [nil])
        _ = receive(postbox.mediaBox.storageBox.all() |> take(1))
        _ = receive(postbox.mediaBox.cacheStorageBox.all() |> take(1))
        postbox.mediaBox.dataQueue.sync {}
    }

    func testResetPasswordDecodesAllThreeServerResponseVariants() {
        let transport = SessionContractTransport(replies: [
            .payload(words(0xe926d63e)),
            .payload(words(0xe9effc7d, 2_147_483_647)),
            .payload(words(0xe3779861, 407))
        ])
        let network = transport.makeNetwork()
        let expected: [ResetObservation] = [.done, .waiting(2_147_483_647), .limited(407)]
        for result in expected {
            let received = receive(_internal_requestTwoStepPasswordReset(network: network))
            XCTAssertTrue(received.completed)
            XCTAssertEqual(received.values.map(resetObservation), [result])
        }
        XCTAssertEqual(transport.requests, [words(0x9308ce1b), words(0x9308ce1b), words(0x9308ce1b)])
    }

    func testResetPasswordClassifiesRpcErrorsAndRejectsMalformedWaitValues() {
        let inputs: [(String, ResetObservation)] = [
            ("FLOOD_WAIT_17", .limited(nil)), ("RESET_PREVIOUS_DECLINE", .declined),
            ("RESET_WAIT_", .generic), ("RESET_PREVIOUS_WAIT_2147483648", .generic),
            ("RESET_PREVIOUS_WAIT_19s", .generic), ("RESET_PREVIOUS_DECLINE_EXTRA", .generic),
            ("UNEXPECTED", .generic)
        ]
        let transport = SessionContractTransport(replies: inputs.map { .error(400, $0.0) })
        let network = transport.makeNetwork()
        for (description, expected) in inputs {
            let received = receive(_internal_requestTwoStepPasswordReset(network: network))
            XCTAssertTrue(received.completed, description)
            XCTAssertEqual(received.values.map(resetObservation), [expected], description)
        }
        XCTAssertEqual(transport.requests, Array(repeating: words(0x9308ce1b), count: inputs.count))
    }

    func testRelativeResetWaitsUseTheNetworkClockForBothErrorPrefixes() {
        let transport = SessionContractTransport(replies: [.error(400, "RESET_WAIT_37"), .error(400, "RESET_PREVIOUS_WAIT_5")])
        let network = transport.makeNetwork()
        for seconds in [Int32(37), 5] {
            let before = Int32(network.globalTime)
            let results = receive(_internal_requestTwoStepPasswordReset(network: network)).values.map(resetObservation)
            let after = Int32(network.globalTime)
            guard results.count == 1, let first = results.first, case let .waiting(until) = first else {
                XCTFail("Expected exactly one scheduled reset")
                continue
            }
            XCTAssertGreaterThanOrEqual(until, before + seconds)
            XCTAssertLessThanOrEqual(until, after + seconds)
        }
    }

    func testDeclinePasswordResetCompletesWithoutValuesOnBothRepliesAndErrors() {
        let transport = SessionContractTransport(replies: [
            .payload(words(0x997275b5)), .payload(words(0xbc799737)), .error(400, "RESET_REQUEST_MISSING")
        ])
        let network = transport.makeNetwork()
        for _ in 0..<3 {
            let received = receive(_internal_declineTwoStepPasswordReset(network: network))
            XCTAssertTrue(received.completed)
            XCTAssertTrue(received.values.isEmpty)
        }
        XCTAssertEqual(transport.requests, Array(repeating: words(0x4c9409f6), count: 3))
    }

    func testRecoveryCodeRequestPreservesMaskedAddressAndMapsFailures() {
        let transport = SessionContractTransport(replies: [
            .payload(words(0x137948a5) + shortText("ré***@example.org")),
            .error(420, "FLOOD_WAIT_15"), .error(400, "PASSWORD_RECOVERY_NA"), .error(400, "NOTICE")
        ])
        let network = transport.makeNetwork()
        let success = receive(_internal_requestTwoStepVerificationPasswordRecoveryCode(network: network))
        XCTAssertEqual(success.values, ["ré***@example.org"])
        XCTAssertTrue(success.completed)
        let failures = (0..<3).map { _ in receive(_internal_requestTwoStepVerificationPasswordRecoveryCode(network: network)) }
        XCTAssertTrue(failures.allSatisfy { $0.values.isEmpty && !$0.completed })
        let reasons = failures.map { received -> String in
            switch received.error {
            case .limitExceeded?: return "limit"
            case .generic?: return "generic"
            case nil: return "none"
            }
        }
        XCTAssertEqual(reasons, ["limit", "generic", "generic"])
        XCTAssertEqual(transport.requests, Array(repeating: words(0xd897bc66), count: 4))
    }

    func testPasswordSettingsPreflightFailsBeforeRequestingSettingsWithoutAPassword() {
        let transport = SessionContractTransport(replies: [
            .error(420, "FLOOD_WAIT_19"), .error(400, "PASSWORD_HASH_INVALID"),
            .error(400, "UNKNOWN"), .payload(noPassword())
        ])
        let network = transport.makeNetwork()
        let failures = (0..<4).map { _ in receive(_internal_requestTwoStepVerifiationSettings(network: network, password: "fixture")) }
        XCTAssertTrue(failures.allSatisfy { $0.values.isEmpty && !$0.completed })
        let reasons = failures.map { received -> String in
            switch received.error {
            case .limitExceeded?: return "limit"
            case .invalidPassword?: return "password"
            case .generic?: return "generic"
            case nil: return "none"
            }
        }
        XCTAssertEqual(reasons, ["limit", "password", "generic", "generic"])
        XCTAssertEqual(transport.requests, Array(repeating: words(0x548a30f5), count: 4))
    }

    func testEmailUpdateUsesPendingAddressAndOnlyAcceptsNumericCodeLength() {
        let updateRequest = words(0xa59b102f, 0x9880f658, 0xc23727c9, 2) + shortText("next@example.org")
        let cases: [(String, Int32?)] = [("EMAIL_UNCONFIRMED_6", 6), ("EMAIL_UNCONFIRMED_X", nil), ("EMAIL_UNCONFIRMED", nil)]
        for (description, length) in cases {
            let transport = SessionContractTransport(replies: [
                .payload(noPassword()), .error(400, description), .payload(noPassword(pendingEmail: "n***@example.org"))
            ])
            let network = transport.makeNetwork()
            let received = receive(_internal_updateTwoStepVerificationEmail(network: network, currentPassword: "fixture", updatedEmail: "next@example.org"))
            XCTAssertTrue(received.completed)
            guard received.values.count == 1, let result = received.values.first, case let .password(password, pending) = result else {
                XCTFail("Expected a single update with pending email for \(description)")
                continue
            }
            XCTAssertEqual(password, "fixture")
            XCTAssertEqual(pending, TwoStepVerificationPendingEmail(pattern: "n***@example.org", codeLength: length))
            XCTAssertEqual(transport.requests, [words(0x548a30f5), updateRequest, words(0x548a30f5)])
        }
    }

    func testEmailUpdateReturnsTheExactErrorWithoutAnotherPasswordQuery() {
        for description in ["EMAIL_INVALID", "OTHER_FAILURE"] {
            let transport = SessionContractTransport(replies: [.payload(noPassword()), .error(400, description)])
            let network = transport.makeNetwork()
            let received = receive(_internal_updateTwoStepVerificationEmail(network: network, currentPassword: "fixture", updatedEmail: "bad"))
            XCTAssertFalse(received.completed)
            XCTAssertTrue(received.values.isEmpty)
            switch (description, received.error) {
            case ("EMAIL_INVALID", .invalidEmail?), ("OTHER_FAILURE", .generic?): break
            default: XCTFail("Wrong error classification for \(description)")
            }
            XCTAssertEqual(transport.requests, [words(0x548a30f5), words(0xa59b102f, 0x9880f658, 0xc23727c9, 2) + shortText("bad")])
        }
    }

    func testRemovingAnUnsetPasswordSendsOnlyTheEmailClearFlag() {
        let transport = SessionContractTransport(replies: [.payload(noPassword()), .payload(noPassword()), .payload(words(0x997275b5))])
        let network = transport.makeNetwork()
        let received = receive(_internal_updateTwoStepVerificationPassword(network: network, currentPassword: nil, updatedPassword: .none))

        XCTAssertTrue(received.completed)
        guard received.values.count == 1, let result = received.values.first, case .none = result else {
            return XCTFail("Expected a single cleared-password result")
        }
        XCTAssertEqual(transport.requests, [words(0x548a30f5), words(0x548a30f5), words(0xa59b102f, 0x9880f658, 0xc23727c9, 2) + shortText("")])
    }

    private enum ResetObservation: Equatable {
        case done
        case waiting(Int32)
        case declined
        case limited(Int32?)
        case generic
    }

    private func resetObservation(_ result: RequestTwoStepPasswordResetResult) -> ResetObservation {
        switch result {
        case .done: return .done
        case let .waitingForReset(timestamp): return .waiting(timestamp)
        case .declined: return .declined
        case let .error(.limitExceeded(timestamp)): return .limited(timestamp)
        case .error(.generic): return .generic
        }
    }

    private func words(_ values: UInt32...) -> Data {
        Data(values.flatMap { value in [0, 8, 16, 24].map { UInt8(truncatingIfNeeded: value >> $0) } })
    }

    private func shortText(_ value: String) -> Data {
        let bytes = Array(value.utf8)
        precondition(bytes.count < 254)
        let padding = (4 - (bytes.count + 1) % 4) % 4
        return Data([UInt8(bytes.count)] + bytes + Array(repeating: 0, count: padding))
    }

    private func noPassword(pendingEmail: String? = nil) -> Data {
        var data = words(0x957b50fb, pendingEmail == nil ? 0 : 16)
        if let pendingEmail { data += shortText(pendingEmail) }
        return data + words(0xd45ab096, 0x004a8537) + shortText("")
    }

    private func activeSession(hash: Int64, device: String, flags: Int32) -> RecentAccountSession {
        RecentAccountSession(apiAuthorization: .authorization(.init(flags: flags, hash: hash, deviceModel: device,
            platform: "macOS", systemVersion: "15", apiId: 3, appName: "Telegram", appVersion: "12",
            dateCreated: 200, dateActive: 300, ip: "192.0.2.1", country: "US", region: "North")))
    }

    private func webAuthorization(hash: Int64 = 41, botId: PeerId = PeerId(200), domain: String = "sample.example",
                                  browser: String = "Browser A", platform: String = "Desktop A", dateCreated: Int32 = 200,
                                  dateActive: Int32 = 300, ip: String = "2001:db8::1", region: String = "North") -> WebAuthorization {
        WebAuthorization(hash: hash, botId: botId, domain: domain, browser: browser, platform: platform,
                         dateCreated: dateCreated, dateActive: dateActive, ip: ip, region: region)
    }

    private func webBot(id: PeerId, name: String) -> TelegramUser {
        TelegramUser(id: id, accessHash: nil, firstName: name, lastName: nil, username: nil, phone: nil, photo: [],
                     botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil,
                     nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
                     subscriberCount: nil, verificationIconFileId: nil)
    }

    private struct Received<Value, Failure> {
        var values: [Value] = []
        var error: Failure? = nil
        var completed = false
    }

    private func receive<T, E>(_ signal: Signal<T, E>) -> Received<T, E> {
        let finished = expectation(description: "The scripted signal terminates")
        let received = Atomic(value: Received<T, E>())
        let disposable = signal.start(next: { value in
            _ = received.modify { result in
                var result = result
                result.values.append(value)
                return result
            }
        }, error: { error in
            _ = received.modify { result in
                var result = result
                result.error = error
                return result
            }
            finished.fulfill()
        }, completed: {
            _ = received.modify { result in
                var result = result
                result.completed = true
                return result
            }
            finished.fulfill()
        })
        defer { disposable.dispose() }
        wait(for: [finished], timeout: 5)
        return received.with { $0 }
    }
}
