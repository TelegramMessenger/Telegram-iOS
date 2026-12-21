import XCTest
import CoreImage
import Metal
import UIKit
import DualRoundVideoModel
@testable import DualVideoMessageCamera

@available(iOS 17.0, *)
final class DualRoundVideoWarmUpTests: XCTestCase {
    func testEverythingIsDrawn() throws {
        // (A simulator's test process may have none; a device's log says "drawing warmed up".)
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil, "no Metal device")
        XCTAssertTrue(DualRoundVideoWarmUp.run())
    }

    func testEveryDrawingOfAChangeOfCamerasIsMadeOnce() {
        let layouts = DualRoundVideoWarmUp.movingLayouts()
        let dual = layouts.filter { $0.stickerFlip == nil }
        // The second camera at rest over the first one, and on its way: stretched, casting its shadow and not.
        XCTAssertTrue(dual.contains { $0.castShadow != nil && $0.front.stretch == 0.0 && $0.back.stretch == 0.0 })
        XCTAssertTrue(dual.contains { $0.castShadow != nil && $0.castShadow?.from.stretch != 0.0 })
        XCTAssertTrue(dual.contains { $0.castShadow == nil && $0.front.alpha > 0.0 && $0.back.alpha > 0.0 })
        // The turn from its start to its end.
        let turns = layouts.compactMap { $0.stickerFlip?.progress }
        XCTAssertGreaterThanOrEqual(turns.count, 5)
        XCTAssertLessThan(turns.min() ?? 1.0, 0.2)
        XCTAssertGreaterThan(turns.max() ?? 0.0, 0.8)
        // It is drawn as a chat opens: no more of it than there is to compile.
        XCTAssertLessThanOrEqual(layouts.count, 24)
    }

    /// Core Image compiles for each kind of picture: one read back from its file must be the kind the warm-up drew.
    func testAPictureReadBackIsOfTheKindTheWarmUpDraws() throws {
        let drawn = try XCTUnwrap(CameraLastFrames.plain(width: 72, height: 96, draw: { _ in }))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("stand-in-\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: url) }
        let image = UIGraphicsImageRenderer(size: CGSize(width: 72.0, height: 96.0), format: {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.0
            return format
        }()).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0.0, y: 0.0, width: 72.0, height: 96.0))
        }
        try XCTUnwrap(image.jpegData(compressionQuality: 0.85)).write(to: url)

        let read = try XCTUnwrap(CameraLastFrames.read(url))
        XCTAssertEqual(read.extent, drawn.extent)
        let bitmap = try XCTUnwrap(read.cgImage, "decoded when it is first drawn")
        let drawnBitmap = try XCTUnwrap(drawn.cgImage)
        XCTAssertEqual(bitmap.bitmapInfo, drawnBitmap.bitmapInfo)
        XCTAssertEqual(bitmap.bitsPerPixel, drawnBitmap.bitsPerPixel)
        XCTAssertEqual(bitmap.colorSpace?.name, drawnBitmap.colorSpace?.name)
    }

    func testNoPictureIsReadFromAMissingFile() {
        XCTAssertNil(CameraLastFrames.read(FileManager.default.temporaryDirectory.appendingPathComponent("no-such-picture.jpg")))
    }

    func testTheFileWaitsForSoundOnlyForAWhile() {
        XCTAssertTrue(DualRoundVideoPipeline.waitsForSound(withAudio: true, hasSound: false, sinceFirstPicture: 0.4))
        XCTAssertFalse(DualRoundVideoPipeline.waitsForSound(withAudio: true, hasSound: true, sinceFirstPicture: 0.0))
        XCTAssertFalse(DualRoundVideoPipeline.waitsForSound(withAudio: true, hasSound: false, sinceFirstPicture: 5.0), "a microphone that never starts holds the recording back")
        XCTAssertFalse(DualRoundVideoPipeline.waitsForSound(withAudio: false, hasSound: false, sinceFirstPicture: 0.0))
    }
}
