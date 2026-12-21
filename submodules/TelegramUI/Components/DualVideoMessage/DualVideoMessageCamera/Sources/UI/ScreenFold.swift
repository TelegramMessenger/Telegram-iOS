import UIKit

/// Where a screen bends while a foldable's hinge is half open (iPhone Duo's inner screen: the hinge crosses the middle of
/// its longer side). The chat puts its split on it (the chat list on one page, the chat on the other, as Telegram's
/// `splitMasterWidth` does), the camera keeps its circle off it.
@available(iOS 17.0, *)
public enum ScreenFold: Equatable {
    /// Across the middle: the top half stands up like a laptop's lid (the other half lies on the table).
    case horizontal(y: CGFloat)
    /// Down the middle: held like an open book.
    case vertical(x: CGFloat)

    /// The fold in `view`'s coordinates while the hinge is half open; nil when it isn't, or on a screen the hinge
    /// doesn't cross (a closed foldable's outer screen has it along an edge: only a screen spanning both halves,
    /// ≥ 600 pt both ways, bends).
    public static func line(in view: UIView, isHalfOpen: Bool) -> ScreenFold? {
        #if DEBUG
        // `-DVMDebugFold 1`: as if half open, the fold down the middle of the view's longer side (a window made the inner
        // screen's size with `-DVMDebugWindow`); `-DVMDebugFoldToggle 1`: bent and unbent every 2.5 s.
        if self.debugFold || (self.debugFoldToggle && isHalfOpen) {
            let bounds = view.bounds
            return bounds.width > bounds.height ? .vertical(x: bounds.midX) : .horizontal(y: bounds.midY)
        }
        #endif
        guard isHalfOpen, let screen = view.window?.windowScene?.screen else {
            return nil
        }
        let bounds = screen.bounds
        guard min(bounds.width, bounds.height) >= 600.0 else {
            return nil
        }
        // (The screen's bounds turn with the interface.)
        let middle = view.convert(CGPoint(x: bounds.midX, y: bounds.midY), from: screen.coordinateSpace)
        return bounds.width > bounds.height ? .vertical(x: middle.x) : .horizontal(y: middle.y)
    }

    /// Tells `update` whether the hinge is half open — at once and on every change — for as long as `view` lives.
    /// Half open is part of the way, not yet near flat (past about 155° is as good as open). Nothing before iOS 27.1.
    public static func observe(_ view: UIView, update: @escaping (_ isHalfOpen: Bool) -> Void) {
        #if DEBUG
        if self.debugFoldToggle {
            // One shared beat, so everything bends together.
            DebugBeat.shared.add(view, update)
            return
        }
        #endif
        if #available(iOS 27.1, *) {
            view.addInteraction(UIHingeInteraction { _, hingeUpdate in
                update(hingeUpdate.hinge.map { $0.status == .partiallyOpen && $0.angle < 0.86 * .pi } ?? false)
            })
        }
    }

    #if DEBUG
    static let debugFold = UserDefaults.standard.bool(forKey: "DVMDebugFold")
    static let debugFoldToggle = UserDefaults.standard.bool(forKey: "DVMDebugFoldToggle")

    /// `-DVMDebugFoldToggle 1`: half open and back every 2.5 s, told to every observer at once.
    private final class DebugBeat {
        static let shared = DebugBeat()

        private var isHalfOpen = false
        private var observers: [(view: () -> UIView?, update: (Bool) -> Void)] = []
        private var timer: Timer?

        func add(_ view: UIView, _ update: @escaping (Bool) -> Void) {
            self.observers.append(({ [weak view] in view }, update))
            update(self.isHalfOpen)
            guard self.timer == nil else {
                return
            }
            self.timer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
                guard let self else {
                    return
                }
                self.isHalfOpen.toggle()
                self.observers.removeAll { $0.view() == nil }
                for observer in self.observers {
                    observer.update(self.isHalfOpen)
                }
            }
        }
    }
    #endif
}
