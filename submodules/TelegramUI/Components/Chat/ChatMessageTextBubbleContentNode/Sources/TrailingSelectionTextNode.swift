import Foundation
import UIKit
import AsyncDisplayKit
import Display
import ChatMessageBubbleContentNode

final class TrailingSelectionTextNode: ASDisplayNode, TextNodeProtocol {
    private weak var bodyNode: TextNodeProtocol?
    private(set) weak var trailingNode: (ASDisplayNode & ChatMessageBubbleTrailingSelectionContent)?

    init(bodyNode: TextNodeProtocol, trailingNode: ASDisplayNode & ChatMessageBubbleTrailingSelectionContent) {
        self.bodyNode = bodyNode
        self.trailingNode = trailingNode

        super.init()

        self.isUserInteractionEnabled = false
    }

    private var bodyLength: Int {
        return self.bodyNode?.currentText?.length ?? 0
    }

    var currentText: NSAttributedString? {
        let result = NSMutableAttributedString()
        if let bodyText = self.bodyNode?.currentText {
            result.append(bodyText)
        }
        if let trailingNode = self.trailingNode {
            result.append(NSAttributedString(string: trailingNode.trailingSelectionText))
        }
        return result
    }

    private func targets() -> [(range: NSRange, frame: CGRect)] {
        guard let trailingNode = self.trailingNode, trailingNode.isNodeLoaded, self.isNodeLoaded else {
            return []
        }
        let offset = self.bodyLength
        return trailingNode.trailingSelectionTargets.map { target in
            return (NSRange(location: offset + target.range.location, length: target.range.length), trailingNode.view.convert(target.frame, to: self.view))
        }
    }

    func expandedSelection(_ range: NSRange) -> NSRange {
        var lowerBound = range.location
        var upperBound = range.location + range.length
        for target in self.targets() where max(lowerBound, target.range.location) < min(upperBound, target.range.location + target.range.length) {
            lowerBound = min(lowerBound, target.range.location)
            upperBound = max(upperBound, target.range.location + target.range.length)
        }
        return NSRange(location: lowerBound, length: upperBound - lowerBound)
    }

    func attributesAtPoint(_ point: CGPoint, orNearest: Bool) -> (Int, [NSAttributedString.Key: Any])? {
        let targets = self.targets()
        if let top = targets.map({ $0.frame.minY }).min(), point.y >= top - 4.0 {
            if orNearest {
                var nearest: (range: NSRange, frame: CGRect)?
                var nearestDistance = CGFloat.greatestFiniteMagnitude
                for target in targets {
                    let dx = max(0.0, max(target.frame.minX - point.x, point.x - target.frame.maxX))
                    let dy = max(0.0, max(target.frame.minY - point.y, point.y - target.frame.maxY))
                    let distance = dx + dy * 4.0
                    if distance < nearestDistance {
                        nearestDistance = distance
                        nearest = target
                    }
                }
                if let nearest {
                    return (point.x < nearest.frame.midX ? nearest.range.location : nearest.range.location + nearest.range.length, [:])
                }
            } else if let target = targets.first(where: { $0.frame.insetBy(dx: -2.0, dy: -2.0).contains(point) }) {
                return (target.range.location + min(1, max(0, target.range.length - 1)), [:])
            }
            return nil
        }
        guard let bodyNode = self.bodyNode else {
            return nil
        }
        return bodyNode.attributesAtPoint(self.view.convert(point, to: bodyNode.view), orNearest: orNearest)
    }

    func textRangeRects(in range: NSRange) -> (rects: [CGRect], start: TextRangeRectEdge, end: TextRangeRectEdge)? {
        var rects: [CGRect] = []
        var start: TextRangeRectEdge?
        var end: TextRangeRectEdge?
        let bodyLength = self.bodyLength
        if let bodyNode = self.bodyNode, range.location < bodyLength {
            let bodyRange = NSRange(location: range.location, length: min(range.location + range.length, bodyLength) - range.location)
            if bodyRange.length > 0, let result = bodyNode.textRangeRects(in: bodyRange) {
                let offset = bodyNode.view.convert(CGPoint(), to: self.view)
                rects.append(contentsOf: result.rects.map { $0.offsetBy(dx: offset.x, dy: offset.y) })
                start = TextRangeRectEdge(x: result.start.x + offset.x, y: result.start.y + offset.y, height: result.start.height)
                end = TextRangeRectEdge(x: result.end.x + offset.x, y: result.end.y + offset.y, height: result.end.height)
            }
        }
        for target in self.targets() {
            if max(range.location, target.range.location) < min(range.location + range.length, target.range.location + target.range.length) {
                rects.append(target.frame)
                if start == nil {
                    start = TextRangeRectEdge(x: target.frame.minX, y: target.frame.minY, height: target.frame.height)
                }
                end = TextRangeRectEdge(x: target.frame.maxX, y: target.frame.minY, height: target.frame.height)
            }
        }
        guard let start, let end, !rects.isEmpty else {
            return nil
        }
        return (rects, start, end)
    }
}
