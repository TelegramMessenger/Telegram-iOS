import XCTest
import ChatPresentationInterfaceState

/// `dismissMediaRecorder` hands a finishing action to the dual round video's recording screen only while no voice
/// message records and the screen is up; the route says which of the screen's calls it is.
final class ChatDualRecorderRouteTests: XCTestCase {
    private let actions: [(String, ChatFinishMediaRecordingAction)] = [
        ("dismiss", .dismiss),
        ("preview", .preview),
        ("pause", .pause),
        ("send", .send(viewOnce: false)),
        ("send view once", .send(viewOnce: true)),
        ("dictate", .dictate)
    ]

    /// Only a send sends: the chat's own stop opens the preview.
    func testOnlyASendSends() {
        for viewOnce in [false, true] {
            XCTAssertEqual(ChatFinishMediaRecordingAction.send(viewOnce: viewOnce).dualRecorderRoute(hasAudioRecorder: false, hasDualScreen: true), .sendHeldRecording)
        }
        XCTAssertEqual(ChatFinishMediaRecordingAction.preview.dualRecorderRoute(hasAudioRecorder: false, hasDualScreen: true), .stopHeldRecording)
    }

    func testDismissCancelsTheHeldRecording() {
        XCTAssertEqual(ChatFinishMediaRecordingAction.dismiss.dualRecorderRoute(hasAudioRecorder: false, hasDualScreen: true), .cancelHeldRecording)
    }

    func testPauseAndDictateAreIgnoredAsTheScreenPreviewsItself() {
        XCTAssertEqual(ChatFinishMediaRecordingAction.pause.dualRecorderRoute(hasAudioRecorder: false, hasDualScreen: true), .ignore)
        XCTAssertEqual(ChatFinishMediaRecordingAction.dictate.dualRecorderRoute(hasAudioRecorder: false, hasDualScreen: true), .ignore)
    }

    func testWithoutTheScreenEveryActionIsTheChats() {
        for (name, action) in self.actions {
            XCTAssertEqual(action.dualRecorderRoute(hasAudioRecorder: false, hasDualScreen: false), .notDual, name)
        }
    }

    func testARunningVoiceMessageKeepsItsOwnEnd() {
        for (name, action) in self.actions {
            XCTAssertEqual(action.dualRecorderRoute(hasAudioRecorder: true, hasDualScreen: true), .notDual, "\(name), screen up")
            XCTAssertEqual(action.dualRecorderRoute(hasAudioRecorder: true, hasDualScreen: false), .notDual, "\(name), no screen")
        }
    }
}
