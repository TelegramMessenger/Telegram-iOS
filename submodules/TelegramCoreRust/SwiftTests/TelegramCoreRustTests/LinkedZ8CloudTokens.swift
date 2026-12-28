#if RUST_REFERENCE
import Foundation
import ObjectiveC
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private final class Z8CloudStore {
    private let stored: NSArray?
    private let lock = NSLock()
    private var written: [[String]] = []

    init(_ entries: [[NSNumber]]?) {
        self.stored = entries.map { entries in
            entries.map { units -> NSString in
                let characters = units.map { $0.uint16Value }
                return NSString(characters: characters, length: characters.count)
            } as NSArray
        }
    }

    var writes: [[String]] {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.written
    }

    func during<T>(_ body: () throws -> T) throws -> T {
        let storeClass: AnyClass = object_getClass(NSUbiquitousKeyValueStore.default)!
        let getter = class_getInstanceMethod(storeClass, NSSelectorFromString("objectForKey:"))!
        let setter = class_getInstanceMethod(storeClass, NSSelectorFromString("setObject:forKey:"))!
        let stored = self.stored
        let get: @convention(block) (AnyObject, NSString) -> Any? = { _, key in
            key == "T_SLTokens" ? stored : nil
        }
        let set: @convention(block) (AnyObject, AnyObject?, NSString) -> Void = { [weak self] _, value, key in
            guard let self, key == "T_SLTokens" else {
                return
            }
            self.lock.lock()
            self.written.append(value as? [String] ?? [])
            self.lock.unlock()
        }
        let previousGetter = method_setImplementation(getter, imp_implementationWithBlock(get))
        let previousSetter = method_setImplementation(setter, imp_implementationWithBlock(set))
        defer {
            method_setImplementation(getter, previousGetter)
            method_setImplementation(setter, previousSetter)
        }
        return try body()
    }
}

private func z8Outcome<T>(_ signal: Signal<T, AuthorizationCodeRequestError>, _ value: @escaping (T) -> Any) -> [Any] {
    let ended = XCTestExpectation(description: "ended")
    let events = Atomic<[Any]>(value: [])
    let disposable = signal.start(next: { next in
        _ = events.modify { $0 + [value(next)] }
    }, error: { error in
        _ = events.modify { $0 + [["error", String(describing: error)]] }
        ended.fulfill()
    }, completed: {
        _ = events.modify { $0 + ["done"] }
        ended.fulfill()
    })
    if XCTWaiter.wait(for: [ended], timeout: 20) != .completed {
        _ = events.modify { $0 + ["pending"] }
    }
    disposable.dispose()
    return events.with { $0 }
}

private func z8Code(_ contents: UnauthorizedAccountStateContents) -> Any {
    switch contents {
    case let .confirmationCodeEntry(number, type, hash, timeout, nextType, syncContacts, _, _):
        return ["code", number, String(describing: type), hash, timeout.map { $0 as Any } ?? NSNull(), nextType.map { $0.rawValue as Any } ?? NSNull(), syncContacts] as [Any]
    case let .passwordEntry(hint, _, _, _, _):
        return ["password", hint] as [Any]
    default:
        return ["other"]
    }
}

func observeLinkedZ8CloudTokens(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let cloud = Z8CloudStore(input["cloud"] as? [[NSNumber]])
    var out: [String: Any] = [:]
    try host.withAccount { account, engine in
        for (method, replies) in (input["replies"] as? [String: [[UInt8]]]) ?? [:] {
            engine.enqueue(method, replies.map { .value(Data($0)) })
        }
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: account.basePath + "/z8-cloud", isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        defer { host.drainManager(manager) }
        let record = try host.first(manager.transaction { $0.createAuth([]) })!
        let arguments = NetworkInitializationArguments(apiId: 1, apiHash: "fixture", languagesCategory: "", appVersion: "1", voipMaxLayer: 0, voipVersions: [], appData: .single(nil), externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .single(nil) }, autolockDeadine: .single(nil), encryptionProvider: SessionContractEncryptionProvider(), deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: engine)
        let login = UnauthorizedAccount(accountManager: manager, networkArguments: arguments, id: record.id, rootPath: account.basePath, basePath: account.basePath, testingEnvironment: true, postbox: account.postbox, network: account.network, shouldKeepAutoConnection: false)
        let localTokens: () throws -> [[UInt8]] = {
            try host.first(manager.transaction { $0.getStoredLoginTokens().map { Array($0) } })
        }
        let currentState: () throws -> Any = {
            try host.first(account.postbox.transaction { transaction -> Any in
                guard let state = transaction.getState() as? UnauthorizedAccountState else {
                    return NSNull()
                }
                return z8Code(state.contents)
            })
        }
        try cloud.during {
            switch input["kind"] as! String {
            case "store":
                let seeded = (input["local"] as! [[UInt8]]).map { Data($0) }
                _ = try host.first(manager.transaction { $0.setStoredLoginTokens(seeded) })
                storeFutureLoginToken(accountManager: manager, token: Data(input["token"] as! [UInt8]))
                out["local"] = try localTokens()
            case "send":
                let seeded = (input["local"] as! [[UInt8]]).map { Data($0) }
                _ = try host.first(manager.transaction { $0.setStoredLoginTokens(seeded) })
                let signal = sendAuthorizationCode(accountManager: manager, account: login, phoneNumber: "+100", apiId: 7, apiHash: "hash", pushNotificationConfiguration: nil, firebaseSecretStream: .never(), syncContacts: true, forcedPasswordSetupNotice: { _ in nil })
                out["outcome"] = z8Outcome(signal) { result -> Any in
                    if case let .sentCode(value) = result {
                        return ["sent", value === login] as [Any]
                    }
                    return ["loggedIn"]
                }
                out["local"] = try localTokens()
                out["state"] = try currentState()
            case "resend":
                if let seed = input["seed"] as? String {
                    let contents: UnauthorizedAccountStateContents = seed == "password"
                        ? .passwordEntry(hint: "h", number: nil, code: nil, suggestReset: false, syncContacts: false)
                        : .confirmationCodeEntry(number: "+100", type: .sms(length: 5), hash: "h0", timeout: 60, nextType: .call, syncContacts: true, previousCodeEntry: nil, usePrevious: false)
                    _ = try host.first(account.postbox.transaction { transaction in
                        transaction.setState(UnauthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, contents: contents))
                    })
                }
                let signal = resendAuthorizationCode(accountManager: manager, account: login, apiId: 7, apiHash: "hash", firebaseSecretStream: .never())
                out["outcome"] = z8Outcome(signal) { _ in "value" }
                out["state"] = try currentState()
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        out["requests"] = (input["methods"] as! [String]).map { engine.payloads($0).map { Array($0) } }
    }
    out["cloudWrites"] = cloud.writes
    return out
}
#endif
