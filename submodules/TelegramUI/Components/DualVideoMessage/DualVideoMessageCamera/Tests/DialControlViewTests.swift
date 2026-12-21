import UIKit
import XCTest
@testable import DualVideoMessageCamera

@available(iOS 17.0, *)
final class DialControlViewTests: XCTestCase {
    /// How much of a view's picture is drawn, its shadow aside.
    private func drawnPixels(_ view: UIView) -> Int {
        view.layer.shadowOpacity = 0.0
        view.layoutIfNeeded()
        let size = CGSize(width: max(1.0, ceil(view.bounds.width)), height: max(1.0, ceil(view.bounds.height)))
        let width = Int(size.width), height = Int(size.height)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                return
            }
            view.layer.render(in: context)
        }
        return stride(from: 3, to: pixels.count, by: 4).filter { pixels[$0] > 64 }.count
    }

    func testTheZoomsNumbersAreDrawn() {
        let dial = DialControlView()
        dial.configure(DialScale(stops: [0.5, 1.0, 2.0], range: 0.5 ... 4.0))
        XCTAssertEqual(dial.stopViews.count, 3)
        for view in dial.stopViews {
            XCTAssertGreaterThan(self.drawnPixels(view.button), 10)
            XCTAssertGreaterThan(self.drawnPixels(view.mark), 10)
        }
    }

    func testEachMasksIconIsDrawn() {
        let dial = DialControlView()
        dial.configure(.items(symbols: DualCameraMask.allCases.map(\.symbol), names: DualCameraMask.allCases.map { "\($0)" }))
        XCTAssertEqual(dial.stopViews.count, DualCameraMask.allCases.count)
        for (index, view) in dial.stopViews.enumerated() {
            XCTAssertGreaterThan(self.drawnPixels(view.button), 10, "the row's icon \(index)")
            XCTAssertGreaterThan(self.drawnPixels(view.mark), 10, "the scale's icon \(index)")
        }
    }
}
