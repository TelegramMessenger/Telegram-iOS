import XCTest
import UIKit
import ImageIO
import UniformTypeIdentifiers
import SwiftSignalKit
import TelegramCore
import MediaResources
import DualRoundVideoModel
import DualRoundVideoMessageData
@testable import ChatMessageInteractiveInstantVideoNode

/// What a dual message is drawn from before its file is here (`DualRoundVideoMessageData`'s preview picture). The
/// server keeps a round video's stripped thumbnail and a 150 px video of it, both made from the file (both sides on
/// white), and no picture thumbnail: a received copy has the stripped one, then the file's first frame once the file's
/// start is here.
final class DualRoundVideoPreviewImageTests: XCTestCase {
    private func image(_ color: UIColor) -> UIImage {
        return UIGraphicsImageRenderer(size: CGSize(width: 4.0, height: 4.0)).image { context in
            color.setFill()
            context.fill(CGRect(x: 0.0, y: 0.0, width: 4.0, height: 4.0))
        }
    }

    private func collect(_ signal: Signal<UIImage?, NoError>) -> (values: () -> [UIImage?], disposable: Disposable) {
        var values: [UIImage?] = []
        let disposable = signal.start(next: { values.append($0) })
        return ({ values }, disposable)
    }

    func testAReceivedCopyShowsItsStrippedThumbnailUntilItsThumbnailArrives() {
        let stripped = self.image(.red)
        let fetched = self.image(.blue)
        let thumbnail = ValuePipe<UIImage?>()
        let (values, disposable) = self.collect(dualRoundVideoPreviewImage(drawnStart: .single(nil), wholeFrameAtHand: .single(nil), stripped: { stripped }, thumbnail: thumbnail.signal() |> take(1)))
        defer { disposable.dispose() }

        XCTAssertEqual(values().count, 1)
        XCTAssertTrue(values().first.flatMap { $0 } === stripped)

        thumbnail.putNext(fetched)
        XCTAssertEqual(values().count, 2)
        XCTAssertTrue(values().last.flatMap { $0 } === fetched)
    }

    func testAReceivedCopyWithOnlyAStrippedThumbnailShowsIt() {
        let stripped = self.image(.red)
        let (values, disposable) = self.collect(dualRoundVideoPreviewImage(drawnStart: .single(nil), wholeFrameAtHand: .single(nil), stripped: { stripped }, thumbnail: nil))
        defer { disposable.dispose() }

        XCTAssertEqual(values().count, 1)
        XCTAssertTrue(values().first.flatMap { $0 } === stripped)
    }

    /// A reply panel's image node goes from one message to another: asked to, a file with nothing to show yet says so, and
    /// the other message's picture goes. The chat's own node is not asked to: it would lose the picture it has.
    func testAFileWithNothingToShowYetSaysSoWhenAskedTo() {
        let thumbnail = ValuePipe<UIImage?>()
        let (asked, askedDisposable) = self.collect(dualRoundVideoPreviewImage(drawnStart: .single(nil), wholeFrameAtHand: .single(nil), stripped: { nil }, thumbnail: thumbnail.signal() |> take(1), sendsNoPicture: true))
        defer { askedDisposable.dispose() }
        let (values, disposable) = self.collect(dualRoundVideoPreviewImage(drawnStart: .single(nil), wholeFrameAtHand: .single(nil), stripped: { nil }, thumbnail: thumbnail.signal() |> take(1)))
        defer { disposable.dispose() }
        XCTAssertEqual(asked().count, 1)
        XCTAssertNil(asked().first.flatMap { $0 })
        XCTAssertTrue(values().isEmpty)

        let frame = self.image(.blue)
        thumbnail.putNext(frame)
        XCTAssertEqual(asked().count, 2)
        XCTAssertTrue(asked().last.flatMap { $0 } === frame)
        XCTAssertEqual(values().count, 1)

        // One with a picture sends that alone.
        let red = self.image(.red)
        let (some, someDisposable) = self.collect(dualRoundVideoPreviewImage(drawnStart: .single(nil), wholeFrameAtHand: .single(nil), stripped: { red }, thumbnail: nil, sendsNoPicture: true))
        defer { someDisposable.dispose() }
        XCTAssertEqual(some().count, 1)
        XCTAssertTrue(some().first.flatMap { $0 } === red)
    }

    func testTheSendersDrawnStartIsTheOnlyPreview() {
        let firstFrame = self.image(.green)
        var thumbnailSubscribed = false
        let thumbnail = Signal<UIImage?, NoError> { subscriber in
            thumbnailSubscribed = true
            subscriber.putNext(nil)
            return EmptyDisposable
        }
        var strippedDecoded = false
        let red = self.image(.red)
        var wholeFrameRead = false
        let wholeFrame = Signal<UIImage?, NoError> { subscriber in
            wholeFrameRead = true
            subscriber.putNext(nil)
            return EmptyDisposable
        }
        let (values, disposable) = self.collect(dualRoundVideoPreviewImage(drawnStart: .single(firstFrame), wholeFrameAtHand: wholeFrame, stripped: {
            strippedDecoded = true
            return red
        }, thumbnail: thumbnail))
        defer { disposable.dispose() }

        XCTAssertEqual(values().count, 1)
        XCTAssertTrue(values().first.flatMap { $0 } === firstFrame)
        XCTAssertFalse(thumbnailSubscribed)
        XCTAssertFalse(strippedDecoded)
        XCTAssertFalse(wholeFrameRead)
    }

    /// The file's whole frame already made (any device that has had the file's start) is the only preview: shown with the
    /// stripped thumbnail just before it, the image node (which draws on a concurrent queue) can draw the two out of order
    /// and leave the blurred one, as the chat list did.
    func testAWholeFrameAtHandIsTheOnlyPreview() {
        let frame = self.image(.blue)
        var strippedDecoded = false
        var thumbnailSubscribed = false
        let thumbnail = Signal<UIImage?, NoError> { _ in
            thumbnailSubscribed = true
            return EmptyDisposable
        }
        let (values, disposable) = self.collect(dualRoundVideoPreviewImage(drawnStart: .single(nil), wholeFrameAtHand: .single(frame), stripped: {
            strippedDecoded = true
            return self.image(.red)
        }, thumbnail: thumbnail))
        defer { disposable.dispose() }

        XCTAssertEqual(values().count, 1)
        XCTAssertTrue(values().first.flatMap { $0 } === frame)
        XCTAssertFalse(strippedDecoded)
        XCTAssertFalse(thumbnailSubscribed)
    }

    /// A real stripped thumbnail (the server's format: version 1, its two sides, then a JPEG's body without the header and
    /// footer `decodeTinyThumbnail` puts back; made by libjpeg at quality 20, whose header is that one byte for byte but
    /// the sides) of a dual message's file at 40 px: the main side, the top left 576/848 of the frame, red, the rest of
    /// the frame white, as the server makes it from the file's first frame.
    static let strippedWholeFrame = Data(base64Encoded: "ASgor0UUViekFaul/wDHs3++f5CsqtXS/wDj2b/fP8hVR3Ma3wFyiiitDjOeorV/syH+9J+Y/wAKP7Mh/vSfmP8ACs+VnZ7aJlVq6X/x7N/vn+Qo/syH+9J+Y/wqxbwLboUQkgnPNNJpmdSpGUbIkoooqznCiiigAooooAKKKKAP")!

    /// The red, green and blue of `image` at (`x`, `y`), fractions of its sides from the top left.
    static func color(of image: UIImage, x: CGFloat, y: CGFloat) throws -> (r: Int, g: Int, b: Int) {
        let cgImage = try XCTUnwrap(image.cgImage)
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let width = CGFloat(cgImage.width)
        let height = CGFloat(cgImage.height)
        // The pixel at (x, y) from the top lands on the context's only one (Core Graphics is y up).
        context.draw(cgImage, in: CGRect(x: -floor(x * width), y: -(height - 1.0 - floor(y * height)), width: width, height: height))
        return (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
    }

    /// The server makes a dual message's stripped thumbnail from its file's first frame, both sides on white. A received
    /// copy's preview is drawn over the message's canvas as its start, so it is that frame's part whose camera is in the
    /// big circle: no white band below it, no other side beside it.
    func testAReceivedCopysStrippedThumbnailIsItsStartsLargePicture() throws {
        let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: Self.strippedWholeFrame, mimeType: "video/mp4", size: nil, attributes: [], alternativeRepresentations: [])
        let layout = DualRoundVideoMessageLayout.recorded(DualRoundVideoMetadata(hadDual: true, frame: .standard, duration: 2.0, initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: true), inputs: [], reactions: [], flips: []))
        let preview = try XCTUnwrap(dualRoundVideoStrippedPreview(file: file, contentsRect: layout.startPictureContentsRect))
        XCTAssertEqual(preview.size.width / preview.size.height, 1.0, accuracy: 0.01)
        for (x, y) in [(0.5, 0.5), (0.5, 0.9), (0.9, 0.5), (0.9, 0.9), (0.1, 0.1)] {
            let color = try Self.color(of: preview, x: x, y: y)
            XCTAssertGreaterThan(color.r, 150, "(\(x), \(y)): \(color)")
            XCTAssertLessThan(color.g, 110, "(\(x), \(y)) is not the main side's red: \(color)")
        }
    }

    func testAFileWithoutAStrippedThumbnailHasNone() {
        let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil, attributes: [], alternativeRepresentations: [])
        XCTAssertNil(dualRoundVideoStrippedPreview(file: file, contentsRect: CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0)))
    }

    /// A stripped thumbnail is about 40 px a side; drawn into a 200 pt circle as it is, its pixels would show. It is
    /// blurred as a plain round video's is: a hard edge comes out as a ramp.
    func testAStrippedThumbnailIsBlurred() throws {
        let side = 40
        let sharp = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.0
            return format
        }()).image { context in
            UIColor.black.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side / 2, height: side))
            UIColor.white.setFill()
            context.fill(CGRect(x: side / 2, y: 0, width: side / 2, height: side))
        }
        let jpeg = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(jpeg, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(sharp.cgImage), [kCGImageDestinationLossyCompressionQuality: 1.0] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))

        let source = try XCTUnwrap(CGImageSourceCreateWithData(jpeg as CFData, nil))
        let blurred = try XCTUnwrap(dualRoundVideoBlurredPreview(image: try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))))
        let cgImage = try XCTUnwrap(blurred.cgImage)
        XCTAssertEqual(CGFloat(cgImage.width) / CGFloat(cgImage.height), 1.0, accuracy: 0.01)

        // The row through the middle, read back as grey levels.
        let width = cgImage.width
        var row = [UInt8](repeating: 0, count: width)
        let context = try XCTUnwrap(CGContext(data: &row, width: width, height: 1, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.draw(cgImage, in: CGRect(x: 0, y: -CGFloat(cgImage.height / 2), width: CGFloat(width), height: CGFloat(cgImage.height)))
        let ramp = row.filter { $0 > 40 && $0 < 215 }
        XCTAssertGreaterThan(ramp.count, width / 10, "the edge between the halves is not blurred: \(row)")
        XCTAssertLessThan(Int(row[1]), 60)
        XCTAssertGreaterThan(Int(row[width - 2]), 195)
    }

    /// The file's first frame is the whole frame too: cut the same way, not blurred.
    func testAFramePictureIsCutToTheStartsLargePicture() throws {
        let side = 848
        let frame = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.0
            return format
        }()).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 576, height: 576))
        }
        let jpeg = try XCTUnwrap(frame.jpegData(compressionQuality: 0.9))
        let cut = try XCTUnwrap(dualRoundVideoFramePreview(data: jpeg, contentsRect: CGRect(x: 0.0, y: 0.0, width: 576.0 / 848.0, height: 576.0 / 848.0)))
        XCTAssertEqual(cut.cgImage?.width, 576)
        XCTAssertEqual(cut.cgImage?.height, 576)
        for (x, y) in [(0.02, 0.02), (0.98, 0.98), (0.98, 0.02), (0.02, 0.98)] {
            let color = try Self.color(of: cut, x: x, y: y)
            XCTAssertGreaterThan(color.r, 200, "(\(x), \(y)): \(color)")
            XCTAssertLessThan(color.g, 60, "(\(x), \(y)) is not the main side's red: \(color)")
        }
    }

    /// Which cached picture is the file's whole frame, to be cut: the video's first frame, made from the file, for a
    /// message with display metadata (also when it fails its check); none for an entry, whose builds kept the drawn start
    /// under that key (read as the drawn start, so a frame made there would be too).
    func testWhichPictureIsTheFilesWholeFrame() throws {
        let metadata = DualRoundVideoMetadata(hadDual: true, frame: .standard, duration: 2.0, initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: true), inputs: [], reactions: [], flips: [])
        XCTAssertNil(DualRoundVideoMessageLayout.recorded(metadata).wholeFrameRepresentation)
        let events = try XCTUnwrap(DualRoundVideoDisplayEncoding.events(of: metadata, sides: DualRoundVideoSideTimeline(samples: [DualRoundVideoSideTimeline.Sample(time: 0.0, left: .front)]), timescale: 600))
        XCTAssertTrue(DualRoundVideoMessageLayout.events(DualRoundVideoDisplayEvents(events: events, frameWidth: 848, frameHeight: 848, duration: 2.0)).wholeFrameRepresentation is CachedVideoFirstFrameRepresentation)
        let failed = try XCTUnwrap(DualRoundVideoMessageLayout.failing(DualRoundVideoDisplayEvents(events: events + [DualRoundVideoDisplayEvent(pts: 1, isInstant: false, data: .pipMove(x: 20000, y: 0))], frameWidth: 848, frameHeight: 848, duration: 2.0)))
        XCTAssertTrue(failed.wholeFrameRepresentation is CachedVideoFirstFrameRepresentation)
    }

    /// Which cached pictures are the drawn start: its own key; an entry's first frame too (builds before this one kept
    /// it only there); none for metadata that plays plain.
    func testWhereADrawnStartIsKept() throws {
        let metadata = DualRoundVideoMetadata(hadDual: true, frame: .standard, duration: 2.0, initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: true), inputs: [], reactions: [], flips: [])
        let entry = DualRoundVideoMessageLayout.recorded(metadata).drawnStartRepresentations
        XCTAssertEqual(entry.count, 2)
        XCTAssertTrue(entry.first is CachedDualRoundVideoStartRepresentation)
        XCTAssertTrue(entry.last is CachedVideoFirstFrameRepresentation)
        let events = try XCTUnwrap(DualRoundVideoDisplayEncoding.events(of: metadata, sides: DualRoundVideoSideTimeline(samples: [DualRoundVideoSideTimeline.Sample(time: 0.0, left: .front)]), timescale: 600))
        let sent = DualRoundVideoMessageLayout.events(DualRoundVideoDisplayEvents(events: events, frameWidth: 848, frameHeight: 848, duration: 2.0)).drawnStartRepresentations
        XCTAssertEqual(sent.count, 1)
        XCTAssertTrue(sent.first is CachedDualRoundVideoStartRepresentation, "never the first frame, which any device may make from the file")
        let failed = try XCTUnwrap(DualRoundVideoMessageLayout.failing(DualRoundVideoDisplayEvents(events: events + [DualRoundVideoDisplayEvent(pts: 1, isInstant: false, data: .pipMove(x: 20000, y: 0))], frameWidth: 848, frameHeight: 848, duration: 2.0)))
        XCTAssertTrue(failed.drawnStartRepresentations.isEmpty)
    }

    /// A picture made off main from a signal that ends at once (a stored picture's data) is not lost: a value handed on
    /// through a concurrent queue (`deliverOn`) is dropped when its end, sent as a block of its own, overtakes the work
    /// on the value (the chat list showed no picture, 2026-12-17).
    func testAPictureMadeOffMainArrivesThoughItsSourceEndsAtOnce() {
        for _ in 0 ..< 5 {
            let values = Atomic<[String]>(value: [])
            let ended = self.expectation(description: "ended")
            let signal = dualRoundVideoFirstValueOffMain(Signal<Int, NoError>.single(1), transform: { value -> String in
                usleep(20_000)
                return "made \(value)"
            })
            let disposable = signal.start(next: { value in
                let _ = values.modify { $0 + [value] }
            }, completed: {
                ended.fulfill()
            })
            self.wait(for: [ended], timeout: 2.0)
            disposable.dispose()
            XCTAssertEqual(values.with { $0 }, ["made 1"])
        }
    }
}
