import Foundation
import SwiftSignalKit

// Whether chats must hold their history reads, app-wide, while the app is opening a tapped notification. Without it the
// chat left open when the app went to the background reads what arrived meanwhile in the moment before the
// notification's chat replaces it, although the user never saw it.
//
// Reads are held from entering the foreground until the app is active, since a notification tap is handed over in that
// window, and the release waits one more turn of `queue` in case it comes in the same turn just after the activation.
// A tapped notification holds them from `beginNotificationOpen()` until the returned disposable is disposed (its
// navigation is done), or for `notificationOpenTimeout` should it never be, even if the disposable is dropped
// undisposed. All calls are made on `queue`.
//
// It lives here, beside the chat's other read gates, for this module's test target; the app delegate drives it.
public final class ApplicationChatReadHold {
    private let notificationOpenTimeout: Double
    private let queue: Queue

    private var isEnteringForeground = false
    private var nextNotificationOpenId = 0
    private var notificationOpenTimers: [Int: SwiftSignalKit.Timer] = [:]

    private let isHeldPromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    public var isHeld: Signal<Bool, NoError> {
        return self.isHeldPromise.get()
    }

    // The default outlasts the slowest open that does report: a story's up to 5 s wait for its peer's stories and 4 s
    // for its media, after the account is ready.
    public init(notificationOpenTimeout: Double = 15.0, queue: Queue = .mainQueue()) {
        self.notificationOpenTimeout = notificationOpenTimeout
        self.queue = queue
    }

    public func willEnterForeground() {
        assert(self.queue.isCurrent())
        self.isEnteringForeground = true
        self.update()
    }

    // A foreground entry that never became active must not leave reads held on the next one.
    public func didEnterBackground() {
        assert(self.queue.isCurrent())
        self.isEnteringForeground = false
        self.update()
    }

    public func didBecomeActive() {
        assert(self.queue.isCurrent())
        self.queue.justDispatch { [weak self] in
            guard let self else {
                return
            }
            self.isEnteringForeground = false
            self.update()
        }
    }

    public func beginNotificationOpen() -> Disposable {
        assert(self.queue.isCurrent())
        let id = self.nextNotificationOpenId
        self.nextNotificationOpenId += 1

        // Held here rather than by the disposable, so that the timeout also ends an open whose disposable is dropped.
        let timer = SwiftSignalKit.Timer(timeout: self.notificationOpenTimeout, repeat: false, completion: { [weak self] in
            self?.endNotificationOpen(id: id)
        }, queue: self.queue)
        self.notificationOpenTimers[id] = timer
        timer.start()
        self.update()

        let queue = self.queue
        return ActionDisposable { [weak self] in
            queue.async {
                self?.endNotificationOpen(id: id)
            }
        }
    }

    private func endNotificationOpen(id: Int) {
        if let timer = self.notificationOpenTimers.removeValue(forKey: id) {
            timer.invalidate()
            self.update()
        }
    }

    private func update() {
        self.isHeldPromise.set(self.isEnteringForeground || !self.notificationOpenTimers.isEmpty)
    }
}
