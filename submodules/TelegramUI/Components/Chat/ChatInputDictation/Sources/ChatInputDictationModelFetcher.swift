import Foundation
import SwiftSignalKit
import TelegramCore
import ChatInputDictationEngine

/// The speech model library's downloads through an account's media path: the record's document from the account's
/// stored list (`CachedTranscriptionModels`), fetched as a standalone file, its progress from the resource's status. The
/// account that downloads a file is the one bound when it was asked for; the file it makes is app-wide.
final class ChatInputDictationModelFetcher: SpeechModelFetching {
    /// One fetch's subscriptions, disposed together once it completes or is cancelled. Strict disposables must be
    /// disposed before they go, and the library drops a finished fetch's cancel without calling it; a subscription
    /// added after that (a cached file answers within `start`) is disposed at once.
    private final class Subscriptions {
        private let lock = NSLock()
        private var disposables: [Disposable] = []
        private var isDisposed = false

        func add(_ disposable: Disposable) {
            self.lock.lock()
            if self.isDisposed {
                self.lock.unlock()
                disposable.dispose()
                return
            }
            self.disposables.append(disposable)
            self.lock.unlock()
        }

        func dispose() {
            self.lock.lock()
            self.isDisposed = true
            let disposables = self.disposables
            self.disposables = []
            self.lock.unlock()
            for disposable in disposables {
                disposable.dispose()
            }
        }
    }

    private let engine: TelegramEngine
    private let files: [Int64: TelegramMediaFile]

    init(engine: TelegramEngine, files: [Int64: TelegramMediaFile]) {
        self.engine = engine
        self.files = files
    }

    func fetch(_ record: SpeechModelRecord, progress: @escaping (Double) -> Void, completion: @escaping (URL?) -> Void) -> () -> Void {
        guard let file = self.files[record.documentId] else {
            dictationLog("models: \(record.fileName) isn't in the account's list")
            completion(nil)
            return {}
        }
        let subscriptions = Subscriptions()
        let completed = Atomic<Bool>(value: false)
        let complete: (URL?) -> Void = { url in
            if !completed.swap(true) {
                subscriptions.dispose()
                completion(url)
            }
        }
        let resource = EngineMediaResource(file.resource)
        subscriptions.add(self.engine.resources.fetch(reference: FileMediaReference.standalone(media: file).resourceReference(file.resource), userLocation: .other, userContentType: .other).startStrict(error: { error in
            dictationLog("models: fetching \(record.fileName) failed: \(error)")
            complete(nil)
        }))
        subscriptions.add(self.engine.resources.status(resource: resource).startStrict(next: { status in
            switch status {
            case let .Fetching(_, value), let .Paused(value), let .Remote(value):
                progress(Double(value))
            case .Local:
                progress(1.0)
            }
        }))
        subscriptions.add((self.engine.resources.data(resource: resource)
        |> filter { $0.isComplete }
        |> take(1)).startStrict(next: { data in
            complete(URL(fileURLWithPath: data.path))
        }))
        return {
            subscriptions.dispose()
        }
    }

    func discardFetched(_ record: SpeechModelRecord) {
        guard let file = self.files[record.documentId] else {
            return
        }
        let _ = self.engine.resources.removeCachedResources(ids: [EngineMediaResource.Id(file.resource.id)]).startStandalone()
    }
}
