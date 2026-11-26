import XCTest
import SwiftSignalKit
@testable import TelegramAudio

/// A client whose `deactivate` signal completes synchronously (`.complete()`, `.single(Void())`:
/// the camera, the media editor, the AVPlayer gallery content, the legacy bridge) must not leave
/// the session thinking a deactivation is still running. `SwiftSignalKit.Queue.async` runs inline
/// on its own queue, so such a signal completes inside `start()`.
final class SynchronousDeactivationTests: XCTestCase {
    private var disposables: [Disposable] = []

    override func tearDown() {
        for disposable in self.disposables {
            disposable.dispose()
        }
        self.disposables.removeAll()
        super.tearDown()
    }

    private func run(_ session: ManagedAudioSession) {
        let first = session.push(audioSessionType: .play(mixWithOthers: false), manualActivate: { _ in
        }, deactivate: { _ in
            return .complete()
        })
        self.disposables.append(first)

        let secondActivated = self.expectation(description: "second activated")
        let second = session.push(audioSessionType: .play(mixWithOthers: false), manualActivate: { _ in
            secondActivated.fulfill()
        }, deactivate: { _ in
            return .complete()
        })
        self.wait(for: [secondActivated], timeout: 2.0)
        second.dispose()

        let thirdActivated = self.expectation(description: "third activated")
        let third = session.push(audioSessionType: .play(mixWithOthers: false), manualActivate: { _ in
            thirdActivated.fulfill()
        }, deactivate: { _ in
            return .complete()
        })
        self.disposables.append(third)
        self.wait(for: [thirdActivated], timeout: 2.0)
    }

    func testConcurrentSession() {
        self.run(ConcurrentManagedAudioSession(backend: RecordingAudioSessionBackend(), observesSystemNotifications: false))
    }

    func testStackSession() {
        self.run(ManagedAudioSessionImpl())
    }
}
