import Foundation
import XCTest
@testable import TelegramCore

final class SettingsDefaultsTests: XCTestCase {
    func testBrowserSettingsDefaultsAndUpdates() throws {
        try replay("settings-defaults", where: { $0["operation"] as? String != "api" }, evaluate: observeSettingsDefaults)
    }
}

private func browserException(_ input: [String: Any]) -> AccountWebBrowserException {
    AccountWebBrowserException(domain: input["domain"] as! String, url: input["url"] as! String,
                               title: input["title"] as! String, favicon: (input["favicon"] as? String).flatMap { Int64($0) })
}

private func browserSettings(_ input: [String: Any]) -> AccountWebBrowserSettings {
    AccountWebBrowserSettings(
        openExternalBrowser: input["external"] as! Bool,
        externalExceptions: (input["externalExceptions"] as! [[String: Any]]).map(browserException),
        inAppExceptions: (input["inAppExceptions"] as! [[String: Any]]).map(browserException),
        hash: Int64(input["hash"] as! String)!
    )
}

private func browserSnapshot(_ settings: AccountWebBrowserSettings) -> [String: Any] {
    func snapshot(_ exception: AccountWebBrowserException) -> [String: Any] {
        ["domain": exception.domain, "url": exception.url, "title": exception.title,
         "favicon": exception.favicon.map { String($0) as Any } ?? NSNull()]
    }
    return ["external": settings.openExternalBrowser, "hash": String(settings.hash),
            "externalExceptions": settings.externalExceptions.map(snapshot),
            "inAppExceptions": settings.inAppExceptions.map(snapshot)]
}

private func observeSettingsDefaults(_ input: [String: Any]) throws -> Any {
    switch input["operation"] as! String {
    case "default":
        return browserSnapshot(.defaultSettings)
    case "toggle":
        let state = browserSettings(input["settings"] as! [String: Any])
        return browserSnapshot(state.withUpdatedOpenExternalBrowser(input["external"] as! Bool))
    case "apply":
        let state = browserSettings(input["settings"] as! [String: Any])
        let exception = browserException(input["exception"] as! [String: Any])
        return browserSnapshot(state.withAppliedExceptionUpdate(openExternalBrowser: input["target"] as? Bool,
                                                                delete: input["delete"] as! Bool, exception: exception))
    case "codec":
        let data = Data((input["stored"] as! String).utf8)
        let decoder = JSONDecoder()
        guard let decoded = try? decoder.decode(AccountWebBrowserSettings.self, from: data) else {
            return ["accepted": false]
        }
        let roundTrip = try decoder.decode(AccountWebBrowserSettings.self, from: JSONEncoder().encode(decoded))
        return ["accepted": true, "value": browserSnapshot(roundTrip)] as [String: Any]
    default:
        fatalError("Unknown browser settings replay operation")
    }
}
