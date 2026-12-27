import XCTest
import SwiftSignalKit
@testable import TelegramCore

final class TranscriptionTests: XCTestCase {
    #if os(macOS)
    func testAudioFileValidationAndServerErrors() throws {
        try replay("transcription", evaluate: observeTranscription)
    }

    func observeTranscription(_ input: [String: Any]) throws -> Any {
        if let error = input["error"] as? String { return String(describing: audioFileTranscriptionError(error)) }
        let header = try XCTUnwrap(input["header"] as? String)
        let duration = try XCTUnwrap((input["duration"] as? String).flatMap(Double.init))
        let data = Data(header.utf8) + Data(count: input["padding"] as? Int ?? 0)
        return validateAudioFileTranscription(data: data, duration: duration).map { String(describing: $0) } ?? "valid"
    }

    func observeStream(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
        let actions = try XCTUnwrap(input["actions"] as? [[String: Any]])
        let updates = ValuePipe<AudioFileTranscription>()
        let request = Signal<AudioFileTranscription, AudioFileTranscriptionError> { subscriber in
            for action in actions {
                if let error = action["error"] as? String {
                    subscriber.putError(audioFileTranscriptionError(error))
                } else {
                    let value = AudioFileTranscription(id: action["id"] as! Int64, text: action["text"] as! String,
                        isPending: action["pending"] as! Bool)
                    if action["source"] as? String == "update" {
                        updates.putNext(value)
                    } else {
                        subscriber.putNext(value)
                    }
                }
            }
            return EmptyDisposable
        }
        let resolved = resolveAudioFileTranscription(request: request, updates: updates.signal())
        return try host.first(Signal<[[Any]], NoError> { subscriber in
            var trace: [[Any]] = []
            return resolved.start(next: { item in
                trace.append([item.id, item.text, item.isPending])
            }, error: { error in
                subscriber.putNext(trace + [["error", String(describing: error)]])
            }, completed: {
                subscriber.putNext(trace + [["completed"]])
            })
        })
    }
    #endif
}
