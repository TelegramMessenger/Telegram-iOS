import XCTest
import UIKit
import Postbox
import TelegramCore
import MediaResources
@testable import TelegramPresentationData

// A blurred wallpaper whose blurred representation is not generated yet (a peer wallpaper just uploaded, issue #214)
// must not resolve to the unblurred original for a caller that loads the blurred one asynchronously instead: the chat
// background took that image as final and showed the wallpaper unblurred until the app was restarted.
final class ChatControllerBackgroundImageTests: XCTestCase {
    // The lookup starts a blurred-representation fetch that is never disposed, as in the app, where the media box lives
    // for the process; releasing a media box with that fetch pending trips SwiftSignalKit's debug leak assertion.
    private static var retainedMediaBoxes: [MediaBox] = []

    private var basePath: String!
    private var mediaBox: MediaBox!

    override func setUp() {
        super.setUp()
        self.basePath = NSTemporaryDirectory() + "ChatControllerBackgroundImageTests-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: self.basePath, withIntermediateDirectories: true)
        self.mediaBox = MediaBox(basePath: self.basePath, isMainProcess: true)
        ChatControllerBackgroundImageTests.retainedMediaBoxes.append(self.mediaBox)
    }

    override func tearDown() {
        self.mediaBox = nil
        super.tearDown()
    }

    private func jpegData(color: UIColor, size: CGSize = CGSize(width: 4.0, height: 4.0)) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            color.setFill()
            context.fill(CGRect(origin: CGPoint(), size: size))
        }
        return image.jpegData(compressionQuality: 1.0)!
    }

    private func fileWallpaper(resource: LocalFileMediaResource, blur: Bool) -> TelegramWallpaper {
        let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: resource.fileId), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/jpeg", size: nil, attributes: [], alternativeRepresentations: [])
        return .file(TelegramWallpaper.File(id: resource.fileId, accessHash: 0, isCreator: false, isDefault: false, isPattern: false, isDark: false, slug: "slug\(resource.fileId)", file: file, settings: WallpaperSettings(blur: blur)))
    }

    private func imageWallpaper(resource: LocalFileMediaResource, blur: Bool) -> TelegramWallpaper {
        return .image([TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 4, height: 4), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)], WallpaperSettings(blur: blur))
    }

    private func storeOriginal(_ resource: LocalFileMediaResource) {
        self.mediaBox.storeResourceData(resource.id, data: self.jpegData(color: .red), synchronous: true)
    }

    private func storeBlurred(_ resource: LocalFileMediaResource) {
        let path = self.mediaBox.cachedRepresentationCompletePath(resource.id, representation: CachedBlurredWallpaperRepresentation())
        try! self.jpegData(color: .blue).write(to: URL(fileURLWithPath: path))
    }

    private func image(_ wallpaper: TelegramWallpaper, allowsUnblurredFallback: Bool) -> UIImage? {
        return chatControllerBackgroundImage(theme: nil, wallpaper: wallpaper, mediaBox: self.mediaBox, knockoutMode: false, cached: false, allowsUnblurredFallback: allowsUnblurredFallback)
    }

    func testBlurredFileWithoutBlurredRepresentationResolvesToNothingWithoutFallback() {
        let resource = LocalFileMediaResource(fileId: 1001)
        self.storeOriginal(resource)

        XCTAssertNil(self.image(self.fileWallpaper(resource: resource, blur: true), allowsUnblurredFallback: false))
    }

    func testBlurredImageWithoutBlurredRepresentationResolvesToNothingWithoutFallback() {
        let resource = LocalFileMediaResource(fileId: 1002)
        self.storeOriginal(resource)

        XCTAssertNil(self.image(self.imageWallpaper(resource: resource, blur: true), allowsUnblurredFallback: false))
    }

    func testBlurredFileWithoutBlurredRepresentationFallsBackToOriginalByDefault() {
        let resource = LocalFileMediaResource(fileId: 1003)
        self.storeOriginal(resource)

        XCTAssertNotNil(self.image(self.fileWallpaper(resource: resource, blur: true), allowsUnblurredFallback: true))
    }

    func testBlurredFileWithBlurredRepresentationResolvesWithoutFallback() {
        let resource = LocalFileMediaResource(fileId: 1004)
        self.storeOriginal(resource)
        self.storeBlurred(resource)

        XCTAssertNotNil(self.image(self.fileWallpaper(resource: resource, blur: true), allowsUnblurredFallback: false))
    }

    private func makeMediaBox() -> MediaBox {
        let path = self.basePath + "-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        let mediaBox = MediaBox(basePath: path, isMainProcess: true)
        ChatControllerBackgroundImageTests.retainedMediaBoxes.append(mediaBox)
        return mediaBox
    }

    // Stands in for the app's blur: the generated representation is a blue image.
    private func installBlurredRepresentationGenerator(_ mediaBox: MediaBox) {
        let basePath = self.basePath!
        let data = self.jpegData(color: .blue)
        mediaBox.fetchCachedResourceRepresentation = { _, _ in
            let path = basePath + "-blurred-\(UUID().uuidString).jpg"
            try? data.write(to: URL(fileURLWithPath: path))
            return .single(.temporaryPath(path))
        }
    }

    private func waitForFile(atPath path: String, timeout: TimeInterval = 5.0) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if FileManager.default.fileExists(atPath: path) {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        return FileManager.default.fileExists(atPath: path)
    }

    private func finalSignalImage(_ wallpaper: TelegramWallpaper, accountManagerMediaBox: MediaBox, accountMediaBox: MediaBox) -> UIImage? {
        let received = self.expectation(description: "final image")
        var result: UIImage?
        let disposable = chatControllerBackgroundImageSignal(wallpaper: wallpaper, mediaBox: accountManagerMediaBox, accountMediaBox: accountMediaBox).start(next: { value in
            if let (image, isFinal) = value, isFinal, result == nil {
                result = image
                received.fulfill()
            }
        })
        self.wait(for: [received], timeout: 5.0)
        disposable.dispose()
        return result
    }

    // The blurred image generated in the account media box lands in the shared one as its blurred representation: as its
    // original it would be blurred a second time there on a later load, and shown when the wallpaper's blur is off.
    func testBlurredFileSignalStoresBlurredImageAsSharedRepresentationNotOriginal() {
        let accountManagerMediaBox = self.makeMediaBox()
        let accountMediaBox = self.makeMediaBox()
        let resource = LocalFileMediaResource(fileId: 1006)
        accountMediaBox.storeResourceData(resource.id, data: self.jpegData(color: .red), synchronous: true)
        self.installBlurredRepresentationGenerator(accountMediaBox)

        XCTAssertNotNil(self.finalSignalImage(self.fileWallpaper(resource: resource, blur: true), accountManagerMediaBox: accountManagerMediaBox, accountMediaBox: accountMediaBox))

        XCTAssertTrue(self.waitForFile(atPath: accountManagerMediaBox.cachedRepresentationCompletePath(resource.id, representation: CachedBlurredWallpaperRepresentation())))
        XCTAssertNil(accountManagerMediaBox.completedResourcePath(resource))
    }

    // An original only in the shared media box is blurred there, without a download into the account's.
    func testBlurredFileSignalBlursOriginalInSharedMediaBox() {
        let accountManagerMediaBox = self.makeMediaBox()
        let accountMediaBox = self.makeMediaBox()
        let resource = LocalFileMediaResource(fileId: 1007)
        accountManagerMediaBox.storeResourceData(resource.id, data: self.jpegData(color: .red), synchronous: true)
        self.installBlurredRepresentationGenerator(accountManagerMediaBox)

        XCTAssertNotNil(self.finalSignalImage(self.fileWallpaper(resource: resource, blur: true), accountManagerMediaBox: accountManagerMediaBox, accountMediaBox: accountMediaBox))
    }

    private func pendingImageWallpaper(thumbnailId: Int64?, resourceId: Int64, in mediaBox: MediaBox) -> TelegramWallpaper {
        var representations: [TelegramMediaImageRepresentation] = []
        if let thumbnailId {
            // The thumbnail the upload helpers store: the crop fitted in 320x320.
            let thumbnailResource = LocalFileMediaResource(fileId: thumbnailId)
            mediaBox.storeResourceData(thumbnailResource.id, data: self.jpegData(color: .green, size: CGSize(width: 148.0, height: 320.0)), synchronous: true)
            representations.append(TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 148, height: 320), resource: thumbnailResource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
        }
        let resource = LocalFileMediaResource(fileId: resourceId)
        mediaBox.storeResourceData(resource.id, data: self.jpegData(color: .red, size: CGSize(width: 1440.0, height: 2960.0)), synchronous: true)
        representations.append(TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 1440, height: 2960), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
        return .image(representations, WallpaperSettings(blur: true))
    }

    // What the signal emits on subscription while the blurred image is still being generated (no generator here).
    private func immediateSignalValues(_ wallpaper: TelegramWallpaper, accountManagerMediaBox: MediaBox) -> [(UIImage?, Bool)?] {
        var values: [(UIImage?, Bool)?] = []
        let disposable = chatControllerBackgroundImageSignal(wallpaper: wallpaper, mediaBox: accountManagerMediaBox, accountMediaBox: self.makeMediaBox()).start(next: { value in
            values.append(value)
        })
        disposable.dispose()
        return values
    }

    // A pending blurred `.image` (a custom wallpaper being uploaded) whose blurred image is still being generated shows a
    // blurred copy of its thumbnail meanwhile, not nothing: the chat behind it would be blank until the blur is ready.
    // The copy is made on the main thread, so it stays small.
    func testBlurredImageSignalShowsSmallBlurredThumbnailWhileBlurredImageIsGenerated() {
        let accountManagerMediaBox = self.makeMediaBox()
        let wallpaper = self.pendingImageWallpaper(thumbnailId: 1008, resourceId: 1009, in: accountManagerMediaBox)

        let values = self.immediateSignalValues(wallpaper, accountManagerMediaBox: accountManagerMediaBox)

        XCTAssertEqual(values.count, 1)
        XCTAssertEqual(values.first??.1, false)
        guard let placeholder = values.first??.0 else {
            XCTFail("no placeholder")
            return
        }
        XCTAssertLessThanOrEqual(max(placeholder.size.width, placeholder.size.height) * placeholder.scale, 240.0)
    }

    // The stand-in is never cached as the wallpaper's image: a later load would take it for the final one.
    func testBlurredImageSignalDoesNotCacheThumbnailStandIn() {
        let accountManagerMediaBox = self.makeMediaBox()
        let wallpaper = self.pendingImageWallpaper(thumbnailId: 1010, resourceId: 1011, in: accountManagerMediaBox)

        let _ = self.immediateSignalValues(wallpaper, accountManagerMediaBox: accountManagerMediaBox)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        let values = self.immediateSignalValues(wallpaper, accountManagerMediaBox: accountManagerMediaBox)

        XCTAssertEqual(values.first??.1, false)
    }

    // Without a smaller representation there is nothing to stand in: nil, and the chat keeps what it shows.
    func testBlurredImageSignalWithSingleRepresentationEmitsNothingWhileBlurredImageIsGenerated() {
        let accountManagerMediaBox = self.makeMediaBox()
        let wallpaper = self.pendingImageWallpaper(thumbnailId: nil, resourceId: 1012, in: accountManagerMediaBox)

        let values = self.immediateSignalValues(wallpaper, accountManagerMediaBox: accountManagerMediaBox)

        XCTAssertEqual(values.count, 1)
        XCTAssertNil(values.first ?? nil)
    }

    func testUnblurredFileResolvesToOriginalWithoutFallback() {
        let resource = LocalFileMediaResource(fileId: 1005)
        self.storeOriginal(resource)

        XCTAssertNotNil(self.image(self.fileWallpaper(resource: resource, blur: false), allowsUnblurredFallback: false))
    }
}
