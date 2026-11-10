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

    private func jpegData(color: UIColor) -> Data {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 4.0, height: 4.0)).image { context in
            color.setFill()
            context.fill(CGRect(x: 0.0, y: 0.0, width: 4.0, height: 4.0))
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

    func testUnblurredFileResolvesToOriginalWithoutFallback() {
        let resource = LocalFileMediaResource(fileId: 1005)
        self.storeOriginal(resource)

        XCTAssertNotNil(self.image(self.fileWallpaper(resource: resource, blur: false), allowsUnblurredFallback: false))
    }
}
