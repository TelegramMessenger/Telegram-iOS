#if DEBUG
import Foundation
import UIKit
import QuartzCore
import CoreList
import notify

/// DEBUG (`TG_CHATLIST_SCROLL_TRACE=1`): what a chat list flight does, through NSLog.
/// - `CL-TRACE` (`TG_CHATLIST_FLIGHT_TRACE=1` too): CoreList's flight trace (launches, re-bakes, the rendered path
///   against the planned one, catches).
/// - `CL-TURN`: a main-thread turn longer than 12 ms (from waking to sleeping again, the commit included).
/// - `org.telegram.chatlist.flick-older` / `flick-newer` (`xcrun simctl spawn <udid> notifyutil -s <name> <pt/s> -p <name>`):
///   a flick of that speed on the list in the middle of the screen, through the engine's own pan entry points
///   (`PhysicsScrollEngine.debugFlick`), so no touch lands on a row.
enum ChatListV2ScrollTraceProbe {
    private static var isInstalled = false
    private static var turnStart: CFTimeInterval?
    private static var lists: [WeakList] = []

    private struct WeakList {
        weak var view: ChatListV2ListView?
    }

    static func register(_ list: ChatListV2ListView) {
        guard ChatListV2DebugSwitches.scrollTrace else {
            return
        }
        self.lists = self.lists.filter { $0.view != nil } + [WeakList(view: list)]
        self.installIfNeeded()
    }

    private static func installIfNeeded() {
        if self.isInstalled {
            return
        }
        self.isInstalled = true
        // CoreList's own trace is opt-in on top (`TG_CHATLIST_FLIGHT_TRACE=1`): it symbolicates a call stack for every
        // halt, which every page's update makes, and that alone stretched turns to hundreds of milliseconds.
        if ProcessInfo.processInfo.environment["TG_CHATLIST_FLIGHT_TRACE"] == "1" {
            CoreListScrollTrace.isEnabled = true
            CoreListScrollTrace.recordsCallers = false
            CoreListScrollTrace.sink = { line in
                NSLog("CL-TRACE %@", line)
            }
        }
        let start = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, CFRunLoopActivity.afterWaiting.rawValue, true, CFIndex.min) { _, _ in
            ChatListV2ScrollTraceProbe.turnStart = CACurrentMediaTime()
        }
        let end = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, CFRunLoopActivity.beforeWaiting.rawValue, true, CFIndex.max) { _, _ in
            let now = CACurrentMediaTime()
            if let turnStart = ChatListV2ScrollTraceProbe.turnStart, now - turnStart > 0.012 {
                NSLog("CL-TURN %.1f ms ending %.4f", (now - turnStart) * 1000.0, now)
            }
            ChatListV2ScrollTraceProbe.turnStart = nil
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), start, .commonModes)
        CFRunLoopAddObserver(CFRunLoopGetMain(), end, .commonModes)
        for (name, sign) in [("org.telegram.chatlist.flick-older", -1.0), ("org.telegram.chatlist.flick-newer", 1.0)] as [(String, CGFloat)] {
            var token: Int32 = 0
            notify_register_dispatch(name, &token, DispatchQueue.main, { token in
                var state: UInt64 = 0
                notify_get_state(token, &state)
                let speed = state == 0 ? 3000.0 : CGFloat(state)
                ChatListV2ScrollTraceProbe.flick(velocity: sign * speed)
            })
        }
        // `drag-older` / `drag-newer`: a 200 pt drag, then the release at that speed (leaves the stories pull before it).
        for (name, sign) in [("org.telegram.chatlist.drag-older", -1.0), ("org.telegram.chatlist.drag-newer", 1.0)] as [(String, CGFloat)] {
            var token: Int32 = 0
            notify_register_dispatch(name, &token, DispatchQueue.main, { token in
                var state: UInt64 = 0
                notify_get_state(token, &state)
                let speed = state == 0 ? 3000.0 : CGFloat(state)
                ChatListV2ScrollTraceProbe.flick(velocity: sign * speed, distance: 200.0)
            })
        }
        // `burst-older` / `burst-newer`: five flicks 0.25 s apart, timed in the app, so the fast-scroll streak builds.
        for (name, sign) in [("org.telegram.chatlist.burst-older", -1.0), ("org.telegram.chatlist.burst-newer", 1.0)] as [(String, CGFloat)] {
            var token: Int32 = 0
            notify_register_dispatch(name, &token, DispatchQueue.main, { token in
                var state: UInt64 = 0
                notify_get_state(token, &state)
                let speed = state == 0 ? 3000.0 : CGFloat(state)
                for index in 0 ..< 5 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25 * Double(index)) {
                        ChatListV2ScrollTraceProbe.flick(velocity: sign * speed)
                    }
                }
            })
        }
    }

    /// `CL-END`: the window's last row (or first) came into CoreList's loaded rows, where CoreList declares that end of
    /// the array an edge a flight bounces on.
    static func noteLoadedRange(_ list: ChatListV2ListView) {
        guard ChatListV2DebugSwitches.scrollTrace, let range = list.loadedRange else {
            return
        }
        let count = list.items.count
        let atEnd = range.upperBound == count - 1
        let atStart = range.lowerBound == 0
        let key = ObjectIdentifier(list)
        let previous = self.endStates[key]
        if previous?.atEnd != atEnd || previous?.atStart != atStart || previous?.count != count {
            self.endStates[key] = (atEnd, atStart, count)
            if (atEnd && previous?.atEnd != true) || (atStart && previous?.atStart != true) {
                NSLog("CL-END loaded=%@ count=%ld atEnd=%d atStart=%d flight=%d at %.4f", "\(range)", count, atEnd ? 1 : 0, atStart ? 1 : 0, list.coreList.isScrollFlightActive ? 1 : 0, CACurrentMediaTime())
            }
        }
    }
    private static var endStates: [ObjectIdentifier: (atEnd: Bool, atStart: Bool, count: Int)] = [:]

    private static func flick(velocity: CGFloat, distance: CGFloat = 24.0) {
        guard let list = self.lists.compactMap({ $0.view }).first(where: { list in
            guard let window = list.window else {
                return false
            }
            let frame = list.convert(list.bounds, to: nil)
            return frame.contains(CGPoint(x: window.bounds.midX, y: window.bounds.midY))
        }) else {
            NSLog("CL-FLICK no list on screen")
            return
        }
        NSLog("CL-FLICK velocity=%.0f at %.4f", velocity, CACurrentMediaTime())
        list.coreList.physicsScrollEngine?.debugFlick(velocity: velocity, distance: distance)
    }
}
#endif
