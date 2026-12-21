import Foundation
import UIKit

/// The recording timer's text ("0:04,87", 30 times a second during a take), shown as `DualVideoMessageTextView` shows it
/// without typesetting it for every tick. Each place of the value (a digit, the colon, the comma) is a view of its own
/// for each character it has shown, drawn once by the text view's own drawing of a whole value, clipped to the place's
/// columns; a tick shows the place's view for its new character and hides the old one, and only a character not yet
/// seen in its place typesets a value again. Typesetting the timer for every tick was 26 ms a second of an iPhone XS's
/// main thread during a take, and a new bitmap for the compositor each time.
///
/// The pixels are the text view's: a place's view draws in `draw(_:)` as the text view does, so UIKit gives it the same
/// kind of backing store (a picture drawn into a bitmap of our choosing, or a bare layer's backing store, came out a
/// level off here and there: UIKit keeps grey text in a grey one); the text is drawn without subpixel positioning
/// (`TextView.draw`) and the timer's digits are tabular, so a character's pixels depend only on it and its place. A
/// value with ink on a cut between places, or of another length, is shown by a text view, as before. Sized by whoever
/// lays it out (`sizeToFit`), as the text view is.
@available(iOS 17.0, *)
final class RecordingTimerTextView: UIView {
    var font: UIFont = UIFont.systemFont(ofSize: 17.0) {
        didSet {
            self.rebuild()
        }
    }
    var textColor: UIColor = .white {
        didSet {
            self.rebuild()
        }
    }
    var text: String = "" {
        didSet {
            if self.text != oldValue {
                self.show()
            }
        }
    }

    /// How many values it has typeset (as every tick did before).
    private(set) var typesetValues = 0

    /// A value that cannot be put together from places, shown by the text view that typeset it, as the timer always was.
    private var whole: DualVideoMessageTextView?
    private var places: RecordingTimerPlaces?
    /// Values of this length and size cannot be cut into places (the cuts are not inside the value): shown whole.
    private var uncut: (count: Int, size: CGSize)?
    /// Each place's view for each character it has shown.
    private var cells: [[Character: UIView]] = []
    private var shownCells: [UIView] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.registerForTraitChanges(UIView.themeTraits + [UITraitDisplayScale.self]) { (self: RecordingTimerTextView, _) in
            self.rebuild()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var scale: CGFloat {
        return max(1.0, self.traitCollection.displayScale)
    }

    /// Another font, colour or scale: the places are drawn again, from the value shown.
    private func rebuild() {
        self.dropPlaces()
        self.uncut = nil
        self.show()
    }

    private func dropPlaces() {
        for cell in self.cells.flatMap({ $0.values }) {
            cell.removeFromSuperview()
        }
        self.cells = []
        self.shownCells = []
        self.places = nil
    }

    /// (In no transaction of its own: its places are views, whose layers change at once outside an animation and, for
    /// `isHidden`, inside one too; and a transaction opened before anything else in a run loop pass touched a layer
    /// commits on its own, a message of its own to the render server 30 times a second.)
    private func show() {
        let characters = Array(self.text)
        if let cells = self.cellsShowing(characters) {
            self.showCells(cells)
            return
        }
        guard !characters.isEmpty else {
            self.showCells([])
            self.showWhole(nil)
            return
        }
        let value = DualVideoMessageTextView()
        value.font = self.font
        value.textColor = self.textColor.resolvedColor(with: self.traitCollection)
        value.text = self.text
        value.sizeToFit()
        self.typesetValues += 1
        let size = value.bounds.size

        if let places = self.places, !places.fits(count: characters.count, size: size) {
            self.dropPlaces()
        }
        if self.places == nil, !(self.uncut.map { $0.count == characters.count && $0.size == size } ?? false) {
            if let places = RecordingTimerPlaces(cuts: self.cuts(of: characters), size: size, scale: self.scale) {
                self.places = places
                self.cells = Array(repeating: [:], count: places.columns.count)
            } else {
                self.uncut = (characters.count, size)
            }
        }
        if let places = self.places, places.fits(count: characters.count, size: size), let picture = value.picture(scale: self.scale, traits: self.traitCollection), places.cutsAreEmpty(in: picture) {
            let frames = places.frames
            for (index, character) in characters.enumerated() where self.cells[index][character] == nil {
                self.cells[index][character] = self.makeCell(frame: frames[index], value: value)
            }
            if let cells = self.cellsShowing(characters) {
                self.showCells(cells)
                return
            }
        }
        self.showCells([])
        self.showWhole(value)
    }

    /// The value's own text view in place of the places (nil: neither).
    private func showWhole(_ value: DualVideoMessageTextView?) {
        if let whole = self.whole, whole !== value {
            whole.removeFromSuperview()
        }
        self.whole = value
        if let value, value.superview !== self {
            value.frame.origin = .zero
            self.addSubview(value)
        }
    }

    /// The places' views for a value, or nil when a character has not been shown in its place.
    private func cellsShowing(_ characters: [Character]) -> [UIView]? {
        guard !characters.isEmpty, characters.count == self.cells.count else {
            return nil
        }
        var result: [UIView] = []
        result.reserveCapacity(characters.count)
        for (index, character) in characters.enumerated() {
            guard let cell = self.cells[index][character] else {
                return nil
            }
            result.append(cell)
        }
        return result
    }

    /// Only the places whose character changed change: a tick hides one or two views and shows as many. (Their layers:
    /// a view's `isHidden`, which reads the layer's, also asks the scene, focus and motion effects about the change,
    /// two thirds of its time, for views that take part in none of them.)
    private func showCells(_ cells: [UIView]) {
        for (index, cell) in self.shownCells.enumerated() where index >= cells.count || cells[index] !== cell {
            cell.layer.isHidden = true
        }
        for (index, cell) in cells.enumerated() where index >= self.shownCells.count || self.shownCells[index] !== cell {
            cell.layer.isHidden = false
        }
        self.shownCells = cells
        if !cells.isEmpty {
            self.showWhole(nil)
        }
    }

    /// A place's view for the character `value` has there: the value's own drawing, clipped to the place, drawn when it
    /// is first displayed.
    private func makeCell(frame: CGRect, value: DualVideoMessageTextView) -> UIView {
        let cell = RecordingTimerCellView(frame: frame)
        cell.contentScaleFactor = self.scale
        cell.layer.isHidden = true
        cell.drawing = { [value] in
            value.drawText(at: CGPoint(x: -frame.minX, y: -frame.minY))
        }
        UIView.performWithoutAnimation {
            self.addSubview(cell)
        }
        return cell
    }

    /// Pixel columns between the characters: the one in which each prefix of the value ends. (Not the nearest column:
    /// a character is drawn from a whole pixel, and a digit's ink can start on the very column its place rounds to. At
    /// 2x that left no other column free between two digits; rounded down, every digit leaves the cut empty at 2x and
    /// 3x. A value with ink on a cut is shown by a text view all the same.)
    private func cuts(of characters: [Character]) -> [Int] {
        var result: [Int] = []
        for count in 1 ..< max(1, characters.count) {
            let width = NSAttributedString(string: String(characters.prefix(count)), attributes: [.font: self.font]).size().width
            result.append(Int((width * self.scale).rounded(.down)))
        }
        return result
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        if let places = self.places, places.frames.count == self.text.count, !self.text.isEmpty {
            return places.size
        }
        let value = DualVideoMessageTextView()
        value.font = self.font
        value.text = self.text
        return value.sizeThatFits(size)
    }

    override func sizeToFit() {
        self.bounds.size = self.sizeThatFits(CGSize(width: 10000.0, height: 10000.0))
    }

    override var isAccessibilityElement: Bool {
        get {
            return !self.text.isEmpty
        }
        set {
        }
    }

    override var accessibilityLabel: String? {
        get {
            return self.text
        }
        set {
        }
    }

    override var accessibilityTraits: UIAccessibilityTraits {
        get {
            return .staticText
        }
        set {
        }
    }
}

/// A place's view: drawn by its drawing (the text view's own, clipped to the place; kept, for whenever UIKit draws it
/// again), clear and not opaque as the text view is.
@available(iOS 17.0, *)
private final class RecordingTimerCellView: UIView {
    var drawing: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.backgroundColor = .clear
        self.isOpaque = false
        self.isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ rect: CGRect) {
        self.drawing?()
    }
}

/// Where a timer value of one length, size and scale is cut into places: at pixel columns, so that each place's view
/// lies on whole pixels.
struct RecordingTimerPlaces {
    let size: CGSize
    let scale: CGFloat
    /// The columns each place takes, in pixels.
    let columns: [Range<Int>]

    /// Nil when the cuts do not make one column range per character inside the value.
    init?(cuts: [Int], size: CGSize, scale: CGFloat) {
        let width = Int((size.width * scale).rounded())
        let bounds = [0] + cuts + [width]
        guard !cuts.isEmpty, zip(bounds, bounds.dropFirst()).allSatisfy({ $0 < $1 }) else {
            return nil
        }
        self.size = size
        self.scale = scale
        self.columns = zip(bounds, bounds.dropFirst()).map { $0 ..< $1 }
    }

    /// Where each place's view lies, in points: its columns and, but for the last, the cut after them, empty in every
    /// value shown from places (`cutsAreEmpty`). Moved by part of a pixel, every pixel beside a cut is then drawn from
    /// one place's own view, as one view would draw it, and the next place's adds nothing there. (Ending at the cut, a
    /// place's view was sampled apart from the next one's, and at 2x a digit's ink can reach the column before a cut.)
    var frames: [CGRect] {
        let last = self.columns.count - 1
        return self.columns.enumerated().map { index, columns in
            let end = index < last ? columns.upperBound + 1 : columns.upperBound
            return CGRect(x: CGFloat(columns.lowerBound) / self.scale, y: 0.0, width: CGFloat(end - columns.lowerBound) / self.scale, height: self.size.height)
        }
    }

    func fits(count: Int, size: CGSize) -> Bool {
        return count == self.columns.count && size == self.size
    }

    /// Nothing of the value is drawn on a cut (the first column of each place but the first): each place's ink is its
    /// own. The picture's alpha only is read, so its kind of bitmap does not matter.
    func cutsAreEmpty(in picture: CGImage) -> Bool {
        let width = picture.width
        let height = picture.height
        guard width == Int((self.size.width * self.scale).rounded()) else {
            return false
        }
        var alpha = [UInt8](repeating: 0, count: width * height)
        let drawn = alpha.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else {
                return false
            }
            context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else {
            return false
        }
        for range in self.columns.dropFirst() {
            for row in 0 ..< height where alpha[row * width + range.lowerBound] != 0 {
                return false
            }
        }
        return true
    }
}
