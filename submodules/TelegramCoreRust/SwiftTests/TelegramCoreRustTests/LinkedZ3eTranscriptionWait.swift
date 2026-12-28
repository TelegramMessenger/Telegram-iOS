#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

#if os(macOS)
private struct Z3eTranscriptionState {
    var values: [[Any]] = []
    var error: String?
    var finished = false
}

private final class Z3eTranscriptionRun {
    private let state = Atomic(value: Z3eTranscriptionState())
    private var disposable: Disposable?

    init(_ signal: Signal<AudioFileTranscription, AudioFileTranscriptionError>) {
        let state = self.state
        self.disposable = signal.start(next: { value in
            _ = state.modify { current in
                var current = current
                current.values.append([value.id, value.text, value.isPending])
                return current
            }
        }, error: { error in
            _ = state.modify { current in
                var current = current
                current.error = String(describing: error)
                current.finished = true
                return current
            }
        }, completed: {
            _ = state.modify { current in
                var current = current
                current.finished = true
                return current
            }
        })
    }

    deinit {
        self.disposable?.dispose()
    }

    var current: Z3eTranscriptionState {
        return self.state.with { $0 }
    }

    var snapshot: [String: Any] {
        let state = self.current
        return ["values": state.values, "error": state.error ?? NSNull(), "finished": state.finished]
    }
}

func observeLinkedZ3eTranscriptionWait(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output: [String: Any] = [:]
    try host.withAccount { account, engine in
        for (method, replies) in try XCTUnwrap(input["replies"] as? [String: [[NSNumber]]]) {
            engine.enqueue(method, replies.map { .value(Data($0.map(\.uint8Value))) })
        }
        func wait(seconds: TimeInterval = 30, _ condition: () -> Bool) throws {
            let deadline = Date(timeIntervalSinceNow: seconds)
            while !condition() {
                guard Date() < deadline else { throw CocoaError(.userCancelled) }
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
            }
        }
        let data = Data("OggS".utf8) + Data(count: 12)
        let pending = Z3eTranscriptionRun(_internal_transcribeAudioFile(account: account, data: data, duration: 5.0))
        try wait { !pending.current.values.isEmpty }
        let started = CFAbsoluteTimeGetCurrent()
        let unanswered = Z3eTranscriptionRun(_internal_transcribeAudioFile(account: account, data: data, duration: 5.0))
        try wait { engine.payloads("messages.transcribeAudioFile").count == 2 }
        try wait(seconds: 150) { unanswered.current.finished }
        output = [
            "pending": pending.snapshot,
            "unanswered": unanswered.snapshot,
            "waitedFullTimeout": CFAbsoluteTimeGetCurrent() - started >= 119.0,
            "uploadParts": engine.payloads("upload.saveFilePart").count,
            "rpcCalls": engine.payloads("messages.transcribeAudioFile").count
        ]
    }
    return output
}
#else
func observeLinkedZ3eTranscriptionWait(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    return NSNull()
}
#endif
#endif
