#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func linkedBrowserSnapshot(_ settings: AccountWebBrowserSettings) -> [String: Any] {
    func entry(_ value: AccountWebBrowserException) -> [Any] {
        [value.domain, value.url, value.title, value.favicon as Any]
    }
    return ["external": settings.openExternalBrowser, "hash": settings.hash,
        "externalExceptions": settings.externalExceptions.map(entry), "inAppExceptions": settings.inAppExceptions.map(entry)]
}

func observeLinkedBrowser(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let replies = input["replies"] as! [String: [Any]]
        for (method, values) in replies {
            engine.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        let postbox = account.postbox
        let network = account.network
        for action in input["actions"] as! [[String: Any]] {
            let result: Any
            switch action["op"] as! String {
            case "refresh":
                let signal = synchronizeWebBrowserSettingsOnce(postbox: postbox, network: network, sendsHash: action["sendHash"] as! Bool)
                result = String(describing: try host.first(signal))
            case "fetch":
                let signal = _internal_getAccountWebBrowserSettings(postbox: postbox, network: network, forceUpdate: action["force"] as! Bool)
                let values = Atomic<[AccountWebBrowserSettings]>(value: [])
                let completed = try host.terminal(signal |> map { value in
                    _ = values.modify { $0 + [value] }
                })
                result = [completed, values.with { $0.map(linkedBrowserSnapshot) }] as [Any]
            case "update":
                result = try host.terminal(updateRemoteWebBrowserSettings(postbox: postbox, network: network, openExternalBrowser: action["external"] as! Bool))
            case "delete":
                result = try host.terminal(deleteWebBrowserSettingsExceptions(postbox: postbox, network: network))
            case "toggle":
                result = try host.first(toggleWebBrowserSettingsException(postbox: postbox, network: network,
                    openExternalBrowser: action["external"] as? Bool, delete: action["delete"] as! Bool, url: action["url"] as! String))
            default: throw CocoaError(.featureUnsupported)
            }
            let cached = try host.first(postbox.transaction {
                $0.getPreferencesEntry(key: PreferencesKeys.webBrowserSettings)?.get(AccountWebBrowserSettings.self)
            })
            trace.append([result, cached.map(linkedBrowserSnapshot) as Any])
        }
        for method in replies.keys { requests[method] = engine.payloads(method).map { Array($0) } }
    }
    return ["trace": trace, "requests": requests] as [String: Any]
}
#endif
