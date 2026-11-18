import XCTest
@testable import MessageWidget

/// widget-sandbox v0.2.2's WIDGET_MESSAGE_KINDS (packages/core/src/shared/sdk-policy.ts): the server's flags for each
/// kind of message, which the conformance runner and the DEBUG insertion pass as a message's context.
final class MessageKindTests: XCTestCase {
    func testTheMessageKindsMatchUpstream() {
        let viewer = MessageWidgetViewer(id: 7, firstName: "Tester")
        let table: [(String, MessageWidgetMessageKind, MessageWidgetContext)] = [
            ("private", .private, MessageWidgetContext(isCopy: false, canQuery: true, backgroundQuery: true, chatType: .private, viewer: viewer)),
            ("group", .group, MessageWidgetContext(isCopy: false, canQuery: true, backgroundQuery: false, chatType: .group, viewer: viewer)),
            ("via-bot", .viaBot, MessageWidgetContext(isCopy: false, canQuery: true, backgroundQuery: false, chatType: .private, viewer: viewer)),
            ("no-queries", .noQueries, MessageWidgetContext(isCopy: false, canQuery: false, backgroundQuery: false, chatType: .private, viewer: viewer)),
            ("live-copy", .liveCopy, MessageWidgetContext(isCopy: true, canQuery: true, backgroundQuery: false, chatType: .private, viewer: viewer)),
            ("copy", .copy, MessageWidgetContext(isCopy: true, canQuery: false, backgroundQuery: false, chatType: .private, viewer: viewer)),
            ("preview", .preview, MessageWidgetContext(isCopy: false, canQuery: false, backgroundQuery: false, chatType: .private, viewer: nil, isPreview: true)),
        ]
        for (name, kind, context) in table {
            XCTAssertEqual(MessageWidgetMessageKind(rawValue: name), kind, name)
            XCTAssertEqual(kind.context(viewer: viewer), context, name)
        }
        XCTAssertNil(MessageWidgetMessageKind(rawValue: "channel"))
    }

    /// widget-sandbox bot-profile (733594c): the bot's profile page before and after Start, as WIDGET_MESSAGE_KINDS has
    /// them for the tooling: the server's flags as they are, no chat type, the profile surface.
    func testTheProfileKinds() {
        let viewer = MessageWidgetViewer(id: 7, firstName: "Tester")
        XCTAssertEqual(MessageWidgetMessageKind(rawValue: "profile-prestart"), .profilePrestart)
        XCTAssertEqual(MessageWidgetMessageKind(rawValue: "profile"), .profile)
        XCTAssertEqual(MessageWidgetMessageKind.profilePrestart.context(viewer: viewer), MessageWidgetContext(isCopy: false, canQuery: false, backgroundQuery: false, chatType: nil, viewer: viewer, surface: .profile))
        XCTAssertEqual(MessageWidgetMessageKind.profile.context(viewer: viewer), MessageWidgetContext(isCopy: false, canQuery: true, backgroundQuery: true, chatType: nil, viewer: viewer, surface: .profile))
        XCTAssertTrue(MessageWidgetMessageKind.profilePrestart.isProfile)
        XCTAssertTrue(MessageWidgetMessageKind.profile.isProfile)
        let others: [MessageWidgetMessageKind] = [.private, .group, .viaBot, .noQueries, .liveCopy, .copy, .preview]
        for kind in others {
            XCTAssertFalse(kind.isProfile, kind.rawValue)
            XCTAssertEqual(kind.context(viewer: viewer).surface, .message, kind.rawValue)
        }
        XCTAssertEqual(MessageWidgetContext().surface, .message)
    }
}
