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

final class SessionModelContracts: OfflineAccountCase {
    @MainActor
    func testActiveSessionReloadCoalescesRequestsAndReplacesLocallyAddedSessions() throws {
        try withAccount { account, engine in
            let remote: Int64 = 9_007_199_254_740_993
            engine.enqueue("account.getAuthorizations", [
                .value(authorizationPage(45, [authorizationRow(0, device: "Current"), authorizationRow(remote, device: "Laptop", flags: 2)])),
                .error("FROZEN_METHOD_INVALID"),
                .value(authorizationPage(73, [authorizationRow(0, device: "Current"), authorizationRow(-25, device: "New desktop", flags: 16)]))
            ])
            let context = ActiveSessionsContext(account: account)
            let initial = try currentState(context)
            XCTAssertEqual(initial.ttlDays, 45)
            XCTAssertEqual(initial.sessions.map(\.hash), [0, remote])
            XCTAssertEqual(initial.sessions.map(\.deviceModel), ["Current", "Laptop"])

            context.addSession(activeSession(hash: remote, device: "Duplicate", flags: 0))
            XCTAssertEqual(try currentState(context).sessions.map(\.deviceModel), ["Current", "Laptop"])
            context.addSession(activeSession(hash: -17, device: "Locally added", flags: 0))
            XCTAssertEqual(try currentState(context).sessions.map(\.hash), [-17, 0, remote])

            let snapshots = Atomic<[ActiveSessionsContextState]>(value: [])
            let subscription = context.state.start(next: { state in _ = snapshots.modify { $0 + [state] } })
            defer { subscription.dispose() }
            context.loadMore()
            context.loadMore()
            let frozen = try currentState(context)
            XCTAssertEqual(frozen.ttlDays, 1)
            XCTAssertTrue(frozen.sessions.isEmpty)
            XCTAssertEqual(engine.payloads("account.getAuthorizations").count, 2)
            XCTAssertTrue(snapshots.with { $0 }.contains { $0.isLoadingMore && $0.ttlDays == 45 && $0.sessions.map(\.hash) == [-17, 0, remote] })

            context.loadMore()
            let reloaded = try currentState(context)
            XCTAssertEqual(reloaded.ttlDays, 73)
            XCTAssertEqual(reloaded.sessions.map(\.hash), [0, -25])
            XCTAssertEqual(reloaded.sessions.map { $0.flags.rawValue }, [24, 8])
            XCTAssertEqual(engine.payloads("account.getAuthorizations"), Array(repeating: wireWords(0xe320c158), count: 3))
        }
    }

    @MainActor
    func testActiveSessionPermissionAndTTLUpdatesKeepOptimisticStateOnFailure() throws {
        try withAccount { account, engine in
            let remote: Int64 = -9_007_199_254_740_993
            let methods = "account.changeAuthorizationSettings"
            let ttlMethod = "account.setAuthorizationTTL"
            engine.enqueue("account.getAuthorizations", [.value(authorizationPage(90, [authorizationRow(0, device: "Current"), authorizationRow(remote, device: "Laptop", flags: 2)]))])
            engine.enqueue(methods, [.error("REJECTED"), .value(wireWords(0x997275b5)), .value(wireWords(0xbc799737)), .error("MISSING_SESSION")])
            engine.enqueue(ttlMethod, [.error("REJECTED"), .value(wireWords(0x997275b5))])
            let context = ActiveSessionsContext(account: account)
            let initial = try currentState(context)
            let laptop = try XCTUnwrap(initial.sessions.last)

            let secretError = receive(context.updateSessionAcceptsSecretChats(laptop, accepts: false))
            guard case .generic? = secretError.error else { return XCTFail("Expected a generic permission failure") }
            XCTAssertEqual(try currentState(context).sessions.map { $0.flags.rawValue }, [24, 18])
            XCTAssertTrue(try terminal(context.updateSessionAcceptsIncomingCalls(laptop, accepts: false)))
            XCTAssertEqual(try currentState(context).sessions.map { $0.flags.rawValue }, [24, 2])
            XCTAssertTrue(try terminal(context.updateSessionAcceptsSecretChats(laptop, accepts: true)))
            XCTAssertEqual(try currentState(context).sessions.map { $0.flags.rawValue }, [24, 10])

            let missing = activeSession(hash: 77, device: "Missing", flags: 0)
            XCTAssertFalse(try terminal(context.updateSessionAcceptsIncomingCalls(missing, accepts: true)))
            XCTAssertEqual(try currentState(context).sessions.map(\.hash), [0, remote])
            XCTAssertEqual(engine.payloads(methods), [
                wireWords(0x40f48462, 1) + wireLong(remote) + wireWords(0x997275b5),
                wireWords(0x40f48462, 2) + wireLong(remote) + wireWords(0x997275b5),
                wireWords(0x40f48462, 1) + wireLong(remote) + wireWords(0xbc799737),
                wireWords(0x40f48462, 2) + wireLong(77) + wireWords(0xbc799737)
            ])

            XCTAssertFalse(try terminal(context.updateAuthorizationTTL(days: Int32.min)))
            XCTAssertEqual(try currentState(context).ttlDays, 1)
            XCTAssertTrue(try terminal(context.updateAuthorizationTTL(days: Int32.max)))
            XCTAssertEqual(try currentState(context).ttlDays, 365)
            XCTAssertEqual(engine.payloads(ttlMethod), [wireWords(0xbf899aa0, 1), wireWords(0xbf899aa0, 365)])
        }
    }

    @MainActor
    func testActiveSessionTerminationKeepsSessionsOnErrorAndRetainsCurrentOnBulkSuccess() throws {
        try withAccount { account, engine in
            let remote: Int64 = -42
            engine.enqueue("account.getAuthorizations", [.value(authorizationPage(30, [authorizationRow(remote, device: "Phone"), authorizationRow(0, device: "Current"), authorizationRow(17, device: "Tablet")]))])
            engine.enqueue("account.resetAuthorization", [.rpcError(406, "FRESH_RESET_AUTHORISATION_FORBIDDEN"), .error("REJECTED"), .value(wireWords(0x997275b5)), .value(wireWords(0xbc799737))])
            engine.enqueue("auth.resetAuthorizations", [.rpcError(406, "FRESH_RESET_AUTHORISATION_FORBIDDEN"), .error("REJECTED"), .value(wireWords(0x997275b5))])
            let context = ActiveSessionsContext(account: account)
            XCTAssertEqual(try currentState(context).sessions.map(\.hash), [remote, 0, 17])

            let fresh = receive(context.remove(hash: remote))
            guard case .freshReset? = fresh.error else { return XCTFail("Expected a fresh-session termination failure") }
            XCTAssertFalse(fresh.completed)
            XCTAssertEqual(try currentState(context).sessions.map(\.hash), [remote, 0, 17])
            let failed = receive(context.remove(hash: remote))
            guard case .generic? = failed.error else { return XCTFail("Expected a generic termination failure") }
            XCTAssertFalse(failed.completed)
            XCTAssertEqual(try currentState(context).sessions.map(\.hash), [remote, 0, 17])
            XCTAssertTrue(try terminal(context.remove(hash: 999)))
            XCTAssertEqual(try currentState(context).sessions.map(\.hash), [remote, 0, 17])
            XCTAssertTrue(try terminal(context.remove(hash: remote)))
            XCTAssertEqual(try currentState(context).sessions.map(\.hash), [0, 17])
            let freshBulk = receive(context.removeOther())
            guard case .freshReset? = freshBulk.error else { return XCTFail("Expected a fresh-session bulk termination failure") }
            XCTAssertFalse(freshBulk.completed)
            XCTAssertEqual(try currentState(context).sessions.map(\.hash), [0, 17])
            XCTAssertFalse(try terminal(context.removeOther()))
            XCTAssertEqual(try currentState(context).sessions.map(\.hash), [0, 17])
            XCTAssertTrue(try terminal(context.removeOther()))
            XCTAssertEqual(try currentState(context).sessions.map(\.hash), [0])
            XCTAssertEqual(try currentState(context).ttlDays, 30)
            XCTAssertEqual(engine.payloads("account.resetAuthorization"), [remote, remote, 999, remote].map { wireWords(0xdf77f3bc) + wireLong($0) })
            XCTAssertEqual(engine.payloads("auth.resetAuthorizations"), Array(repeating: wireWords(0x9fab0d1a), count: 3))
        }
    }

    @MainActor
    func testWebSessionFrozenReloadClearsProjectionWithoutWritingPeersToPostbox() throws {
        try withAccount { account, engine in
            try seedUsers([200], in: account)
            engine.enqueue("account.getWebAuthorizations", [
                .value(webAuthorizationPage([webAuthorizationRow(41, bot: 200, domain: "reader.example"), webAuthorizationRow(-17, bot: 201, domain: "other.example")], bots: [200, 201])),
                .error("FROZEN_METHOD_INVALID"),
                .value(webAuthorizationPage([webAuthorizationRow(43, bot: 202, domain: "new.example")], bots: [202]))
            ])
            let context = WebSessionsContext(account: account)
            let initial = try currentWebState(context)
            XCTAssertEqual(initial.sessions.map(\.hash), [41, -17])
            XCTAssertEqual(initial.sessions.map(\.domain), ["reader.example", "other.example"])
            XCTAssertEqual(initial.sessions.map(\.botId), [PeerId(200), PeerId(201)])
            XCTAssertEqual(Set(initial.peers.keys), [PeerId(200), PeerId(201)])
            XCTAssertEqual(initial.sessions.first?.dateActive, 300)

            context.loadMore()
            context.loadMore()
            let frozen = try currentWebState(context)
            XCTAssertTrue(frozen.sessions.isEmpty)
            XCTAssertTrue(frozen.peers.isEmpty)
            XCTAssertEqual(engine.payloads("account.getWebAuthorizations").count, 2)

            context.loadMore()
            let reloaded = try currentWebState(context)
            XCTAssertEqual(reloaded.sessions.map(\.hash), [43])
            XCTAssertEqual(Set(reloaded.peers.keys), [PeerId(202)])
            XCTAssertEqual(engine.payloads("account.getWebAuthorizations"), Array(repeating: wireWords(0x182e6d6f), count: 3))
            let stored = try first(account.postbox.transaction { transaction in
                [Int64(200), 201, 202].map { (transaction.getPeer(PeerId($0)) as? TelegramUser)?.firstName }
            })
            XCTAssertEqual(stored, ["Fixture 200", nil, nil])
        }
    }

    @MainActor
    func testWebTerminationRetriesAnRPCFailureAndOnlyChangesStateOnTrueReplies() throws {
        try withAccount { account, engine in
            engine.enqueue("account.getWebAuthorizations", [.value(webAuthorizationPage([webAuthorizationRow(41, bot: 200, domain: "reader.example"), webAuthorizationRow(42, bot: 201, domain: "other.example")], bots: [200, 201]))])
            engine.enqueue("account.resetWebAuthorization", [
                .error("REJECTED"), .value(wireWords(0xbc799737)), .value(wireWords(0x997275b5)), .value(wireWords(0x997275b5))
            ])
            engine.enqueue("account.resetWebAuthorizations", [.value(wireWords(0xbc799737)), .value(wireWords(0x997275b5))])
            let context = WebSessionsContext(account: account)
            XCTAssertEqual(try currentWebState(context).sessions.map(\.hash), [41, 42])
            XCTAssertFalse(try first(context.remove(hash: 41)))
            XCTAssertEqual(try currentWebState(context).sessions.map(\.hash), [41, 42])
            XCTAssertTrue(try first(context.remove(hash: 999)))
            XCTAssertEqual(try currentWebState(context).sessions.map(\.hash), [41, 42])
            XCTAssertTrue(try first(context.remove(hash: 41)))
            let remaining = try currentWebState(context)
            XCTAssertEqual(remaining.sessions.map(\.hash), [42])
            XCTAssertEqual(Set(remaining.peers.keys), [PeerId(200), PeerId(201)])
            XCTAssertFalse(try first(context.removeAll()))
            XCTAssertEqual(try currentWebState(context), remaining)
            XCTAssertTrue(try first(context.removeAll()))
            XCTAssertTrue(try currentWebState(context).sessions.isEmpty)
            XCTAssertTrue(try currentWebState(context).peers.isEmpty)
            XCTAssertEqual(engine.payloads("account.resetWebAuthorization"), [Int64(41), 41, 999, 41].map { wireWords(0x2d01b9ef) + wireLong($0) })
            XCTAssertEqual(engine.payloads("account.resetWebAuthorizations"), [wireWords(0x682d2594), wireWords(0x682d2594)])
        }
    }

    @MainActor
    func testSessionListMutationsAndSessionReviewActionsHaveSeparateStorageEffects() throws {
        try withAccount { account, engine in
            let collection = Namespaces.OrderedItemList.NewSessionReviews
            let firstReview = NewSessionReview(id: 41, device: "First", location: "North", timestamp: 7200)
            let secondReview = NewSessionReview(id: 42, device: "Second", location: "South", timestamp: 7201)
            let reviewEntries = try [firstReview, secondReview].map { review in
                OrderedItemListEntry(id: NewSessionReview.Id(id: review.id).rawValue, contents: try XCTUnwrap(CodableEntry(review)))
            }
            _ = try first(account.postbox.transaction { transaction in
                for entry in reviewEntries {
                    transaction.addOrMoveToFirstPositionOrderedItemListItem(collectionId: collection, item: entry, removeTailIfCountExceeds: 200)
                }
            })
            let stored = account.postbox.transaction { transaction in
                transaction.getOrderedListItems(collectionId: collection).compactMap { $0.contents.get(NewSessionReview.self)?.id }
            }
            XCTAssertEqual(try first(newSessionReviews(postbox: account.postbox)).map(\.id), [42, 41])
            engine.enqueue("account.getAuthorizations", [.value(authorizationPage(30, [authorizationRow(41, device: "First")]))])
            engine.enqueue("account.resetAuthorization", [.value(wireWords(0x997275b5)), .error("REJECTED")])
            engine.enqueue("account.changeAuthorizationSettings", [.error("REJECTED")])
            let context = ActiveSessionsContext(account: account)
            XCTAssertEqual(try currentState(context).sessions.map(\.hash), [41])
            XCTAssertTrue(try terminal(context.remove(hash: 41)))
            XCTAssertTrue(try currentState(context).sessions.isEmpty)
            XCTAssertEqual(try first(stored), [42, 41])

            let privacy = TelegramEngine(account: account).privacy
            XCTAssertTrue(try terminal(privacy.confirmNewSessionReview(id: 41)))
            XCTAssertEqual(try first(stored), [42])
            XCTAssertFalse(try terminal(privacy.terminateAnotherSession(id: 42)))
            XCTAssertTrue(try first(stored).isEmpty)
            XCTAssertEqual(engine.payloads("account.changeAuthorizationSettings"), [wireWords(0x40f48462, 8) + wireLong(41)])
            XCTAssertEqual(engine.payloads("account.resetAuthorization"), [wireWords(0xdf77f3bc) + wireLong(41), wireWords(0xdf77f3bc) + wireLong(42)])
        }
    }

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

    private func currentState(_ context: ActiveSessionsContext) throws -> ActiveSessionsContextState {
        try first(context.state |> filter { !$0.isLoadingMore })
    }

    private func currentWebState(_ context: WebSessionsContext) throws -> WebSessionsContextState {
        try first(context.state |> filter { !$0.isLoadingMore })
    }

    private func authorizationPage(_ ttl: UInt32, _ sessions: [Data]) -> Data {
        wireWords(0x4bff8ea0, ttl) + wireVector(sessions)
    }

    private func authorizationRow(_ hash: Int64, device: String, flags: UInt32 = 0) -> Data {
        let header = wireWords(0xad01d61d, flags) + wireLong(hash)
        let client = shortText(device) + shortText("macOS") + shortText("15") + wireWords(3)
        let app = shortText("Telegram") + shortText("12") + wireWords(200, 300)
        return header + client + app + shortText("192.0.2.1") + shortText("US") + shortText("North")
    }

    private func webAuthorizationPage(_ sessions: [Data], bots: [Int64]) -> Data {
        wireWords(0xed56c9fc) + wireVector(sessions) + wireVector(bots.map { wireWords(0xd3bc4b7a) + wireLong($0) })
    }

    private func webAuthorizationRow(_ hash: Int64, bot: Int64, domain: String) -> Data {
        let header = wireWords(0xa6f8f452) + wireLong(hash) + wireLong(bot)
        let client = shortText(domain) + shortText("Browser") + shortText("Desktop") + wireWords(200, 300)
        return header + client + shortText("192.0.2.1") + shortText("North")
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
