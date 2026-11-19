import Foundation
import UIKit
import Display
import SwiftSignalKit
import CoreList
import ChatListV2ListHost
import ListViewItemCoreListHost

/// Dragging a pinned row by its reorder handle in edit mode (`ListViewImpl`'s reordering, ListView.swift:620-890): the
/// row lifts as a copy with shadows, follows the finger, and every time it passes another row the page's data writes the
/// new order (`ChatListV2PageData.reorderItem`), so the rows under it move as the order changes. On release the row comes
/// back to its new slot. Hosted rows sit inside CoreList, so this works from presented frames instead of ListView's.
final class ChatListV2RowReorder {
    private weak var page: ChatListV2PageView?
    private(set) var recognizer: ListViewReorderingGestureRecognizer?

    private var liftNode: ListViewReorderingItemNode?
    private var draggedIdentity: AnyHashable?
    private var lastCheckedOffset: CGFloat?
    private var lastReorderTime: Double?
    private var checkTimer: SwiftSignalKit.Timer?
    private var reorderInProgress = false
    private var pendingEnd: (() -> Void)?
    private let reorderDisposable = MetaDisposable()
    private var feedback: HapticFeedback?

    init(page: ChatListV2PageView) {
        self.page = page
        let recognizer = ListViewReorderingGestureRecognizer(shouldBegin: { [weak self] point in
            return self?.shouldBegin(at: point) ?? (false, false, nil)
        }, willBegin: { _ in
        }, began: { [weak self] itemNode in
            self?.began(itemNode: itemNode)
        }, ended: { [weak self] in
            self?.ended()
        }, moved: { [weak self] offset in
            self?.moved(offset: offset)
        })
        self.recognizer = recognizer
        page.addGestureRecognizer(recognizer)
    }

    deinit {
        self.reorderDisposable.dispose()
        self.checkTimer?.invalidate()
    }

    var isReordering: Bool {
        return self.liftNode != nil
    }

    /// The loaded row under `point` (page coordinates, which are the list's) and its frame.
    private func row(at point: CGPoint) -> (ListViewItemCoreListView, CGRect)? {
        guard let coreList = self.page?.listView.coreList else {
            return nil
        }
        for view in coreList.loadedItemViews {
            guard let row = view as? ListViewItemCoreListView else {
                continue
            }
            let frame = coreList.presentedFrame(of: row)
            if frame.contains(point) {
                return (row, frame)
            }
        }
        return nil
    }

    private func shouldBegin(at point: CGPoint) -> (Bool, Bool, ListViewItemNode?) {
        guard let page = self.page, !page.listView.isTracking, let (row, frame) = self.row(at: point), let node = row.itemNode else {
            return (false, false, nil)
        }
        let pointInNode = CGPoint(x: point.x - frame.minX + node.bounds.minX, y: point.y - frame.minY + node.bounds.minY)
        if node.isReorderable(at: pointInNode) {
            return (true, false, node)
        }
        return (false, false, nil)
    }

    private func began(itemNode: ListViewItemNode) {
        guard let page = self.page else {
            return
        }
        let coreList = page.listView.coreList
        guard let row = coreList.loadedItemViews.first(where: { ($0 as? ListViewItemCoreListView)?.itemNode === itemNode }) as? ListViewItemCoreListView else {
            return
        }
        page.selectionRecognizer.cancel()
        self.liftNode?.view.removeFromSuperview()
        let frame = coreList.presentedFrame(of: row)
        let liftNode = ListViewReorderingItemNode(itemNode: itemNode, initialLocation: frame.origin, hasShadow: true)
        liftNode.frame = page.bounds
        liftNode.isUserInteractionEnabled = false
        self.liftNode = liftNode
        self.draggedIdentity = row.identity
        page.addSubview(liftNode.view)
        itemNode.isHidden = true
        if self.feedback == nil {
            self.feedback = HapticFeedback()
        }
        self.feedback?.impact()
    }

    private func moved(offset: CGFloat) {
        guard let liftNode = self.liftNode, let page = self.page else {
            return
        }
        // Not above the first row's place (`autoScrollWhenReordering` off).
        if case let .known(contentOffset) = page.listView.offset, let layoutTop = page.layoutInsets?.top {
            if liftNode.initialLocation.y + offset < layoutTop - contentOffset {
                return
            }
        }
        liftNode.updateOffset(offset: offset)
        self.checkReordering(force: false)
    }

    /// `ListViewImpl.checkItemReordering`: past 4 pt of travel and 25 ms after it, the dragged row's new index is the slot
    /// nearest its centre among the other loaded rows; at most one move per 0.2 s.
    private func checkReordering(force: Bool) {
        guard let liftNode = self.liftNode, let page = self.page, let center = liftNode.currentOffset(), let identity = self.draggedIdentity, let items = page.data.current?.items, let fromIndex = items.firstIndex(where: { $0.identity == identity }) else {
            return
        }
        if let lastCheckedOffset = self.lastCheckedOffset, abs(lastCheckedOffset - center) < 4.0 && !force {
            return
        }
        self.checkTimer?.invalidate()
        self.checkTimer = nil
        self.lastCheckedOffset = center
        if !force {
            let timer = SwiftSignalKit.Timer(timeout: 0.025, repeat: false, completion: { [weak self] in
                self?.checkReordering(force: true)
            }, queue: Queue.mainQueue())
            self.checkTimer = timer
            timer.start()
            return
        }

        let coreList = page.listView.coreList
        var closest: (index: Int, offset: CGFloat)?
        for (index, view) in coreList.loadedItemEntries where index != fromIndex {
            let frame = coreList.presentedFrame(of: view)
            let offsetToMin = frame.minY - center
            let offsetToMax = frame.maxY - center
            let delta = abs(offsetToMin) > abs(offsetToMax) ? offsetToMax : offsetToMin
            if let current = closest {
                if abs(delta) < abs(current.offset) {
                    closest = (index, delta)
                }
            } else {
                closest = (index, delta)
            }
        }
        guard let (closestIndex, delta) = closest else {
            return
        }
        var toIndex = delta > 0.0 ? closestIndex : closestIndex + 1
        if toIndex > fromIndex {
            toIndex -= 1
        }
        if toIndex == fromIndex {
            return
        }
        let now = CACurrentMediaTime()
        if let lastReorderTime = self.lastReorderTime, now < lastReorderTime + 0.2 {
            return
        }
        if liftNode.currentState?.0 == fromIndex && liftNode.currentState?.1 == toIndex {
            return
        }
        self.lastReorderTime = now
        liftNode.currentState = (fromIndex, toIndex)
        self.reorderInProgress = true
        self.reorderDisposable.set((page.data.reorderItem(fromIndex: fromIndex, toIndex: toIndex)
        |> deliverOnMainQueue).startStrict(next: { [weak self] value in
            guard let self else {
                return
            }
            self.reorderInProgress = false
            if let pendingEnd = self.pendingEnd {
                self.pendingEnd = nil
                pendingEnd()
            }
            if value {
                if self.feedback == nil {
                    self.feedback = HapticFeedback()
                }
                self.feedback?.impact()
            }
        }))
    }

    /// The row comes back from the copy's place to its slot, once a write in flight has landed.
    private func ended() {
        self.checkTimer?.invalidate()
        self.checkTimer = nil
        self.lastCheckedOffset = nil
        let finish: () -> Void = { [weak self] in
            guard let self, let liftNode = self.liftNode else {
                return
            }
            self.liftNode = nil
            let identity = self.draggedIdentity
            self.draggedIdentity = nil
            let itemNode = liftNode.itemNode
            liftNode.view.removeFromSuperview()
            guard let itemNode, let page = self.page else {
                liftNode.itemNode?.isHidden = false
                return
            }
            itemNode.isHidden = false
            let coreList = page.listView.coreList
            if let row = coreList.loadedItemViews.first(where: { ($0 as? ListViewItemCoreListView)?.identity == identity }) {
                let slot = coreList.presentedFrame(of: row)
                let offset = liftNode.copyFrame.midY - slot.midY
                if abs(offset) > 0.5 {
                    itemNode.layer.animatePosition(from: CGPoint(x: 0.0, y: offset), to: CGPoint(), duration: 0.3 * UIView.animationDurationFactor(), timingFunction: kCAMediaTimingFunctionSpring, additive: true)
                }
            }
        }
        if self.reorderInProgress {
            self.pendingEnd = finish
        } else {
            finish()
        }
    }
}
