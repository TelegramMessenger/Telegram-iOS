import Foundation
import UIKit
import SwiftMath

public enum InstantPageMathMode {
    case inline
    case block
}

public struct InstantPageMathRenderResult {
    public let image: UIImage
    public let size: CGSize
    public let width: CGFloat
    public let ascent: CGFloat
    public let descent: CGFloat
}

public final class InstantPageMathAttachment: NSObject {
    public let latex: String
    public let fontSize: CGFloat
    public let textColor: UIColor
    public let mode: InstantPageMathMode
    public let rendered: InstantPageMathRenderResult

    public init(latex: String, fontSize: CGFloat, textColor: UIColor, mode: InstantPageMathMode, rendered: InstantPageMathRenderResult) {
        self.latex = latex
        self.fontSize = fontSize
        self.textColor = textColor
        self.mode = mode
        self.rendered = rendered
    }

    func isEqual(to other: InstantPageMathAttachment) -> Bool {
        return self.latex == other.latex
            && self.fontSize == other.fontSize
            && self.mode == other.mode
            && self.textColor.isEqual(other.textColor)
            && self.rendered.size == other.rendered.size
            && self.rendered.ascent == other.rendered.ascent
            && self.rendered.descent == other.rendered.descent
    }
}

/// The longest formula source handed to SwiftMath, in UTF-16 code units: the server's cut for a block formula.
let instantPageMathMaxSourceLength = 16 * 1024
/// Scalars allowed in one grapheme cluster of a formula source. The longest emoji sequences have 10; SwiftMath reads
/// a formula one cluster at a time, and a cluster of thousands of combining marks once trapped in it.
let instantPageMathMaxScalarsPerCharacter = 32

/// Whether a formula source from a message is within the limits SwiftMath is given input under. A source outside them
/// gets no attachment, so it is drawn as its plain source text, like one that does not parse.
func instantPageMathSourceIsAcceptable(_ latex: String) -> Bool {
    if latex.utf16.count > instantPageMathMaxSourceLength {
        return false
    }
    for character in latex {
        if character.unicodeScalars.count > instantPageMathMaxScalarsPerCharacter {
            return false
        }
    }
    return true
}

/// The most pixels a formula's image may have (32 MiB of bitmap); a larger formula is drawn as its source text. Within the
/// length limit a matrix or a `\text` can still be wide and tall enough for hundreds of MB.
let instantPageMathMaxPixelCount: CGFloat = 8 * 1024 * 1024

/// The tallest formula drawn, in points (some 175 matrix rows); a taller one is drawn as its source text. A narrow
/// formula can be hundreds of thousands of points tall within the pixel limit, and an inline one makes its whole line
/// that tall.
let instantPageMathMaxHeight: CGFloat = 4096

/// The stack SwiftMath renders on. It recurses once per nesting level: a formula at the parser's limit
/// (`MTMathListBuilder.maxNestingDepth`, 64 levels) takes up to ~730 KiB in a debug build, more than the 512 KiB of the
/// GCD worker that lays a chat message out. `InstantPageMathTypesettingTests` keeps the deepest under half of it.
let instantPageMathRenderStackSize = 4 * 1024 * 1024

/// Written by the render thread before it signals, read by the waiting caller after.
private final class InstantPageMathRenderResultBox<T>: @unchecked Sendable {
    var value: T?
}

/// Runs `body` on a thread of its own with `instantPageMathRenderStackSize` of stack, and waits for it.
func instantPageMathRunOnRenderStack<T>(_ body: @escaping () -> T) -> T {
    let result = InstantPageMathRenderResultBox<T>()
    let semaphore = DispatchSemaphore(value: 0)
    let thread = Thread {
        result.value = body()
        semaphore.signal()
    }
    thread.stackSize = instantPageMathRenderStackSize
    thread.qualityOfService = Thread.current.qualityOfService
    thread.start()
    semaphore.wait()
    return result.value!
}

public func instantPageMathAttachment(latex: String, fontSize: CGFloat, textColor: UIColor, mode: InstantPageMathMode) -> InstantPageMathAttachment? {
    if !instantPageMathSourceIsAcceptable(latex) {
        return nil
    }

    let effectiveFontSize: CGFloat
    let multiplier: CGFloat = 1.12
    switch mode {
    case .inline:
        effectiveFontSize = fontSize * multiplier
    case .block:
        effectiveFontSize = fontSize * multiplier
    }

    guard let rendered = instantPageRenderMath(latex: latex, fontSize: effectiveFontSize, textColor: textColor, mode: mode), rendered.size.height <= instantPageMathMaxHeight else {
        return nil
    }
    return InstantPageMathAttachment(latex: latex, fontSize: effectiveFontSize, textColor: textColor, mode: mode, rendered: rendered)
}

private func instantPageRenderMath(latex: String, fontSize: CGFloat, textColor: UIColor, mode: InstantPageMathMode) -> InstantPageMathRenderResult? {
    let renderMode: MTMathUILabelMode
    switch mode {
    case .inline:
        renderMode = .text
    case .block:
        renderMode = .display
    }

    guard let rendered = instantPageMathRunOnRenderStack({
        return MTMathRenderer.render(latex: latex, fontSize: fontSize, textColor: textColor, mode: renderMode, maxPixelCount: instantPageMathMaxPixelCount)
    }) else {
        return nil
    }
    return InstantPageMathRenderResult(
        image: rendered.image,
        size: rendered.size,
        width: rendered.width,
        ascent: rendered.ascent,
        descent: rendered.descent
    )
}
