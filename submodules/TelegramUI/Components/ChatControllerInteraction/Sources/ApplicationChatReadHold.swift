import Foundation
import SwiftSignalKit

// Whether chats must hold their history reads, app-wide, while the app is opening a tapped notification. Without it the
// chat left open when the app went to the background reads what arrived meanwhile in the moment before the
// notification's chat replaces it, although the user never saw it.
//
// Reads are held from entering the foreground until the app is active, since a notification tap is handed over in that
// window, and the release waits one more turn of `queue` in case it comes in the same turn just after the activation.
// A tapped notification holds them from `beginNotificationOpen()` until the returned disposable is disposed (its
// navigation is done), or for `notificationOpenTimeout` should it never be. All calls are made on `queue`.
public final class ApplicationChatReadHold {
    private let notificationOpenTimeout: Double
    private let queue: Queue

    private var isEnteringForeground = false
    private var nextNotificationOpenId = 0
    private var notificationOpenIds = Set<Int>()

    private let isHeldPromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    public var isHeld: Signal<Bool, NoError> {
        return self.isHeldPromise.get()
    }

    public init(notificationOpenTimeout: Double = 5.0, queue: Queue = .mainQueue()) {
        self.notificationOpenTimeout = notificationOpenTimeout
        self.queue = queue
    }

    public func willEnterForeground() {
        assert(self.queue.isCurrent())
        self.isEnteringForeground = true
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
        self.notificationOpenIds.insert(id)
        self.update()

        let timer = SwiftSignalKit.Timer(timeout: self.notificationOpenTimeout, repeat: false, completion: { [weak self] in
            self?.endNotificationOpen(id: id)
        }, queue: self.queue)
        timer.start()

        let queue = self.queue
        return ActionDisposable { [weak self] in
            queue.async {
                timer.invalidate()
                self?.endNotificationOpen(id: id)
            }
        }
    }

    private func endNotificationOpen(id: Int) {
        if self.notificationOpenIds.remove(id) != nil {
            self.update()
        }
    }

    private func update() {
        self.isHeldPromise.set(self.isEnteringForeground || !self.notificationOpenIds.isEmpty)
    }
}
