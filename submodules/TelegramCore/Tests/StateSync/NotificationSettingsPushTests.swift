import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// A notification setting changed here is sent again after a server timeout, not taken as sent.
final class NotificationSettingsPushTests: StateSyncTestCase {
    private let updateNotifySettings = "account.updateNotifySettings"
    private let muted = TelegramPeerNotificationSettings.defaultSettings.withUpdatedMuteState(.muted(until: Int32.max))

    private func startLoop(_ signal: Signal<Void, NoError>) {
        let disposable = signal.start()
        self.addTeardownBlock {
            disposable.dispose()
        }
    }

    private func count(_ name: String) -> Int {
        return self.server.requestNames.filter { $0 == name }.count
    }

    private func muteChat() -> PeerId {
        self.launchIdle()
        let peerId = self.seedUserChat(200)
        let muted = self.muted
        self.fixture.transaction { transaction -> Void in
            transaction.updatePendingPeerNotificationSettings(peerId: peerId, settings: muted)
        }
        return peerId
    }

    private func hasPendingSettings(_ peerId: PeerId) -> Bool? {
        return self.fixture.transaction { $0.getPendingPeerNotificationSettings(peerId) != nil }
    }

    func testAMutedChatIsSentAgainAfterATimeout() {
        let peerId = self.muteChat()
        self.server.on(self.updateNotifySettings, .error(code: -503, text: "Timeout"))
        self.server.on(self.updateNotifySettings, .hold)
        self.startLoop(managedPendingPeerNotificationSettings(postbox: self.fixture.postbox, network: self.network))

        XCTAssertTrue(self.server.waitForRequest(self.updateNotifySettings, count: 2))
        XCTAssertEqual(self.hasPendingSettings(peerId), true)
        XCTAssertTrue(self.server.release(self.updateNotifySettings, with: .result(Api.Bool.boolTrue)))
        self.fixture.eventually { self.hasPendingSettings(peerId) == false }
        XCTAssertEqual(self.count(self.updateNotifySettings), 2)
    }

    func testAMutedChatTheServerRefusesIsSentOnce() {
        let peerId = self.muteChat()
        self.server.on(self.updateNotifySettings, .error(code: 400, text: "PEER_ID_INVALID"))
        self.startLoop(managedPendingPeerNotificationSettings(postbox: self.fixture.postbox, network: self.network))

        self.fixture.eventually { self.hasPendingSettings(peerId) == false }
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(self.count(self.updateNotifySettings), 1)
    }

    func testGlobalSettingsAreSentAgainAfterATimeout() {
        self.launchIdle()
        let postbox = self.fixture.postbox!
        let _ = self.fixture.wait(updateGlobalNotificationSettingsInteractively(postbox: postbox, { $0 }))
        let _ = self.fixture.wait(updateGlobalNotificationSettingsInteractively(postbox: postbox, { settings in
            var settings = settings
            settings.privateChats.enabled = false
            return settings
        }))
        let contacts = "account.setContactSignUpNotification"
        let reactions = "account.setReactionsNotifySettings"
        self.server.always(self.updateNotifySettings, { _ in .result(Api.Bool.boolTrue) })
        self.server.always(reactions, { _ in .result(Api.ReactionsNotifySettings.reactionsNotifySettings(.init(flags: 0, messagesNotifyFrom: nil, storiesNotifyFrom: nil, pollVotesNotifyFrom: nil, sound: .notificationSoundDefault, showPreviews: .boolTrue))) })
        self.server.on(contacts, .error(code: -503, text: "Timeout"))
        self.server.on(contacts, .hold)
        self.startLoop(managedGlobalNotificationSettings(postbox: postbox, network: self.network, fetches: false))

        XCTAssertTrue(self.server.waitForRequest(contacts, count: 2))
        XCTAssertEqual(self.hasUnsentGlobalSettings(), true)
        XCTAssertTrue(self.server.release(contacts, with: .result(Api.Bool.boolTrue)))
        self.fixture.eventually { self.hasUnsentGlobalSettings() == false }
        XCTAssertEqual(self.count(self.updateNotifySettings), 3)
    }

    private func hasUnsentGlobalSettings() -> Bool? {
        return self.fixture.transaction { transaction -> Bool in
            return transaction.getPreferencesEntry(key: PreferencesKeys.globalNotifications)?.get(GlobalNotificationSettings.self)?.toBeSynchronized != nil
        }
    }
}
