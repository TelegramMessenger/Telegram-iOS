#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func z3aBoostBytes(_ value: Any) -> Data {
    Data((value as! [NSNumber]).map(\.uint8Value))
}

func observeLinkedZ3aBoostTasks(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let kind = input["kind"] as! String
    switch kind {
    case "channelBoostEquality":
        let base = ChannelBoostStatus(
            level: 2,
            boosts: 10,
            giftBoosts: 1,
            currentLevelBoosts: 5,
            nextLevelBoosts: 15,
            premiumAudience: StatsPercentValue(value: 10, total: 100),
            url: "https://t.me/boost/a",
            prepaidGiveaways: [],
            boostedByMe: false
        )
        let diffCurrent = ChannelBoostStatus(
            level: 2,
            boosts: 10,
            giftBoosts: 1,
            currentLevelBoosts: 6,
            nextLevelBoosts: 15,
            premiumAudience: StatsPercentValue(value: 10, total: 100),
            url: "https://t.me/boost/a",
            prepaidGiveaways: [],
            boostedByMe: false
        )
        let diffNext = ChannelBoostStatus(
            level: 2,
            boosts: 10,
            giftBoosts: 1,
            currentLevelBoosts: 5,
            nextLevelBoosts: 16,
            premiumAudience: StatsPercentValue(value: 10, total: 100),
            url: "https://t.me/boost/a",
            prepaidGiveaways: [],
            boostedByMe: false
        )
        let diffAudience = ChannelBoostStatus(
            level: 2,
            boosts: 10,
            giftBoosts: 1,
            currentLevelBoosts: 5,
            nextLevelBoosts: 15,
            premiumAudience: StatsPercentValue(value: 20, total: 100),
            url: "https://t.me/boost/a",
            prepaidGiveaways: [],
            boostedByMe: false
        )
        let diffUrl = ChannelBoostStatus(
            level: 2,
            boosts: 10,
            giftBoosts: 1,
            currentLevelBoosts: 5,
            nextLevelBoosts: 15,
            premiumAudience: StatsPercentValue(value: 10, total: 100),
            url: "https://t.me/boost/b",
            prepaidGiveaways: [],
            boostedByMe: false
        )
        let diffGiveaways = ChannelBoostStatus(
            level: 2,
            boosts: 10,
            giftBoosts: 1,
            currentLevelBoosts: 5,
            nextLevelBoosts: 15,
            premiumAudience: StatsPercentValue(value: 10, total: 100),
            url: "https://t.me/boost/a",
            prepaidGiveaways: [PrepaidGiveaway(id: 1, prize: .premium(months: 6), quantity: 3, date: 100)],
            boostedByMe: false
        )
        return [
            base == base,
            base == diffCurrent,
            base == diffNext,
            base == diffAudience,
            base == diffUrl,
            base == diffGiveaways
        ]
    case "taskManagerCoreCallbacksAndProxy":
        var result: [String: Any] = [:]
        try host.withAccount { account, engine in
            for (method, replies) in input["replies"] as! [String: [Any]] {
                engine.enqueue(method, replies.map { value -> ScriptedEngine.Reply in
                    if let err = value as? String { return .error(err) }
                    return .value(z3aBoostBytes(value))
                })
            }
            let tempRoot = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
            let mgrDir = tempRoot.appendingPathComponent("z3a-tasks-\(UUID().uuidString)")
            let mgr = AccountManager<TelegramAccountManagerTypes>(
                basePath: mgrDir.path,
                isTemporary: true,
                isReadOnly: false,
                useCaches: false,
                removeDatabaseOnError: true,
                accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {})
            )
            var tasks: AccountTaskManager?
            var stateManager: AccountStateManager?
            defer {
                tasks = nil
                stateManager = nil
                Account.sharedQueue.sync {}
                host.drainManager(mgr)
                try? FileManager.default.removeItem(at: mgrDir)
            }
            let accountId = try host.first(mgr.transaction { tx -> AccountRecordId in
                let id = tx.createRecord([])
                tx.setCurrentId(id)
                return id
            })
            _ = try host.first(account.postbox.transaction { tx -> Bool in
                tx.setState(AuthorizedAccountState(
                    isTestingEnvironment: true,
                    masterDatacenterId: 2,
                    peerId: account.peerId,
                    state: AuthorizedAccountState.State(pts: 10, qts: 1, date: 100, seq: 1),
                    invalidatedChannels: []
                ))
                return true
            })
            let sm = AccountStateManager(
                accountPeerId: account.peerId,
                accountManager: mgr,
                postbox: account.postbox,
                network: account.network,
                callSessionManager: nil,
                shouldKeepOnlinePresence: .single(false),
                applicationInForeground: .single(true),
                peerInputActivityManager: nil,
                auxiliaryMethods: account.auxiliaryMethods,
                ignoresShortSentMessages: false,
                syncCoreVariant: .core
            )
            stateManager = sm
            tasks = AccountTaskManager(
                accountId: accountId,
                stateManager: sm,
                accountManager: mgr,
                appVersion: "1",
                polledChannel: { _ in .never() },
                mediaReferenceRevalidationContext: MediaReferenceRevalidationContext(),
                isMainApp: true,
                testingEnvironment: true
            )
            Account.sharedQueue.sync {}
            sm.reset()
            _ = try host.first(sm.isUpdating |> filter { !$0 })
            Account.sharedQueue.sync {}
            let deadline1 = Date().addingTimeInterval(20.0)
            while Date() < deadline1 {
                let gotAll = engine.payloads("help.getTermsOfServiceUpdate").count >= 1
                    && engine.payloads("help.getAppUpdate").count >= 1
                    && engine.payloads("contacts.getBirthdays").count >= 1
                    && engine.payloads("help.getPromoData").count >= 1
                if gotAll { break }
                Thread.sleep(forTimeInterval: 0.01)
            }
            Account.sharedQueue.sync {}
            _ = try host.first(sm.addCustomOperation(.single(true)))
            let beforeProxyPromo = engine.payloads("help.getPromoData").count
            account.network.context.updateApiEnvironment { env in
                env?.withUpdatedSocksProxySettings(MTSocksProxySettings(ip: "127.0.0.1", port: 1080, username: nil, password: nil, secret: Data(repeating: 1, count: 16)))
            }
            _ = try host.first(account.network.contextProxyId |> filter { $0 != nil })
            Account.sharedQueue.sync {}
            _ = try host.first(sm.addCustomOperation(.single(true)))
            result = [
                "tos": engine.payloads("help.getTermsOfServiceUpdate").count,
                "appUpdate": engine.payloads("help.getAppUpdate").count,
                "birthdays": engine.payloads("contacts.getBirthdays").count,
                "promoInitial": beforeProxyPromo
            ]
        }
        return result
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif
