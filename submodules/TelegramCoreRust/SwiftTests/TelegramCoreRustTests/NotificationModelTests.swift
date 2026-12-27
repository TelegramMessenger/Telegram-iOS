import XCTest
import Postbox
@testable import TelegramCore

final class NotificationModelTests: XCTestCase {
    func testDefaultsShowUpInUnreadCount() {
        let settings = TelegramPeerNotificationSettings.defaultSettings

        XCTAssertEqual(settings.muteState, .unmuted)
        XCTAssertEqual(settings.messageSound, .default)
        XCTAssertEqual(settings.displayPreviews, .default)
        XCTAssertEqual(settings.storySettings.mute, .default)
        XCTAssertEqual(settings.storySettings.hideSender, .default)
        XCTAssertEqual(settings.storySettings.sound, .default)
        XCTAssertFalse(settings.isRemovedFromTotalUnreadCount(default: true))
        guard case .none = settings.behavior else {
            return XCTFail("Default settings must not schedule a reset")
        }
    }

    func testEqualityObservesEachMessageAndStorySetting() {
        func make(
            mute: PeerMuteState = .muted(until: 120),
            sound: PeerMessageSound = .cloud(fileId: 1001),
            previews: PeerNotificationDisplayPreviews = .hide,
            storyMute: PeerStoryNotificationSettings.Mute = .unmuted,
            storySender: PeerStoryNotificationSettings.HideSender = .show,
            storySound: PeerMessageSound = .none
        ) -> TelegramPeerNotificationSettings {
            TelegramPeerNotificationSettings(
                muteState: mute, messageSound: sound, displayPreviews: previews,
                storySettings: PeerStoryNotificationSettings(mute: storyMute, hideSender: storySender, sound: storySound)
            )
        }

        let settings = make()
        let matching = make()
        let different = [
            ("mute timestamp", make(mute: .muted(until: 121))),
            ("message sound ID", make(sound: .cloud(fileId: 1002))),
            ("message previews", make(previews: .show)),
            ("story mute", make(storyMute: .muted)),
            ("story sender", make(storySender: .hide)),
            ("story sound", make(storySound: .default))
        ]

        XCTAssertEqual(settings, matching)
        XCTAssertTrue(settings.isEqual(to: matching))
        for (field, changed) in different {
            XCTAssertNotEqual(settings, changed, field)
            XCTAssertFalse(settings.isEqual(to: changed), field)
        }
    }

    func testUpdatesReplaceOneSettingAndPreserveTheOthers() {
        let stories = PeerStoryNotificationSettings(mute: .unmuted, hideSender: .show, sound: .none)
        let settings = TelegramPeerNotificationSettings(muteState: .muted(until: 120), messageSound: .cloud(fileId: 1001), displayPreviews: .hide, storySettings: stories)
        let newStories = PeerStoryNotificationSettings(mute: .muted, hideSender: .hide, sound: .cloud(fileId: 1002))

        let changedMute = settings.withUpdatedMuteState(.unmuted)
        let changedSound = settings.withUpdatedMessageSound(.none)
        let changedPreviews = settings.withUpdatedDisplayPreviews(.show)
        let changedStories = settings.withUpdatedStorySettings(newStories)

        assertSettings(changedMute, mute: .unmuted, sound: .cloud(fileId: 1001), previews: .hide, stories: stories)
        assertSettings(changedSound, mute: .muted(until: 120), sound: .none, previews: .hide, stories: stories)
        assertSettings(changedPreviews, mute: .muted(until: 120), sound: .cloud(fileId: 1001), previews: .show, stories: stories)
        assertSettings(changedStories, mute: .muted(until: 120), sound: .cloud(fileId: 1001), previews: .hide, stories: newStories)
        assertSettings(settings, mute: .muted(until: 120), sound: .cloud(fileId: 1001), previews: .hide, stories: stories)
    }

    func testTimedMuteSchedulesResetButIndefiniteMuteRemains() throws {
        let stories = PeerStoryNotificationSettings(mute: .muted, hideSender: .hide, sound: .none)
        let timed = TelegramPeerNotificationSettings(muteState: .muted(until: 2147483646), messageSound: .cloud(fileId: 1001), displayPreviews: .hide, storySettings: stories)
        let indefinite = TelegramPeerNotificationSettings(muteState: .muted(until: 2147483647), messageSound: .cloud(fileId: 1001), displayPreviews: .hide, storySettings: stories)
        let inherited = TelegramPeerNotificationSettings(muteState: .default, messageSound: .cloud(fileId: 1001), displayPreviews: .hide, storySettings: stories)

        XCTAssertTrue(timed.isRemovedFromTotalUnreadCount(default: false))
        XCTAssertTrue(indefinite.isRemovedFromTotalUnreadCount(default: false))
        XCTAssertFalse(inherited.isRemovedFromTotalUnreadCount(default: false))
        XCTAssertTrue(inherited.isRemovedFromTotalUnreadCount(default: true))
        guard case let .reset(timestamp, value) = timed.behavior else {
            return XCTFail("Finite mute must schedule a reset")
        }
        XCTAssertEqual(timestamp, 2147483646)
        let reset = try XCTUnwrap(value as? TelegramPeerNotificationSettings)
        assertSettings(reset, mute: .unmuted, sound: .cloud(fileId: 1001), previews: .hide, stories: stories)
        guard case .none = indefinite.behavior, case .none = inherited.behavior else {
            return XCTFail("Indefinite and inherited mute states must not schedule resets")
        }
    }

    func testJSONCodecPreservesNestedSettingsAndExactSoundId() throws {
        let stories = PeerStoryNotificationSettings(mute: .muted, hideSender: .hide, sound: .none)
        let settings = TelegramPeerNotificationSettings(muteState: .muted(until: 2147483646), messageSound: .cloud(fileId: 9007199254740993), displayPreviews: .hide, storySettings: stories)
        let fixture = Data(#"{"muteState":{"m.v":1,"m.u":2147483646},"messageSound":{"s.v":4,"s.cloud.fileId":9007199254740993},"displayPreviews":{"p.v":2},"stor":{"m":2,"hs":1,"s":{"s.v":0}}}"#.utf8)

        let decoded = try JSONDecoder().decode(TelegramPeerNotificationSettings.self, from: fixture)
        let encoded = try JSONEncoder().encode(settings)

        assertSettings(decoded, mute: .muted(until: 2147483646), sound: .cloud(fileId: 9007199254740993), previews: .hide, stories: stories)
        let actual = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? NSDictionary)
        let expected = try XCTUnwrap(JSONSerialization.jsonObject(with: fixture) as? NSDictionary)
        XCTAssertEqual(actual, expected)
    }

    func testLegacyJSONAndPostboxRecordsDefaultStorySettings() throws {
        let fixture = Data(#"{"muteState":{"m.v":2},"messageSound":{"s.v":1,"s.i":2},"displayPreviews":{"p.v":1}}"#.utf8)
        let stored = PostboxEncoder()
        stored.encodeInt32(2, forKey: "m.v")
        stored.encodeInt32(2, forKey: "s.v")
        stored.encodeInt32(3, forKey: "s.i")
        stored.encodeInt32(1, forKey: "p.v")

        let decodedJSON = try JSONDecoder().decode(TelegramPeerNotificationSettings.self, from: fixture)
        let decodedPostbox = TelegramPeerNotificationSettings(decoder: PostboxDecoder(buffer: MemoryBuffer(data: stored.makeData())))

        let stories = PeerStoryNotificationSettings(mute: .default, hideSender: .default, sound: .default)
        assertSettings(decodedJSON, mute: .unmuted, sound: .cloud(fileId: 5078299559046677210), previews: .show, stories: stories)
        assertSettings(decodedPostbox, mute: .unmuted, sound: .cloud(fileId: 5078299559046677203), previews: .show, stories: stories)
    }

    func testPostboxCodecWritesFlatMessageSettingsAndNestedStorySettings() throws {
        let stories = PeerStoryNotificationSettings(mute: .unmuted, hideSender: .show, sound: .cloud(fileId: 9007199254740995))
        let settings = TelegramPeerNotificationSettings(muteState: .muted(until: 3600), messageSound: .cloud(fileId: 9007199254740993), displayPreviews: .hide, storySettings: stories)
        let encoder = PostboxEncoder()

        settings.encode(encoder)
        let buffer = MemoryBuffer(data: encoder.makeData())
        let fields = PostboxDecoder(buffer: buffer)
        let decoded = TelegramPeerNotificationSettings(decoder: PostboxDecoder(buffer: buffer))

        XCTAssertEqual(fields.decodeOptionalInt32ForKey("m.v"), 1)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("m.u"), 3600)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("s.v"), 4)
        XCTAssertEqual(fields.decodeOptionalInt64ForKey("s.cloud.fileId"), 9007199254740993)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("p.v"), 2)
        let storedStory = try XCTUnwrap(fields.decode(PeerStoryNotificationSettings.self, forKey: "stor"))
        XCTAssertEqual(storedStory.mute, .unmuted)
        XCTAssertEqual(storedStory.hideSender, .show)
        XCTAssertEqual(storedStory.sound, .cloud(fileId: 9007199254740995))
        assertSettings(decoded, mute: .muted(until: 3600), sound: .cloud(fileId: 9007199254740993), previews: .hide, stories: stories)
    }

    private func assertSettings(
        _ actual: TelegramPeerNotificationSettings,
        mute: PeerMuteState,
        sound: PeerMessageSound,
        previews: PeerNotificationDisplayPreviews,
        stories: PeerStoryNotificationSettings,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(actual.muteState, mute, file: file, line: line)
        XCTAssertEqual(actual.messageSound, sound, file: file, line: line)
        XCTAssertEqual(actual.displayPreviews, previews, file: file, line: line)
        XCTAssertEqual(actual.storySettings.mute, stories.mute, file: file, line: line)
        XCTAssertEqual(actual.storySettings.hideSender, stories.hideSender, file: file, line: line)
        XCTAssertEqual(actual.storySettings.sound, stories.sound, file: file, line: line)
    }
}
