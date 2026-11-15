import XCTest
import UIKit
import ImageIO
import UniformTypeIdentifiers
@testable import Display

/// An image whose bytes come from someone else (an audio file's embedded cover, a remote thumbnail) is decoded through
/// `decodeUntrustedImage` / `generateUntrustedImageAspectFilled`: its pixel dimensions are checked before decoding,
/// the decode is downsampled to what the target needs, and the output bitmap stays bounded whatever the aspect ratio.
/// A 1×100,000 cover aspect-filled into 48×48 used to ask for a 48×4,800,000pt bitmap (several GB at 3x).
final class UntrustedImageDecodingTests: XCTestCase {
    private func imageData(width: Int, height: Int, color: UIColor = .red, type: UTType, properties: [CFString: Any]?) -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(color.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return self.encode(context.makeImage()!, type: type, properties: properties)
    }

    private func pngData(width: Int, height: Int, color: UIColor = .red) -> Data {
        return self.imageData(width: width, height: height, color: color, type: UTType.png, properties: nil)
    }

    private func encode(_ image: CGImage, type: UTType, properties: [CFString: Any]?) -> Data {
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data as CFMutableData, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, properties as CFDictionary?)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    /// A valid gray PNG streamed from a data provider, so that a large one needs no bitmap of its size to encode.
    private func streamedPngData(width: Int, height: Int, interlaced: Bool = false) -> Data {
        var callbacks = CGDataProviderDirectCallbacks(version: 0, getBytePointer: nil, releaseBytePointer: nil, getBytesAtPosition: { _, buffer, _, count in
            memset(buffer, 0x80, count)
            return count
        }, releaseInfo: nil)
        let provider = CGDataProvider(directInfo: nil, size: off_t(width * height), callbacks: &callbacks)!
        let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        return self.encode(image, type: UTType.png, properties: interlaced ? [kCGImagePropertyPNGDictionary: [kCGImagePropertyPNGInterlaceType: 1]] : nil)
    }

    /// A two-frame animated PNG.
    private func animatedPngData(width: Int, height: Int) -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let image = context.makeImage()!
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data as CFMutableData, UTType.png.identifier as CFString, 2, nil)!
        CGImageDestinationSetProperties(destination, [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGLoopCount: 0]] as CFDictionary)
        for _ in 0 ..< 2 {
            CGImageDestinationAddImage(destination, image, [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: 0.1]] as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    /// A streamed PNG made a single-frame animated PNG: acTL and fcTL chunks after its IHDR.
    private func singleFrameAnimatedPngData(width: Int, height: Int) -> Data {
        func crc32(_ bytes: [UInt8]) -> UInt32 {
            var crc: UInt32 = 0xffffffff
            for byte in bytes {
                crc ^= UInt32(byte)
                for _ in 0 ..< 8 {
                    crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xedb88320 : crc >> 1
                }
            }
            return ~crc
        }
        func bigEndian(_ value: UInt32) -> [UInt8] {
            return [UInt8(value >> 24), UInt8((value >> 16) & 0xff), UInt8((value >> 8) & 0xff), UInt8(value & 0xff)]
        }
        func chunk(_ type: String, _ payload: [UInt8]) -> [UInt8] {
            let typeAndPayload = Array(type.utf8) + payload
            return bigEndian(UInt32(payload.count)) + typeAndPayload + bigEndian(crc32(typeAndPayload))
        }
        var bytes = [UInt8](self.streamedPngData(width: width, height: height))
        // Signature (8) and IHDR (4 length + 4 type + 13 payload + 4 CRC).
        let afterHeader = 8 + 25
        let actl = chunk("acTL", bigEndian(1) + bigEndian(0))
        let fctl = chunk("fcTL", bigEndian(0) + bigEndian(UInt32(width)) + bigEndian(UInt32(height)) + bigEndian(0) + bigEndian(0) + [0, 1, 0, 10, 0, 0])
        bytes.insert(contentsOf: actl + fctl, at: afterHeader)
        return Data(bytes)
    }

    /// What ImageIO itself reads from the header, so a rejection is shown to be the limits' and not ImageIO's.
    private func imageIOPixelSize(_ data: Data) -> CGSize? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any], let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int else {
            return nil
        }
        return CGSize(width: CGFloat(width), height: CGFloat(height))
    }

    private func physicalFootprintPeak() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { pointer in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), pointer, &count)
            }
        }
        return result == KERN_SUCCESS ? UInt64(max(0, info.ledger_phys_footprint_peak)) : 0
    }

    private func pixelColor(_ image: CGImage, x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
        var data = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &data, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: -CGFloat(x), y: -CGFloat(image.height - 1 - y), width: CGFloat(image.width), height: CGFloat(image.height)))
        return (data[0], data[1], data[2], data[3])
    }

    private let target = CGSize(width: 48.0, height: 48.0)

    private func assertBounded(_ image: UIImage?, file: StaticString = #filePath, line: UInt = #line) {
        guard let image else {
            return
        }
        guard let cgImage = image.cgImage else {
            XCTFail("no bitmap", file: file, line: line)
            return
        }
        XCTAssertLessThanOrEqual(image.size.width, self.target.width * untrustedImageMaxAspectFillOverflow, file: file, line: line)
        XCTAssertLessThanOrEqual(image.size.height, self.target.height * untrustedImageMaxAspectFillOverflow, file: file, line: line)
        XCTAssertLessThanOrEqual(CGFloat(cgImage.width), self.target.width * untrustedImageMaxAspectFillOverflow * 3.0, file: file, line: line)
        XCTAssertLessThanOrEqual(CGFloat(cgImage.height), self.target.height * untrustedImageMaxAspectFillOverflow * 3.0, file: file, line: line)
    }

    func testExtremeCoversAreRejectedWithoutTrapping() {
        XCTAssertNil(generateUntrustedImageAspectFilled(self.pngData(width: 1, height: 100_000), size: self.target, scale: 3.0))
        XCTAssertNil(generateUntrustedImageAspectFilled(self.pngData(width: 100_000, height: 1), size: self.target, scale: 3.0))
    }

    func testLongestAcceptedSideStaysBounded() {
        for (width, height) in [(1, untrustedImageMaxSide), (untrustedImageMaxSide, 1)] {
            let image = generateUntrustedImageAspectFilled(self.pngData(width: width, height: height), size: self.target, scale: 3.0)
            XCTAssertNotNil(image)
            self.assertBounded(image)
        }
    }

    func testFullDecodeFormatsHaveALowerPixelLimit() {
        XCTAssertEqual(untrustedImagePixelSize(self.streamedPngData(width: 3000, height: 3000)), CGSize(width: 3000.0, height: 3000.0))
        let interlaced = self.streamedPngData(width: 3000, height: 3000, interlaced: true)
        XCTAssertEqual(self.imageIOPixelSize(interlaced), CGSize(width: 3000.0, height: 3000.0))
        XCTAssertNil(untrustedImagePixelSize(interlaced))
        XCTAssertEqual(untrustedImagePixelSize(self.streamedPngData(width: 2048, height: 2048, interlaced: true)), CGSize(width: 2048.0, height: 2048.0))

        for animated in [self.animatedPngData(width: 2100, height: 2100), self.singleFrameAnimatedPngData(width: 2100, height: 2100)] {
            XCTAssertEqual(self.imageIOPixelSize(animated), CGSize(width: 2100.0, height: 2100.0))
            XCTAssertNil(untrustedImagePixelSize(animated))
        }
        XCTAssertEqual(untrustedImagePixelSize(self.streamedPngData(width: 2100, height: 2100)), CGSize(width: 2100.0, height: 2100.0))

        // ImageIO writes a tiled HEIC by default, which is downsampled while decoding, and a single coded image when
        // its tile is the whole image. The simulator may have no HEIC encoder.
        if (CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []).contains(UTType.heic.identifier) {
            let tiled = self.imageData(width: 2100, height: 2100, type: UTType.heic, properties: nil)
            XCTAssertEqual(untrustedImagePixelSize(tiled), CGSize(width: 2100.0, height: 2100.0))
            let untiled = self.imageData(width: 2100, height: 2100, type: UTType.heic, properties: [kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFTileWidth: 2100, kCGImagePropertyTIFFTileLength: 2100]])
            XCTAssertEqual(self.imageIOPixelSize(untiled), CGSize(width: 2100.0, height: 2100.0))
            XCTAssertNil(untrustedImagePixelSize(untiled))
        }

        let gif = self.imageData(width: 2100, height: 2100, type: UTType.gif, properties: nil)
        XCTAssertEqual(self.imageIOPixelSize(gif), CGSize(width: 2100.0, height: 2100.0))
        XCTAssertNil(untrustedImagePixelSize(gif))
        XCTAssertNotNil(generateUntrustedImageAspectFilled(self.imageData(width: 600, height: 600, type: UTType.gif, properties: nil), size: self.target, scale: 3.0))
    }

    /// The largest accepted image that ImageIO decodes at full size. The footprint peak is the process's, so the
    /// difference is a lower bound: what it catches is a decode far above the limit's ~16 MB.
    func testInterlacedPngAtTheLimitDecodesInBoundedMemory() {
        let data = self.imageData(width: 2048, height: 2048, type: UTType.png, properties: [kCGImagePropertyPNGDictionary: [kCGImagePropertyPNGInterlaceType: 1]])
        let peakBefore = self.physicalFootprintPeak()
        let image = generateUntrustedImageAspectFilled(data, size: self.target, scale: 3.0)
        XCTAssertEqual(image?.size, self.target)
        XCTAssertLessThan(self.physicalFootprintPeak() - peakBefore, 64 * 1024 * 1024)
    }

    func testOversizedDimensionsAreRejectedBeforeDecoding() {
        let tooLong = self.streamedPngData(width: untrustedImageMaxSide + 1, height: 1)
        XCTAssertEqual(self.imageIOPixelSize(tooLong), CGSize(width: CGFloat(untrustedImageMaxSide + 1), height: 1.0))
        XCTAssertNil(untrustedImagePixelSize(tooLong))
        XCTAssertNil(decodeUntrustedImage(tooLong, fillingPixelSize: CGSize(width: 144.0, height: 144.0)))
        XCTAssertNil(generateUntrustedImageAspectFilled(tooLong, size: self.target, scale: 3.0))

        let tooManyPixels = self.streamedPngData(width: 7000, height: 7000)
        XCTAssertEqual(self.imageIOPixelSize(tooManyPixels), CGSize(width: 7000.0, height: 7000.0))
        XCTAssertNil(untrustedImagePixelSize(tooManyPixels))
        XCTAssertNil(generateUntrustedImageAspectFilled(tooManyPixels, size: self.target, scale: 3.0))
    }

    func testExtremeRatioWithinLimitsIsCroppedToTheOverflowBound() {
        let data = self.pngData(width: 1, height: 1000)
        guard let image = generateUntrustedImageAspectFilled(data, size: self.target, scale: 3.0), let cgImage = image.cgImage else {
            XCTFail("no image")
            return
        }
        XCTAssertEqual(image.size, CGSize(width: 48.0, height: 48.0 * untrustedImageMaxAspectFillOverflow))
        XCTAssertEqual(cgImage.width, 144)
        XCTAssertEqual(cgImage.height, Int(144.0 * untrustedImageMaxAspectFillOverflow))
        let center = self.pixelColor(cgImage, x: cgImage.width / 2, y: cgImage.height / 2)
        XCTAssertEqual(center.r, 255)
        XCTAssertEqual(center.a, 255)
    }

    func testSquareCoverIsUnchanged() {
        let data = self.pngData(width: 600, height: 600)
        guard let image = generateUntrustedImageAspectFilled(data, size: self.target, scale: 3.0), let cgImage = image.cgImage else {
            XCTFail("no image")
            return
        }
        XCTAssertEqual(image.size, CGSize(width: 48.0, height: 48.0))
        XCTAssertEqual(cgImage.width, 144)
        XCTAssertEqual(cgImage.height, 144)
        let corner = self.pixelColor(cgImage, x: 0, y: 0)
        XCTAssertEqual(corner.r, 255)
        XCTAssertEqual(corner.g, 0)
        XCTAssertEqual(corner.a, 255)
    }

    func testModerateRatioKeepsTheAspectFilledSize() {
        let data = self.pngData(width: 400, height: 200)
        let image = generateUntrustedImageAspectFilled(data, size: self.target, scale: 3.0)
        XCTAssertEqual(image?.size, CGSize(width: 96.0, height: 48.0))
    }

    func testDecodeIsDownsampledToTheFilledSize() {
        let data = self.pngData(width: 2000, height: 1000)
        guard let image = decodeUntrustedImage(data, fillingPixelSize: CGSize(width: 144.0, height: 144.0)) else {
            XCTFail("no image")
            return
        }
        XCTAssertGreaterThanOrEqual(image.height, 144)
        XCTAssertLessThanOrEqual(image.width, 300)

        let full = decodeUntrustedImage(data, fillingPixelSize: nil)
        XCTAssertEqual(full?.width, 2000)
        XCTAssertEqual(full?.height, 1000)

        XCTAssertNil(decodeUntrustedImage(data, fillingPixelSize: .zero))
        XCTAssertNil(generateUntrustedImageAspectFilled(data, size: .zero, scale: 3.0))
    }

    func testOrientationIsApplied() {
        let context = CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(UIColor.blue.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        let data = self.encode(context.makeImage()!, type: UTType.jpeg, properties: [kCGImagePropertyOrientation: 6])

        XCTAssertEqual(untrustedImagePixelSize(data), CGSize(width: 100.0, height: 200.0))
        let image = decodeUntrustedImage(data, fillingPixelSize: nil)
        XCTAssertEqual(image?.width, 100)
        XCTAssertEqual(image?.height, 200)
    }

    /// Every EXIF orientation ends up as ImageIO's own transform would put it (which the decode does not use: see
    /// `testDpiAspectRatioIsNotApplied`).
    func testEveryOrientationMatchesImageIO() {
        let context = CGContext(data: nil, width: 60, height: 30, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let quadrants: [(CGRect, UIColor)] = [
            (CGRect(x: 0, y: 15, width: 30, height: 15), .red),
            (CGRect(x: 30, y: 15, width: 30, height: 15), .green),
            (CGRect(x: 0, y: 0, width: 30, height: 15), .blue),
            (CGRect(x: 30, y: 0, width: 30, height: 15), .yellow)
        ]
        for (rect, color) in quadrants {
            context.setFillColor(color.cgColor)
            context.fill(rect)
        }
        let source = context.makeImage()!
        for orientation in 1 ... 8 {
            let data = self.encode(source, type: UTType.tiff, properties: [kCGImagePropertyOrientation: orientation])
            let imageSource = CGImageSourceCreateWithData(data as CFData, nil)!
            let reference = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 60] as CFDictionary)!
            guard let image = decodeUntrustedImage(data, fillingPixelSize: nil) else {
                XCTFail("no image for orientation \(orientation)")
                continue
            }
            XCTAssertEqual(image.width, reference.width, "orientation \(orientation)")
            XCTAssertEqual(image.height, reference.height, "orientation \(orientation)")
            for (fx, fy) in [(0.25, 0.25), (0.75, 0.25), (0.25, 0.75), (0.75, 0.75)] {
                let expected = self.pixelColor(reference, x: Int(Double(reference.width) * fx), y: Int(Double(reference.height) * fy))
                let actual = self.pixelColor(image, x: Int(Double(image.width) * fx), y: Int(Double(image.height) * fy))
                XCTAssertLessThanOrEqual(abs(Int(expected.r) - Int(actual.r)) + abs(Int(expected.g) - Int(actual.g)) + abs(Int(expected.b) - Int(actual.b)), 24, "orientation \(orientation) at \(fx), \(fy)")
            }
        }
    }

    /// ImageIO's transform would also apply the pixel aspect ratio of the image's DPI: an 8192×8 image at 72000×72 DPI
    /// would decode as 8192×8000, a bitmap the header check never saw.
    func testDpiAspectRatioIsNotApplied() {
        let context = CGContext(data: nil, width: 8192, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(UIColor.red.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 8192, height: 8))
        for type in [UTType.png, UTType.jpeg] {
            let data = self.encode(context.makeImage()!, type: type, properties: [kCGImagePropertyDPIWidth: 72000.0, kCGImagePropertyDPIHeight: 72.0])
            let image = decodeUntrustedImage(data, fillingPixelSize: nil)
            XCTAssertEqual(image?.width, 8192, "\(type)")
            XCTAssertEqual(image?.height, 8, "\(type)")

            let peakBefore = self.physicalFootprintPeak()
            self.assertBounded(generateUntrustedImageAspectFilled(data, size: self.target, scale: 3.0))
            XCTAssertLessThan(self.physicalFootprintPeak() - peakBefore, 64 * 1024 * 1024, "\(type)")
        }
    }

    /// A fitted decode is bounded on both sides by the target, so panoramas and large camera photos keep a thumbnail.
    func testFittingAllowsPanoramasAndLargePhotos() {
        for (width, height) in [(16384, 4096), (8064, 6048)] {
            let data = self.streamedPngData(width: width, height: height)
            XCTAssertNil(untrustedImagePixelSize(data), "\(width)x\(height)")
            let peakBefore = self.physicalFootprintPeak()
            guard let image = decodeUntrustedImage(data, fittingPixelSize: CGSize(width: 180.0, height: 180.0)) else {
                XCTFail("no image for \(width)x\(height)")
                continue
            }
            XCTAssertEqual(max(image.width, image.height), 180, "\(width)x\(height)")
            XCTAssertLessThan(self.physicalFootprintPeak() - peakBefore, 128 * 1024 * 1024, "\(width)x\(height)")
        }

        let tooManyPixels = self.streamedPngData(width: 12000, height: 9000)
        XCTAssertEqual(self.imageIOPixelSize(tooManyPixels), CGSize(width: 12000.0, height: 9000.0))
        XCTAssertNil(decodeUntrustedImage(tooManyPixels, fittingPixelSize: CGSize(width: 180.0, height: 180.0)))
        let tooLong = self.streamedPngData(width: untrustedImageMaxFittedSide + 1, height: 1)
        XCTAssertNotNil(self.imageIOPixelSize(tooLong))
        XCTAssertNil(decodeUntrustedImage(tooLong, fittingPixelSize: CGSize(width: 180.0, height: 180.0)))

        // A format decoded at full size keeps its limit.
        XCTAssertNil(decodeUntrustedImage(self.streamedPngData(width: 3000, height: 3000, interlaced: true), fittingPixelSize: CGSize(width: 180.0, height: 180.0)))
        XCTAssertNil(decodeUntrustedImage(Data(), fittingPixelSize: CGSize(width: 180.0, height: 180.0)))
        XCTAssertNil(decodeUntrustedImage(self.pngData(width: 10, height: 10), fittingPixelSize: .zero))
    }

    func testFittingDoesNotUpscale() {
        let image = decodeUntrustedImage(self.pngData(width: 100, height: 50), fittingPixelSize: CGSize(width: 720.0, height: 720.0))
        XCTAssertEqual(image?.width, 100)
        XCTAssertEqual(image?.height, 50)
    }

    /// Turning a rotated wide-gamut photo upright keeps its colour space.
    func testOrientationKeepsWideGamut() {
        let p3 = CGColorSpace(name: CGColorSpace.displayP3)!
        let context = CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: p3, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(colorSpace: p3, components: [1.0, 0.0, 0.0, 1.0])!)
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
        let data = self.encode(context.makeImage()!, type: UTType.tiff, properties: [kCGImagePropertyOrientation: 6])
        guard let image = decodeUntrustedImage(data, fillingPixelSize: nil) else {
            XCTFail("no image")
            return
        }
        XCTAssertEqual(image.width, 20)
        var pixel = [UInt8](repeating: 0, count: 4)
        let p3Context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: p3, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        p3Context.draw(image, in: CGRect(x: -10.0, y: -20.0, width: CGFloat(image.width), height: CGFloat(image.height)))
        XCTAssertGreaterThanOrEqual(pixel[0], 250)
        XCTAssertLessThanOrEqual(pixel[1], 5)
        XCTAssertLessThanOrEqual(pixel[2], 5)
    }

    func testGarbageIsRejected() {
        XCTAssertNil(untrustedImagePixelSize(Data([1, 2, 3, 4])))
        XCTAssertNil(generateUntrustedImageAspectFilled(Data(), size: self.target, scale: 3.0))
    }
}
