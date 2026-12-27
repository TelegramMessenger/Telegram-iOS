import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

final class AuthorizationNetworkContracts: OfflineAccountCase {
    private typealias Manager = AccountManager<TelegramAccountManagerTypes>

    private enum Outcome<Value, Failure> {
        case values([Value])
        case failure(Failure)
    }

    private let phone = "+15550100101"
    private let fixtureHash = "fixture-hash"
    private let email = "fixture@example.org"

    private func withUnauthorized(_ body: (UnauthorizedAccount, Manager, ScriptedEngine) throws -> Void) throws {
        _ = contractLogger
        initializeAccountManagement()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("authorization-contracts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: try XCTUnwrap(.init(data: Data(count: 32))), salt: try XCTUnwrap(.init(data: Data(count: 16))))
        let postbox = try first(openPostbox(basePath: directory.appendingPathComponent("postbox").path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 7200, isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: false, removeDatabaseOnError: false)
        |> mapToSignal { result -> Signal<Postbox, NoError> in
            if case let .postbox(postbox) = result { return .single(postbox) }
            return .complete()
        })
        let manager = Manager(basePath: directory.appendingPathComponent("accounts").path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        let record = try XCTUnwrap(try first(manager.transaction { $0.createAuth([]) }))
        let engine = ScriptedEngine()
        let provider = SessionContractEncryptionProvider()
        let network = Network.makeForTesting(engine: engine, basePath: directory.path, encryptionProvider: provider)
        let arguments = NetworkInitializationArguments(apiId: 1, apiHash: "fixture", languagesCategory: "", appVersion: "1", voipMaxLayer: 0, voipVersions: [], appData: .single(nil), externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .single(nil) }, autolockDeadine: .single(nil), encryptionProvider: provider, deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: engine)
        var account: UnauthorizedAccount? = UnauthorizedAccount(accountManager: manager, networkArguments: arguments, id: record.id, rootPath: directory.path, basePath: directory.path, testingEnvironment: true, postbox: postbox, network: network, shouldKeepAutoConnection: false)
        defer {
            account = nil
            _ = try? first(postbox.transaction { _ in true })
            _ = try? first(postbox.mediaBox.storageBox.all())
            _ = try? first(postbox.mediaBox.cacheStorageBox.all())
            postbox.mediaBox.dataQueue.sync {}
            Postbox.sharedQueue.sync {}
        }
        try body(try XCTUnwrap(account), manager, engine)
    }

    private func outcome<Value, Failure>(_ signal: Signal<Value, Failure>, file: StaticString, line: UInt) throws -> Outcome<Value, Failure> {
        let ended = expectation(description: "Authorization signal ended")
        let received = Atomic<[Value]>(value: [])
        let result = Atomic<Outcome<Value, Failure>?>(value: nil)
        let subscription = signal.start(next: { value in
            _ = received.modify { $0 + [value] }
        }, error: { error in
            _ = result.swap(.failure(error))
            ended.fulfill()
        }, completed: {
            _ = result.swap(.values(received.with { $0 }))
            ended.fulfill()
        })
        defer { subscription.dispose() }
        wait(for: [ended], timeout: 5)
        return try XCTUnwrap(result.with { $0 }, file: file, line: line)
    }

    private func values<Value, Failure>(_ signal: Signal<Value, Failure>, file: StaticString = #filePath, line: UInt = #line) throws -> [Value] {
        switch try outcome(signal, file: file, line: line) {
        case let .values(values):
            return values
        case let .failure(error):
            XCTFail("Unexpected failure: \(error)", file: file, line: line)
            return []
        }
    }

    private func error<Value, Failure>(_ signal: Signal<Value, Failure>, file: StaticString = #filePath, line: UInt = #line) throws -> String {
        switch try outcome(signal, file: file, line: line) {
        case let .failure(error):
            return String(describing: error)
        case .values:
            XCTFail("Expected authorization failure", file: file, line: line)
            return ""
        }
    }

    private func tlText(_ value: String) -> Data {
        let bytes = Array(value.utf8)
        return Data([UInt8(bytes.count)] + bytes + Array(repeating: 0, count: (4 - (bytes.count + 1) % 4) % 4))
    }

    private func confirmation(_ type: SentAuthorizationCodeType = .sms(length: 5), hash: String = "fixture-hash", timeout: Int32? = 12, next: AuthorizationCodeNextType? = .call, previous: UnauthorizedAccountStateContents? = nil, usePrevious: Bool = false) -> UnauthorizedAccountStateContents {
        .confirmationCodeEntry(number: phone, type: type, hash: hash, timeout: timeout, nextType: next, syncContacts: false, previousCodeEntry: previous, usePrevious: usePrevious)
    }

    private func setState(_ contents: UnauthorizedAccountStateContents, in account: UnauthorizedAccount) throws {
        _ = try first(account.postbox.transaction {
            $0.setState(UnauthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, contents: contents))
        })
    }

    private func state(_ account: UnauthorizedAccount, file: StaticString = #filePath, line: UInt = #line) throws -> UnauthorizedAccountStateContents {
        let stored = try XCTUnwrap(try first(account.postbox.transaction { $0.getState() as? UnauthorizedAccountState }), file: file, line: line)
        XCTAssertTrue(stored.isTestingEnvironment, file: file, line: line)
        XCTAssertEqual(stored.masterDatacenterId, 2, file: file, line: line)
        return stored.contents
    }

    private func checkRPC(_ method: String, _ expected: [Data], in engine: ScriptedEngine, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(engine.payloads(method), expected, file: file, line: line)
    }

    private func sentCode(_ type: Data, hash: String, next: UInt32, timeout: UInt32) -> Data {
        [wireWords(0x5e002502, 6), type, tlText(hash), wireWords(next, timeout)].reduce(Data(), +)
    }

    private func payment(hash: String) -> Data {
        [wireWords(0xf8827ebf), tlText("fixture.premium"), tlText(hash), tlText("support@example.org"),
         tlText("Fixture support"), wireWords(30), tlText("USD"), wireLong(149)].reduce(Data(), +)
    }

    private func paymentState(hash: String) -> UnauthorizedAccountStateContents {
        .payment(number: phone, codeHash: hash, storeProduct: "fixture.premium", premiumDays: 30, supportEmailAddress: "support@example.org", supportEmailSubject: "Fixture support", syncContacts: false)
    }

    private func authorization(peer: Int64, phone: String, days: UInt32) -> Data {
        [wireWords(0x2ea2c0d4, 2, days, 0xb1b8cc83, 0x410, 0), wireLong(peer), tlText(phone)].reduce(Data(), +)
    }

    func testSendEmailChangeCodePreservesProvidedAddressAndMapsErrors() throws {
        try withAccount { account, engine in
            let cases = [
                ("FLOOD_WAIT_3", "limitExceeded"), ("CODE_HASH_EXPIRED", "codeExpired"),
                ("PHONE_CODE_EXPIRED", "codeExpired"), ("EMAIL_INVALID", "invalidEmail"),
                ("EMAIL_NOT_ALLOWED", "emailNotAllowed"), ("OTHER", "generic")
            ]
            engine.enqueue("account.sendVerifyEmailCode", [.value(wireWords(0x811f854f) + tlText("f***@example.org") + wireWords(6))] + cases.map { .error($0.0) })
            XCTAssertEqual(try values(sendLoginEmailChangeCode(account: account, email: email)), [ChangeLoginEmailData(email: email, length: 6)])
            for (reply, expected) in cases {
                XCTAssertEqual(try error(sendLoginEmailChangeCode(account: account, email: email)), expected, reply)
            }
            let request = wireWords(0x98e037bb, 0x527d22eb) + tlText(email)
            checkRPC("account.sendVerifyEmailCode", Array(repeating: request, count: cases.count + 1), in: engine)
        }
    }

    func testVerifyEmailChangeSerializesThreeCredentialKindsAndMapsErrors() throws {
        try withAccount { account, engine in
            let examples: [(AuthorizationCode.EmailVerification, UInt32, String)] = [
                (.emailCode("004219"), 0x922e55a9, "004219"),
                (.appleToken("fixture-apple"), 0x96d074fd, "fixture-apple"),
                (.googleToken("fixture-google"), 0xdb909ec2, "fixture-google")
            ]
            engine.enqueue("account.verifyEmail", [
                .value(wireWords(0x2b96cd1b) + tlText(email)), .error("EMAIL_TOKEN_INVALID"), .error("CODE_INVALID"),
                .error("FLOOD_WAIT_4"), .error("EMAIL_VERIFY_EXPIRED"), .error("EMAIL_NOT_ALLOWED"), .error("OTHER")
            ])
            XCTAssertTrue(try values(verifyLoginEmailChange(account: account, code: examples[0].0)).isEmpty)
            XCTAssertEqual(try error(verifyLoginEmailChange(account: account, code: examples[1].0)), "invalidEmailToken")
            XCTAssertEqual(try error(verifyLoginEmailChange(account: account, code: examples[2].0)), "invalidCode")
            for expected in ["limitExceeded", "codeExpired", "emailNotAllowed", "generic"] {
                XCTAssertEqual(try error(verifyLoginEmailChange(account: account, code: examples[0].0)), expected)
            }
            let prefix = wireWords(0x032da4cf, 0x527d22eb)
            let requests: [Data] = examples.map { prefix + wireWords($0.1) + tlText($0.2) }
            checkRPC("account.verifyEmail", requests + Array(repeating: requests[0], count: 4), in: engine)
        }
    }

    func testEmailSetupReplacesChallengeAndAcceptsPaymentReply() throws {
        try withUnauthorized { account, _, engine in
            let original = confirmation(previous: .phoneEntry(countryCode: 1, number: "555"), usePrevious: true)
            try setState(original, in: account)
            engine.enqueue("account.sendVerifyEmailCode", [
                .error("EMAIL_INVALID"), .value(wireWords(0x811f854f) + tlText("f***@example.org") + wireWords(8))
            ])
            XCTAssertEqual(try error(sendLoginEmailCode(account: account, email: email)), "invalidEmail")
            XCTAssertEqual(try state(account), original)
            XCTAssertTrue(try values(sendLoginEmailCode(account: account, email: email)).isEmpty)
            XCTAssertEqual(try state(account), confirmation(.email(emailPattern: "f***@example.org", length: 8, resetAvailablePeriod: nil, resetPendingDate: nil, appleSignInAllowed: false, setup: true), timeout: nil, next: nil))

            let verified = wireWords(0xe1bb0d61) + tlText(email)
            engine.enqueue("account.verifyEmail", [
                .error("PHONE_CODE_EXPIRED"),
                .value(verified + sentCode(wireWords(0xc000bba2, 4), hash: "fresh", next: 0x741cd3e3, timeout: 21)),
                .value(verified + payment(hash: "paid"))
            ])
            XCTAssertEqual(try error(verifyLoginEmailSetup(account: account, code: .emailCode("0001"))), "codeExpired")
            XCTAssertTrue(try values(verifyLoginEmailSetup(account: account, code: .appleToken("fixture-apple"))).isEmpty)
            XCTAssertEqual(try state(account), confirmation(.sms(length: 4), hash: "fresh", timeout: 21, next: .call))
            XCTAssertTrue(try values(verifyLoginEmailSetup(account: account, code: .googleToken("fixture-google"))).isEmpty)
            XCTAssertEqual(try state(account), paymentState(hash: "paid"))

            let purpose = wireWords(0x4345be73) + tlText(phone) + tlText(fixtureHash)
            let send = wireWords(0x98e037bb) + purpose + tlText(email)
            checkRPC("account.sendVerifyEmailCode", [send, send], in: engine)
            let verifiedPrefix = wireWords(0x032da4cf, 0x4345be73) + tlText(phone)
            checkRPC("account.verifyEmail", [
                verifiedPrefix + tlText(fixtureHash) + wireWords(0x922e55a9) + tlText("0001"),
                verifiedPrefix + tlText(fixtureHash) + wireWords(0x96d074fd) + tlText("fixture-apple"),
                verifiedPrefix + tlText("fresh") + wireWords(0xdb909ec2) + tlText("fixture-google")
            ], in: engine)
        }
    }

    func testEmailResetUsesStoredChallengeAndReplacesOnlyOnSuccess() throws {
        try withUnauthorized { account, _, engine in
            let original = confirmation()
            try setState(original, in: account)
            engine.enqueue("auth.resetLoginEmail", [
                .error("TASK_ALREADY_EXISTS"), .error("FLOOD_WAIT_9"), .error("CODE_HASH_EXPIRED"), .error("OTHER"),
                .value(sentCode(wireWords(0x3dbb5986, 6), hash: "fresh", next: 0x72a3158c, timeout: 42)),
                .value(payment(hash: "paid"))
            ])
            for expected in ["alreadyInProgress", "limitExceeded", "codeExpired", "generic"] {
                XCTAssertEqual(try error(resetLoginEmail(account: account, phoneNumber: "unused-number", phoneCodeHash: "unused-hash")), expected)
                XCTAssertEqual(try state(account), original)
            }
            XCTAssertTrue(try values(resetLoginEmail(account: account, phoneNumber: "unused-number", phoneCodeHash: "unused-hash")).isEmpty)
            XCTAssertEqual(try state(account), confirmation(.otherSession(length: 6), hash: "fresh", timeout: 42, next: .sms))
            XCTAssertTrue(try values(resetLoginEmail(account: account, phoneNumber: "unused-number", phoneCodeHash: "unused-hash")).isEmpty)
            XCTAssertEqual(try state(account), paymentState(hash: "paid"))
            let prefix = wireWords(0x7e960193) + tlText(phone)
            checkRPC("auth.resetLoginEmail", Array(repeating: prefix + tlText(fixtureHash), count: 5) + [prefix + tlText("fresh")], in: engine)
        }
    }

    func testEmailAndSignInOperationsRejectUnrelatedStoredStateWithoutRequests() throws {
        try withUnauthorized { account, manager, engine in
            let unrelated = UnauthorizedAccountStateContents.phoneEntry(countryCode: 44, number: "5550100")
            try setState(unrelated, in: account)
            XCTAssertEqual(try error(sendLoginEmailCode(account: account, email: email)), "generic")
            XCTAssertEqual(try error(verifyLoginEmailSetup(account: account, code: .emailCode("00115"))), "generic")
            XCTAssertEqual(try error(resetLoginEmail(account: account, phoneNumber: phone, phoneCodeHash: fixtureHash)), "generic")
            XCTAssertEqual(try error(authorizeWithCode(accountManager: manager, account: account, code: .phoneCode("00115"), termsOfService: nil, forcedPasswordSetupNotice: { _ in nil })), "generic")
            XCTAssertTrue(try values(resendAuthorizationCode(accountManager: manager, account: account, apiId: 1, apiHash: "fixture", firebaseSecretStream: .single([:]))).isEmpty)
            XCTAssertTrue(try values(togglePreviousCodeEntry(account: account)).isEmpty)
            XCTAssertEqual(try state(account), unrelated)
            for method in ["account.sendVerifyEmailCode", "account.verifyEmail", "auth.resetLoginEmail", "auth.signIn", "auth.resendCode"] {
                checkRPC(method, [], in: engine)
            }
        }
    }

    func testResendPreservesPriorPhraseAndTogglesSelectionUntilPayment() throws {
        try withUnauthorized { account, manager, engine in
            let original = confirmation(.phrase(startsWith: "first"), usePrevious: true)
            try setState(original, in: account)
            engine.enqueue("auth.resendCode", [
                .value(sentCode(wireWords(0xc000bba2, 6), hash: "next", next: 0x72a3158c, timeout: 18)),
                .value(payment(hash: "paid"))
            ])

            XCTAssertEqual(try values(resendAuthorizationCode(accountManager: manager, account: account, apiId: 1, apiHash: "fixture", firebaseSecretStream: .single([:]))).count, 1)
            XCTAssertEqual(try state(account), confirmation(.sms(length: 6), hash: "next", timeout: 18, next: .sms, previous: original))
            XCTAssertTrue(try values(togglePreviousCodeEntry(account: account)).isEmpty)
            XCTAssertEqual(try state(account), confirmation(.sms(length: 6), hash: "next", timeout: 18, next: .sms, previous: original, usePrevious: true))
            XCTAssertTrue(try values(togglePreviousCodeEntry(account: account)).isEmpty)
            XCTAssertEqual(try state(account), confirmation(.sms(length: 6), hash: "next", timeout: 18, next: .sms, previous: original))
            XCTAssertEqual(try values(resendAuthorizationCode(accountManager: manager, account: account, apiId: 1, apiHash: "fixture", firebaseSecretStream: .single([:]))).count, 1)
            XCTAssertEqual(try state(account), paymentState(hash: "paid"))
            let prefix = wireWords(0xcae47523, 0) + tlText(phone)
            checkRPC("auth.resendCode", [prefix + tlText(fixtureHash), prefix + tlText("next")], in: engine)
        }
    }

    func testResendRequestsFirebaseThenFallsBackWithExplicitReason() throws {
        try withUnauthorized { account, manager, engine in
            try setState(confirmation(), in: account)
            let firebaseType = wireWords(0x009fd736, 2) + tlText("fixture-receipt") + wireWords(5, 6)
            engine.enqueue("auth.resendCode", [
                .value(sentCode(firebaseType, hash: "firebase-a", next: 0x741cd3e3, timeout: 40)),
                .value(sentCode(firebaseType, hash: "firebase-b", next: 0x741cd3e3, timeout: 42)),
                .value(sentCode(wireWords(0x5353e5a7, 4), hash: "call", next: 0x72a3158c, timeout: 45))
            ])
            engine.enqueue("auth.requestFirebaseSms", [.value(wireWords(0x997275b5)), .error("FIREBASE_UNAVAILABLE")])
            let secrets: Signal<[String: String], NoError> = .single(["fixture-receipt": "synthetic-push-value"])
            XCTAssertEqual(try values(resendAuthorizationCode(accountManager: manager, account: account, apiId: 1, apiHash: "fixture", firebaseSecretStream: secrets)).count, 1)
            XCTAssertEqual(try state(account), confirmation(.firebase(pushTimeout: 5, length: 6), hash: "firebase-a", timeout: 40, next: .call))
            XCTAssertEqual(try values(resendAuthorizationCode(accountManager: manager, account: account, apiId: 1, apiHash: "fixture", firebaseSecretStream: secrets)).count, 1)
            XCTAssertEqual(try state(account), confirmation(.call(length: 4), hash: "call", timeout: 45, next: .sms))
            checkRPC("auth.resendCode", [
                wireWords(0xcae47523, 0) + tlText(phone) + tlText(fixtureHash),
                wireWords(0xcae47523, 0) + tlText(phone) + tlText("firebase-a"),
                wireWords(0xcae47523, 1) + tlText(phone) + tlText("firebase-b") + tlText("FIREBASE_SEND_CODE_ERROR")
            ], in: engine)
            let prefix = wireWords(0x8e39261e, 2) + tlText(phone)
            checkRPC("auth.requestFirebaseSms", [
                prefix + tlText("firebase-a") + tlText("synthetic-push-value"),
                prefix + tlText("firebase-b") + tlText("synthetic-push-value")
            ], in: engine)
        }
    }

    func testResendMapsFailuresAndSkipsRequestWithoutNextType() throws {
        try withUnauthorized { account, manager, engine in
            try setState(confirmation(next: nil), in: account)
            guard case let .failure(.generic(missingTypeInfo)) = try outcome(resendAuthorizationCode(accountManager: manager, account: account, apiId: 1, apiHash: "fixture", firebaseSecretStream: .single([:])), file: #filePath, line: #line) else {
                return XCTFail("Expected missing next type to fail")
            }
            XCTAssertNil(missingTypeInfo)
            checkRPC("auth.resendCode", [], in: engine)

            let original = confirmation()
            try setState(original, in: account)
            let cases = [
                ("FLOOD_WAIT_4", "limitExceeded"), ("PHONE_NUMBER_INVALID", "invalidPhoneNumber"),
                ("PHONE_NUMBER_FLOOD", "phoneLimitExceeded"), ("PHONE_NUMBER_BANNED", "phoneBanned"),
                ("UPDATE_APP_TO_LOGIN", "appOutdated")
            ]
            engine.enqueue("auth.resendCode", cases.map { .error($0.0) } + [.rpcError(424, "FIXTURE_FAILURE")])
            for (_, expected) in cases {
                XCTAssertEqual(try error(resendAuthorizationCode(accountManager: manager, account: account, apiId: 1, apiHash: "fixture", firebaseSecretStream: .single([:]))), expected)
                XCTAssertEqual(try state(account), original)
            }
            guard case let .failure(.generic(info)) = try outcome(resendAuthorizationCode(accountManager: manager, account: account, apiId: 1, apiHash: "fixture", firebaseSecretStream: .single([:])), file: #filePath, line: #line) else {
                return XCTFail("Expected generic RPC failure")
            }
            XCTAssertEqual(info?.0, 424)
            XCTAssertEqual(info?.1, "FIXTURE_FAILURE")
            let request = wireWords(0xcae47523, 0) + tlText(phone) + tlText(fixtureHash)
            checkRPC("auth.resendCode", Array(repeating: request, count: 6), in: engine)
        }
    }

    func testSignInMapsErrorsAndCarriesEmailVerificationIntoPasswordEntry() throws {
        try withUnauthorized { account, manager, engine in
            let original = confirmation()
            try setState(original, in: account)
            engine.enqueue("auth.signIn", [
                .error("PHONE_CODE_INVALID"), .error("EMAIL_CODE_INVALID"), .error("EMAIL_TOKEN_INVALID"),
                .error("EMAIL_ADDRESS_INVALID"), .error("CODE_HASH_EXPIRED"), .error("FLOOD_WAIT_4"), .error("OTHER"),
                .rpcError(401, "SESSION_PASSWORD_NEEDED"), .rpcError(401, "SESSION_PASSWORD_NEEDED"), .rpcError(401, "SESSION_PASSWORD_NEEDED")
            ])
            let password = wireWords(0x957b50fb, 8) + tlText("Fixture hint") + wireWords(0xd45ab096, 0x4a8537) + tlText("")
            engine.enqueue("account.getPassword", [.error("FLOOD_WAIT_7"), .error("OTHER"), .value(password)])
            let examples: [(AuthorizationCode, String, Data)] = [
                (.phoneCode("00251"), "invalidCode", tlText("00251")),
                (.emailVerification(.emailCode("00052")), "invalidCode", wireWords(0x922e55a9) + tlText("00052")),
                (.emailVerification(.appleToken("fixture-apple")), "invalidEmailToken", wireWords(0x96d074fd) + tlText("fixture-apple")),
                (.emailVerification(.googleToken("fixture-google")), "invalidEmailAddress", wireWords(0xdb909ec2) + tlText("fixture-google"))
            ]
            for (code, expected, _) in examples {
                XCTAssertEqual(try error(authorizeWithCode(accountManager: manager, account: account, code: code, termsOfService: nil, forcedPasswordSetupNotice: { _ in nil })), expected)
                XCTAssertEqual(try state(account), original)
            }
            let code = examples[3].0
            for expected in ["codeExpired", "limitExceeded", "generic", "limitExceeded", "generic"] {
                XCTAssertEqual(try error(authorizeWithCode(accountManager: manager, account: account, code: code, termsOfService: nil, forcedPasswordSetupNotice: { _ in nil })), expected)
                XCTAssertEqual(try state(account), original)
            }
            let result = try XCTUnwrap(try values(authorizeWithCode(accountManager: manager, account: account, code: code, termsOfService: nil, forcedPasswordSetupNotice: { _ in nil })).first)
            guard case .loggedIn = result else { return XCTFail("Expected transition to password entry") }
            XCTAssertEqual(try state(account), .passwordEntry(hint: "Fixture hint", number: phone, code: code, suggestReset: false, syncContacts: false))

            let prefix = tlText(phone) + tlText(fixtureHash)
            let signIn: [Data] = [
                wireWords(0x8d52a951, 1) + prefix + examples[0].2,
                wireWords(0x8d52a951, 2) + prefix + examples[1].2,
                wireWords(0x8d52a951, 2) + prefix + examples[2].2,
                wireWords(0x8d52a951, 2) + prefix + examples[3].2
            ]
            checkRPC("auth.signIn", signIn + Array(repeating: signIn[3], count: 6), in: engine)
            checkRPC("account.getPassword", Array(repeating: wireWords(0x548a30f5), count: 3), in: engine)
        }
    }

    func testSignUpStoresServerTermsNoticesAndCurrentAccount() throws {
        try withUnauthorized { account, manager, engine in
            let oldId = try first(manager.transaction { transaction in
                let id = transaction.createRecord([.sortOrder(AccountSortOrderAttribute(order: 9))])
                transaction.setCurrentId(id)
                return id
            })
            let original = confirmation()
            try setState(original, in: account)
            let localTerms = UnauthorizedAccountTermsOfService(id: "local", text: "Local terms", entities: [], ageConfirmation: nil)
            let serverTerms = UnauthorizedAccountTermsOfService(id: "fixture-tos", text: "Server terms", entities: [], ageConfirmation: 16)
            let wireTerms = [
                wireWords(0x44747e9a, 3, 0x780a0310, 2, 0x7d748d04), tlText("fixture-tos"), tlText("Server terms"), wireVector([]), wireWords(16)
            ].reduce(Data(), +)
            engine.enqueue("auth.signIn", [.error("PHONE_NUMBER_UNOCCUPIED"), .value(wireTerms)])
            let login = authorizeWithCode(accountManager: manager, account: account, code: .phoneCode("00061"), termsOfService: localTerms, forcedPasswordSetupNotice: { _ in nil })
            let firstResult = try XCTUnwrap(try values(login).first)
            guard case let .signUp(local) = firstResult else { return XCTFail("Expected unoccupied number to request sign-up") }
            XCTAssertEqual(local.termsOfService, localTerms)
            XCTAssertFalse(local.simCheckRequired)
            let secondResult = try XCTUnwrap(try values(login).first)
            guard case let .signUp(signUp) = secondResult else { return XCTFail("Expected server to request sign-up") }
            XCTAssertEqual(signUp.number, phone)
            XCTAssertEqual(signUp.codeHash, fixtureHash)
            XCTAssertEqual(signUp.code, .phoneCode("00061"))
            XCTAssertEqual(signUp.termsOfService, serverTerms)
            XCTAssertTrue(signUp.simCheckRequired)
            XCTAssertFalse(signUp.syncContacts)
            XCTAssertEqual(try state(account), original)
            XCTAssertTrue(try values(beginSignUp(account: account, data: signUp)).isEmpty)
            let pending = UnauthorizedAccountStateContents.signUp(number: phone, codeHash: fixtureHash, firstName: "", lastName: "", termsOfService: serverTerms, syncContacts: false, simCheckRequired: true)
            XCTAssertEqual(try state(account), pending)

            let forcedKey = NoticeEntryKey(namespace: ValueBoxKey("contract"), key: ValueBoxKey("forced"))
            let simKey = NoticeEntryKey(namespace: ValueBoxKey("contract"), key: ValueBoxKey("sim"))
            let forced = CodableEntry(data: Data([7]))
            let sim = CodableEntry(data: Data([1]))
            engine.enqueue("auth.signUp", [
                .error("FIRSTNAME_INVALID"), .error("LASTNAME_INVALID"), .error("PHONE_CODE_EXPIRED"),
                .value(wireWords(0x44747e9a, 0)),
                .value(authorization(peer: 77, phone: "42001", days: 7))
            ])
            let submit = signUpWithName(accountManager: manager, account: account, firstName: "Fixture", lastName: "Person", avatarData: nil, avatarVideo: nil, videoStartTimestamp: nil, disableJoinNotifications: true, forcedPasswordSetupNotice: { days in
                XCTAssertEqual(days, 7)
                return (forcedKey, forced)
            }, simCheckRequiredNotice: { (simKey, sim) })
            for expected in ["invalidFirstName", "invalidLastName", "codeExpired", "generic"] {
                XCTAssertEqual(try error(submit), expected)
                XCTAssertEqual(try state(account), pending)
            }
            _ = try values(submit)
            let snapshot = try first(account.postbox.transaction { transaction in
                (transaction.getState() as? AuthorizedAccountState, transaction.getNoticeEntry(key: forcedKey), transaction.getNoticeEntry(key: simKey))
            })
            XCTAssertEqual(snapshot.0?.peerId, PeerId(77))
            XCTAssertEqual(snapshot.0?.masterDatacenterId, 2)
            XCTAssertEqual(snapshot.1, forced)
            XCTAssertEqual(snapshot.2, sim)
            let records = try first(manager.transaction { transaction in
                (transaction.getCurrent()?.0, transaction.getCurrentAuth()?.id, transaction.getRecords())
            })
            XCTAssertEqual(records.0, account.id)
            XCTAssertNil(records.1)
            XCTAssertEqual(Set(records.2.map(\.id)), [oldId, account.id])
            let newRecord = try XCTUnwrap(records.2.first(where: { $0.id == account.id }))
            XCTAssertEqual(newRecord.attributes.count, 3)
            XCTAssertTrue(newRecord.attributes.contains {
                if case .supportUserInfo = $0 { return true }
                return false
            })
            XCTAssertTrue(newRecord.attributes.contains {
                if case let .environment(value) = $0 { return value.environment == .test }
                return false
            })
            XCTAssertTrue(newRecord.attributes.contains {
                if case let .sortOrder(value) = $0 { return value.order == 10 }
                return false
            })
            let signIn = wireWords(0x8d52a951, 1) + tlText(phone) + tlText(fixtureHash) + tlText("00061")
            let signUpRequest = [wireWords(0xaac7b717, 1), tlText(phone), tlText(fixtureHash), tlText("Fixture"), tlText("Person")].reduce(Data(), +)
            checkRPC("auth.signIn", [signIn, signIn], in: engine)
            checkRPC("auth.signUp", Array(repeating: signUpRequest, count: 5), in: engine)
        }
    }

    func testSignInStoresAuthorizedStateContactPreferenceAndPasswordNotice() throws {
        try withUnauthorized { account, manager, engine in
            try setState(confirmation(), in: account)
            let key = NoticeEntryKey(namespace: ValueBoxKey("contract"), key: ValueBoxKey("sign-in"))
            let notice = CodableEntry(data: Data([12]))
            engine.enqueue("auth.signIn", [.value(authorization(peer: 81, phone: "15550123", days: 12))])
            let result = try XCTUnwrap(try values(authorizeWithCode(accountManager: manager, account: account, code: .phoneCode("00181"), termsOfService: nil, forcedPasswordSetupNotice: { days in
                XCTAssertEqual(days, 12)
                return (key, notice)
            })).first)
            guard case .loggedIn = result else { return XCTFail("Expected signed-in result") }

            let stored = try first(account.postbox.transaction { transaction in
                (transaction.getState() as? AuthorizedAccountState,
                 transaction.getPreferencesEntry(key: PreferencesKeys.contactsSettings)?.get(ContactsSettings.self),
                 transaction.getNoticeEntry(key: key))
            })
            XCTAssertEqual(stored.0?.peerId, PeerId(81))
            XCTAssertEqual(stored.0?.isTestingEnvironment, true)
            XCTAssertEqual(stored.1?.synchronizeContacts, false)
            XCTAssertEqual(stored.2, notice)
            let records = try first(manager.transaction { ($0.getCurrent(), $0.getCurrentAuth()) })
            XCTAssertEqual(records.0?.0, account.id)
            XCTAssertEqual(records.0?.1.count, 2)
            XCTAssertNil(records.1)
            let request = [wireWords(0x8d52a951, 1), tlText(phone), tlText(fixtureHash), tlText("00181")].reduce(Data(), +)
            checkRPC("auth.signIn", [request], in: engine)
        }
    }

    func testResetAccountUpdatesWaitAndClearsOnlyEligibleState() throws {
        try withUnauthorized { account, _, engine in
            let password = UnauthorizedAccountStateContents.passwordEntry(hint: "Fixture hint", number: phone, code: .phoneCode("11111"), suggestReset: true, syncContacts: false)
            try setState(password, in: account)
            engine.enqueue("account.deleteAccount", [
                .error("2FA_RECENT_CONFIRM"), .error("2FA_CONFIRM_WAIT_invalid"), .error("OTHER"),
                .error("2FA_CONFIRM_WAIT_120"), .error("2FA_CONFIRM_WAIT_180"),
                .value(wireWords(0x997275b5)), .value(wireWords(0x997275b5))
            ])
            for expected in ["limitExceeded", "generic", "generic"] {
                XCTAssertEqual(try error(performAccountReset(account: account)), expected)
                XCTAssertEqual(try state(account), password)
            }
            for delay in [Int32(120), 180] {
                let before = Int32(Date().timeIntervalSince1970)
                XCTAssertEqual(try values(performAccountReset(account: account)).count, 1)
                let after = Int32(Date().timeIntervalSince1970)
                guard case let .awaitingAccountReset(until, number, sync) = try state(account) else {
                    return XCTFail("Expected account-reset wait")
                }
                XCTAssertGreaterThanOrEqual(until, before + delay)
                XCTAssertLessThanOrEqual(until, after + delay)
                XCTAssertEqual(number, phone)
                XCTAssertFalse(sync)
            }
            XCTAssertEqual(try values(performAccountReset(account: account)).count, 1)
            XCTAssertEqual(try state(account), .empty)
            let unrelated = confirmation()
            try setState(unrelated, in: account)
            XCTAssertEqual(try values(performAccountReset(account: account)).count, 1)
            XCTAssertEqual(try state(account), unrelated)
            checkRPC("account.deleteAccount", Array(repeating: wireWords(0xa2c0cf74, 0, 0), count: 7), in: engine)
        }
    }

    func testPasswordRecoveryCheckAndMissingCodeReportUseOpaqueSyntheticInputs() throws {
        try withAccount { account, engine in
            engine.enqueue("auth.checkRecoveryPassword", [
                .value(wireWords(0x997275b5)), .error("FLOOD_WAIT_8"), .error("PASSWORD_RECOVERY_EXPIRED"), .error("CODE_INVALID")
            ])
            XCTAssertTrue(try values(_internal_checkPasswordRecoveryCode(network: account.network, code: "00027")).isEmpty)
            for expected in ["limitExceeded", "expired", "invalidCode"] {
                XCTAssertEqual(try error(_internal_checkPasswordRecoveryCode(network: account.network, code: "00027")), expected)
            }
            engine.enqueue("auth.reportMissingCode", [.value(wireWords(0xbc799737)), .error("OTHER")])
            XCTAssertTrue(try values(_internal_reportMissingCode(network: account.network, phoneNumber: phone, phoneCodeHash: fixtureHash, mnc: "001")).isEmpty)
            XCTAssertEqual(try error(_internal_reportMissingCode(network: account.network, phoneNumber: phone, phoneCodeHash: fixtureHash, mnc: "001")), "generic")
            engine.enqueue("account.invalidateSignInCodes", [.value(wireWords(0x997275b5))])
            XCTAssertTrue(try values(_internal_invalidateLoginCodes(network: account.network, codes: ["00111", "00222"])).isEmpty)
            checkRPC("auth.checkRecoveryPassword", Array(repeating: wireWords(0x0d36bf79) + tlText("00027"), count: 4), in: engine)
            let report = [wireWords(0xcb9deff6), tlText(phone), tlText(fixtureHash), tlText("001")].reduce(Data(), +)
            checkRPC("auth.reportMissingCode", [report, report], in: engine)
            checkRPC("account.invalidateSignInCodes", [wireWords(0xca8ae8ba) + wireVector([tlText("00111"), tlText("00222")])], in: engine)
        }
    }
}
