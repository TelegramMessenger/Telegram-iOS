import XCTest
import UIKit
import ImageIO
import UniformTypeIdentifiers
@testable import Display

/// A photo pasted or dropped into the app (a JPEG or HEIC copied in Photos) arrives as a `UIImage` that keeps its EXIF
/// orientation in `imageOrientation` over the camera's unrotated pixels. UIKit draws it upright, but the media editor
/// reads `cgImage` (its textures, crop and export), so it showed a portrait photo turned 90° (bugs.telegram.org
/// c/67904). Paste and drop hand images on through `fixedOrientation()`: upright pixels, `.up`, same size.
final class FixedOrientationTests: XCTestCase {
    private struct RGB {
        let r: Int
        let g: Int
        let b: Int
    }

    private let width = 40
    private let height = 60
    // Quadrants of the upright picture: top-left, top-right, bottom-left, bottom-right.
    private let quadrants: [RGB] = [
        RGB(r: 255, g: 0, b: 0),
        RGB(r: 0, g: 255, b: 0),
        RGB(r: 0, g: 0, b: 255),
        RGB(r: 255, g: 255, b: 0)
    ]

    private let exifOrientations: [(exif: Int, orientation: UIImage.Orientation)] = [
        (1, .up),
        (2, .upMirrored),
        (3, .down),
        (4, .downMirrored),
        (5, .leftMirrored),
        (6, .right),
        (7, .rightMirrored),
        (8, .left)
    ]

    func testJPEGWithEachExifOrientationBecomesUprightPixels() throws {
        try self.checkEachOrientation(type: UTType.jpeg)
    }

    func testHEICWithEachExifOrientationBecomesUprightPixels() throws {
        let types = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
        try XCTSkipUnless(types.contains(UTType.heic.identifier), "no HEIC encoder in this runtime")
        try self.checkEachOrientation(type: UTType.heic)
    }

    func testPNGWithoutExifIsReturnedAsIs() throws {
        let data = try XCTUnwrap(self.encode(self.uprightPicture(), type: UTType.png, exifOrientation: nil))
        let image = try XCTUnwrap(UIImage(data: data))
        XCTAssertEqual(image.imageOrientation, .up)
        let fixed = image.fixedOrientation()
        XCTAssertTrue(fixed === image)
        try self.assertUpright(fixed, label: "png")
    }

    private func checkEachOrientation(type: UTType) throws {
        let upright = self.uprightPicture()
        for (exif, orientation) in self.exifOrientations {
            let label = "\(type.identifier) exif \(exif)"
            let stored = self.storedPixels(upright: upright, orientation: orientation)
            let data = try XCTUnwrap(self.encode(stored, type: type, exifOrientation: exif), label)
            let image = try XCTUnwrap(UIImage(data: data), label)
            XCTAssertEqual(image.imageOrientation, orientation, label)
            XCTAssertEqual(image.size, CGSize(width: self.width, height: self.height), label)

            // The fixture itself: UIKit, which applies the orientation, draws the upright picture.
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.0
            let drawn = UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
                image.draw(at: .zero)
            }
            try self.assertUpright(drawn, label: "\(label) (fixture)")

            let fixed = image.fixedOrientation()
            XCTAssertEqual(fixed.imageOrientation, .up, label)
            XCTAssertEqual(fixed.size, image.size, label)
            try self.assertUpright(fixed, label: label)
        }
    }

    private func uprightPicture() -> CGImage {
        let context = self.makeContext(width: self.width, height: self.height)
        let halfWidth = self.width / 2
        let halfHeight = self.height / 2
        // CGContext's origin is bottom-left: the top quadrants are at y = halfHeight.
        let rects = [
            CGRect(x: 0, y: halfHeight, width: halfWidth, height: halfHeight),
            CGRect(x: halfWidth, y: halfHeight, width: halfWidth, height: halfHeight),
            CGRect(x: 0, y: 0, width: halfWidth, height: halfHeight),
            CGRect(x: halfWidth, y: 0, width: halfWidth, height: halfHeight)
        ]
        for (rect, color) in zip(rects, self.quadrants) {
            context.setFillColor(red: CGFloat(color.r) / 255.0, green: CGFloat(color.g) / 255.0, blue: CGFloat(color.b) / 255.0, alpha: 1.0)
            context.fill(rect)
        }
        return context.makeImage()!
    }

    /// The pixels a camera stores for `orientation`: the upright picture under the inverse transform, which UIKit
    /// draws when given the inverse orientation (rotating left and right undo each other; the rest undo themselves).
    private func storedPixels(upright: CGImage, orientation: UIImage.Orientation) -> CGImage {
        let inverse: UIImage.Orientation
        switch orientation {
        case .left:
            inverse = .right
        case .right:
            inverse = .left
        default:
            inverse = orientation
        }
        let image = UIImage(cgImage: upright, scale: 1.0, orientation: inverse)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(at: .zero)
        }.cgImage!
    }

    private func encode(_ image: CGImage, type: UTType, exifOrientation: Int?) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, type.identifier as CFString, 1, nil) else {
            return nil
        }
        var properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 1.0]
        if let exifOrientation {
            properties[kCGImagePropertyOrientation] = exifOrientation
            properties[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFOrientation: exifOrientation]
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }
        return data as Data
    }

    /// Checks the raw `cgImage` pixels, as the media editor reads them: upright size and each quadrant's colour.
    private func assertUpright(_ image: UIImage, label: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let cgImage = try XCTUnwrap(image.cgImage, label, file: file, line: line)
        XCTAssertEqual(cgImage.width, self.width, label, file: file, line: line)
        XCTAssertEqual(cgImage.height, self.height, label, file: file, line: line)
        guard cgImage.width == self.width, cgImage.height == self.height else {
            return
        }
        let context = self.makeContext(width: self.width, height: self.height)
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: self.width, height: self.height))
        let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
        let bytesPerRow = context.bytesPerRow
        // Rows in memory run top to bottom.
        let centers = [
            (self.width / 4, self.height / 4),
            (self.width * 3 / 4, self.height / 4),
            (self.width / 4, self.height * 3 / 4),
            (self.width * 3 / 4, self.height * 3 / 4)
        ]
        let names = ["top-left", "top-right", "bottom-left", "bottom-right"]
        for (index, (x, y)) in centers.enumerated() {
            let offset = y * bytesPerRow + x * 4
            let actual = RGB(r: Int(bytes[offset]), g: Int(bytes[offset + 1]), b: Int(bytes[offset + 2]))
            let expected = self.quadrants[index]
            let distance = max(abs(actual.r - expected.r), abs(actual.g - expected.g), abs(actual.b - expected.b))
            XCTAssertLessThan(distance, 48, "\(label): \(names[index]) is \(actual), expected \(expected)", file: file, line: line)
        }
    }

    private func makeContext(width: Int, height: Int) -> CGContext {
        return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }
}
