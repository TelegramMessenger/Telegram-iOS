import XCTest
import SwiftSignalKit
@testable import TelegramCore

#if os(macOS)
private final class TranscriptionProbeSource<Failure> {
    var subscriber: Subscriber<AudioFileTranscription, Failure>?

    func signal(disposed: @escaping () -> Void) -> Signal<AudioFileTranscription, Failure> {
        return Signal { subscriber in
            self.subscriber = subscriber
            return ActionDisposable(action: disposed)
        }
    }
}

private func transcriptionValue(_ action: [String: Any]) -> AudioFileTranscription {
    return AudioFileTranscription(id: (action["id"] as! NSNumber).int64Value, text: action["text"] as! String,
        isPending: action["pending"] as! Bool)
}

private func transcriptionRow(_ value: AudioFileTranscription) -> [Any] { return [value.id, value.text, value.isPending] }

private func sendTranscriptionActions(_ actions: [[String: Any]],
    request: TranscriptionProbeSource<AudioFileTranscriptionError>?, updates: TranscriptionProbeSource<NoError>?) {
    for action in actions {
        if let error = action["error"] as? String {
            request?.subscriber?.putError(audioFileTranscriptionError(error))
        } else if action["source"] as? String == "update" {
            updates?.subscriber?.putNext(transcriptionValue(action))
        } else { request?.subscriber?.putNext(transcriptionValue(action)) }
    }
}
#endif

final class TranscriptionTests: XCTestCase {
    #if os(macOS)
    func testAudioFileValidationAndServerErrors() throws { try replay("transcription", evaluate: observeTranscription) }

    func observeTranscription(_ input: [String: Any]) throws -> Any {
        if let error = input["error"] as? String { return String(describing: audioFileTranscriptionError(error)) }
        let header = try XCTUnwrap(input["header"] as? String)
        let duration = try XCTUnwrap((input["duration"] as? String).flatMap(Double.init))
        let data = Data(header.utf8) + Data(count: input["padding"] as? Int ?? 0)
        return validateAudioFileTranscription(data: data, duration: duration).map { String(describing: $0) } ?? "valid"
    }

    func observeStream(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
        switch input["probe"] as? String {
        case "disposal":
            return try observeDisposal(input)
        case "languages":
            return try observeLanguages(input, host: host)
        case nil:
            break
        default:
            throw CocoaError(.featureUnsupported)
        }
        let actions = try XCTUnwrap(input["actions"] as? [[String: Any]])
        let updates = ValuePipe<AudioFileTranscription>()
        let request = Signal<AudioFileTranscription, AudioFileTranscriptionError> { subscriber in
            for action in actions {
                if let error = action["error"] as? String {
                    subscriber.putError(audioFileTranscriptionError(error))
                } else if action["complete"] as? String == "request" {
                    subscriber.putCompletion()
                } else {
                    let value = transcriptionValue(action)
                    if action["source"] as? String == "update" {
                        updates.putNext(value)
                    } else { subscriber.putNext(value) }
                }
            }
            return EmptyDisposable
        }
        let resolved = resolveAudioFileTranscription(request: request, updates: updates.signal())
        return try host.first(Signal<[[Any]], NoError> { subscriber in
            var trace: [[Any]] = []
            return resolved.start(next: { item in
                trace.append(transcriptionRow(item))
            }, error: { error in
                subscriber.putNext(trace + [["error", String(describing: error)]])
            }, completed: {
                subscriber.putNext(trace + [["completed"]])
            })
        })
    }

    private func observeDisposal(_ input: [String: Any]) throws -> Any {
        let actions = try XCTUnwrap(input["actions"] as? [[String: Any]])
        let onRequestDispose = try XCTUnwrap(input["onRequestDispose"] as? [[String: Any]])
        let afterDispose = try XCTUnwrap(input["afterDispose"] as? [[String: Any]])
        let cancelAfterValues = try XCTUnwrap(input["cancelAfterValues"] as? Int)
        let rows = Atomic<[[Any]]>(value: [])
        let request = TranscriptionProbeSource<AudioFileTranscriptionError>()
        let updates = TranscriptionProbeSource<NoError>()
        let subscription = MetaDisposable()
        let cancelled = DispatchSemaphore(value: 0)
        let received = Atomic(value: 0)
        defer { subscription.dispose() }

        let resolved = resolveAudioFileTranscription(request: request.signal { [weak request, weak updates] in
            _ = rows.modify { $0 + [["disposed", "request"]] }
            sendTranscriptionActions(onRequestDispose, request: request, updates: updates)
        }, updates: updates.signal {
            _ = rows.modify { $0 + [["disposed", "update"]] }
        })
        subscription.set(resolved.start(next: { item in
            _ = rows.modify { $0 + [transcriptionRow(item)] }
            if received.modify({ $0 + 1 }) == cancelAfterValues {
                subscription.dispose()
                cancelled.signal()
            }
        }, error: { error in
            _ = rows.modify { $0 + [["error", String(describing: error)]] }
        }, completed: {
            _ = rows.modify { $0 + [["completed"]] }
        }))
        sendTranscriptionActions(actions, request: request, updates: updates)
        if cancelAfterValues == 0 {
            subscription.dispose()
        } else if cancelled.wait(timeout: .now() + 5) == .timedOut { throw CocoaError(.userCancelled) }
        sendTranscriptionActions(afterDispose, request: request, updates: updates)
        return rows.with { $0 }
    }

    private func observeLanguages(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
        let method = "messages.getTranscriptionLangs"
        let errors = try XCTUnwrap(input["errors"] as? [String])
        var output: [String: Any] = [:]
        try host.withAccount { account, engine in
            engine.enqueue(method, errors.map { .error($0) })
            let rows = Atomic<[[Any]]>(value: [])
            let completed = host.expectation(description: "Language signal completed")
            let start = DispatchTime.now().uptimeNanoseconds
            let elapsed = Atomic<UInt64?>(value: nil)
            let subscription = TelegramEngine(account: account).messages.getTranscriptionLanguages().start(next: { value in
                _ = rows.modify { $0 + [["next", value]] }
            }, completed: {
                _ = rows.modify { $0 + [["completed"]] }
                _ = elapsed.swap((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
                completed.fulfill()
            })
            defer { subscription.dispose() }
            host.wait(for: [completed], timeout: 10)
            output = [
                "trace": rows.with { $0 },
                "elapsedMilliseconds": try XCTUnwrap(elapsed.with { $0 }),
                "rpcCalls": engine.payloads(method).count
            ]
        }
        return output
    }
    #endif
}
