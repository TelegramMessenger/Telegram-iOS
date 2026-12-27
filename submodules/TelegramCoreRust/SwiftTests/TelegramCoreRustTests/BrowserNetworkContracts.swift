import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

final class BrowserNetworkContracts: OfflineAccountCase {
    private let link = AccountWebBrowserException(domain: "a.example", url: "https://a.example/", title: "Café", favicon: Int64.min)
    private let other = AccountWebBrowserException(domain: "b.example", url: "", title: "", favicon: nil)
    private let unchanged = ScriptedEngine.Reply.value(wireWords(0xc31c8f4e))
    private let frozen = ScriptedEngine.Reply.error("FROZEN_METHOD_INVALID")

    private func text(_ s: String) -> Data {
        var result = Data([UInt8(s.utf8.count)]) + Data(s.utf8)
        while result.count % 4 != 0 { result.append(0) }
        return result
    }

    private func entry(_ v: AccountWebBrowserException) -> Data {
        var data = wireWords(0x933ca597, v.favicon == nil ? 0 : 1)
        data += text(v.domain) + text(v.url) + text(v.title)
        if let id = v.favicon { data += wireLong(id) }
        return data
    }

    private func page(_ flags: UInt32, _ hash: Int64) -> ScriptedEngine.Reply {
        let data = wireWords(0x79eb8cb3, flags) + wireVector([entry(link)]) + wireVector([entry(other)])
        return .value(data + wireLong(hash))
    }

    private func settings(_ enabled: Bool, _ hash: Int64) -> AccountWebBrowserSettings {
        AccountWebBrowserSettings(openExternalBrowser: enabled, externalExceptions: [link], inAppExceptions: [other], hash: hash)
    }

    private func cached(_ account: Account) throws -> AccountWebBrowserSettings? {
        try first(account.postbox.transaction {
            $0.getPreferencesEntry(key: PreferencesKeys.webBrowserSettings)?.get(AccountWebBrowserSettings.self)
        })
    }

    func testRefreshForwardsHashOnlyWhenRequestedAndKeepsLastSuccess() throws {
        try withAccount { account, script in
            let method = "account.getWebBrowserSettings"
            script.enqueue(method, [unchanged, page(3, .max), unchanged, page(3, .max), .error("TL_BAD"), page(2, -9)])
            func refresh(_ send: Bool) throws -> RefreshOutcome {
                try first(synchronizeWebBrowserSettingsOnce(postbox: account.postbox, network: account.network, sendsHash: send))
            }
            XCTAssertEqual(try refresh(true), .answered(nextMillis: nil))
            XCTAssertNil(try cached(account))
            for send in [true, true, false] {
                XCTAssertEqual(try refresh(send), .answered(nextMillis: nil))
                XCTAssertEqual(try cached(account), settings(true, .max))
            }
            XCTAssertEqual(try refresh(true), .refused)
            XCTAssertEqual(try cached(account), settings(true, .max))
            XCTAssertEqual(try refresh(false), .answered(nextMillis: nil))
            XCTAssertEqual(try cached(account), settings(false, -9))
            let hashes: [Int64] = [0, 0, .max, 0, .max, 0]
            XCTAssertEqual(script.payloads(method), hashes.map { wireWords(0x56655768) + wireLong($0) })
        }
    }

    func testFetchEmitsCacheBeforeChangesAndSuppressesUnchangedOrFrozenAnswers() throws {
        try withAccount { account, script in
            let method = "account.getWebBrowserSettings"
            script.enqueue(method, [page(1, -8), unchanged, page(1, -8), frozen, page(0, 98)])
            func fetch(_ force: Bool) throws -> [AccountWebBrowserSettings] {
                let values = Atomic<[AccountWebBrowserSettings]>(value: [])
                let signal = _internal_getAccountWebBrowserSettings(postbox: account.postbox, network: account.network, forceUpdate: force)
                XCTAssertTrue(try terminal(signal |> map { value in
                    _ = values.modify { $0 + [value] }
                }))
                return values.with { $0 }
            }
            let old = settings(true, -8)
            XCTAssertEqual(try fetch(false), [.defaultSettings, old])
            for force in [false, true, false] { XCTAssertEqual(try fetch(force), [old]) }
            XCTAssertEqual(try fetch(true), [old, settings(false, 98)])
            XCTAssertEqual(try cached(account), settings(false, 98))
            let hashes: [Int64] = [0, -8, 0, -8, 0]
            XCTAssertEqual(script.payloads(method), hashes.map { wireWords(0x56655768) + wireLong($0) })
        }
    }

    func testRemoteChangesStoreServerChoiceAndDeletionKeepsNotModifiedState() throws {
        try withAccount { account, script in
            let update = "account.updateWebBrowserSettings"
            let delete = "account.deleteWebBrowserSettingsExceptions"
            script.enqueue(update, [unchanged, page(0, 31), frozen])
            let empty = wireWords(0x79eb8cb3, 1) + wireVector([]) + wireVector([]) + wireLong(-7)
            script.enqueue(delete, [unchanged, frozen, .value(empty)])
            for (index, value) in [false, true, true].enumerated() {
                XCTAssertTrue(try terminal(updateRemoteWebBrowserSettings(postbox: account.postbox, network: account.network, openExternalBrowser: value)))
                XCTAssertEqual(try cached(account), index == 0 ? .defaultSettings : settings(false, 31))
            }
            let removed = AccountWebBrowserSettings(openExternalBrowser: true, externalExceptions: [], inAppExceptions: [], hash: -7)
            for expected in [settings(false, 31), settings(false, 31), removed] {
                XCTAssertTrue(try terminal(deleteWebBrowserSettingsExceptions(postbox: account.postbox, network: account.network)))
                XCTAssertEqual(try cached(account), expected)
            }
            XCTAssertEqual(script.payloads(update), [0, 1, 1].map { wireWords(0x9adf82fe, $0) })
            XCTAssertEqual(script.payloads(delete), Array(repeating: wireWords(0x86a0765d), count: 3))
        }
    }

    func testToggleAppliesOrderedReplyUpdatesIndependentlyOfRequestedTarget() throws {
        try withAccount { account, script in
            func updates(_ rows: [Data]) -> ScriptedEngine.Reply {
                let data = wireWords(0x74ae4240) + wireVector(rows) + wireVector([]) + wireVector([])
                return .value(data + wireWords(11, 12))
            }
            let method = "account.toggleWebBrowserSettingsException"
            let addExternal = wireWords(0x140502d1, 1, 0x997275b5) + entry(link)
            let addInternal = wireWords(0x140502d1, 1, 0xbc799737) + entry(other)
            let remove = wireWords(0x140502d1, 2) + entry(link)
            script.enqueue(method, [updates([wireWords(0xa229dd06)]), frozen,
                updates([wireWords(0xc39a2ade, 3), addExternal, addInternal]), updates([remove])])
            func toggle(_ target: Bool?, _ delete: Bool) throws -> Bool {
                try first(toggleWebBrowserSettingsException(postbox: account.postbox, network: account.network, openExternalBrowser: target, delete: delete, url: "é"))
            }
            XCTAssertFalse(try toggle(nil, false))
            XCTAssertFalse(try toggle(false, true))
            XCTAssertNil(try cached(account))
            XCTAssertTrue(try toggle(true, false))
            XCTAssertEqual(try cached(account), settings(true, 0))
            XCTAssertTrue(try toggle(nil, true))
            XCTAssertEqual(try cached(account), AccountWebBrowserSettings(openExternalBrowser: true, externalExceptions: [], inAppExceptions: [other], hash: 0))
            let headers = [wireWords(0x60ed4229, 0), wireWords(0x60ed4229, 3, 0xbc799737), wireWords(0x60ed4229, 1, 0x997275b5), wireWords(0x60ed4229, 2)]
            XCTAssertEqual(script.payloads(method), headers.map { $0 + text("é") })
        }
    }
}
