import Foundation
import XCTest
@testable import ChatMediaSend

// A GIF or a Live Photo's paired video sent from Photos is converted to an .mp4 under the legacy documents folder, and
// nothing deleted it: the folder is outside the media box, so Storage Usage neither counted nor cleared it. Files
// untouched for a day are removed; a newer one may still back a pending or failed send, which reads it by path.
final class ChatMediaSendConvertedMediaCleanupTests: XCTestCase {
    private var basePath: String!

    override func setUp() {
        super.setUp()
        self.basePath = NSTemporaryDirectory() + "ChatMediaSendConvertedMediaCleanupTests-\(UInt64.random(in: 0 ... UInt64.max))"
        try? FileManager.default.createDirectory(atPath: self.basePath, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: self.basePath)
        super.tearDown()
    }

    private func write(_ relativePath: String, size: Int, age: TimeInterval, now: Date) {
        let path = self.basePath + "/" + relativePath
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: path, contents: Data(count: size))
        try? FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-age)], ofItemAtPath: path)
    }

    private func exists(_ relativePath: String) -> Bool {
        return FileManager.default.fileExists(atPath: self.basePath + "/" + relativePath)
    }

    func testRemovesConvertedFilesOlderThanADay() {
        let now = Date()
        let day: TimeInterval = 24 * 60 * 60
        self.write("convertedGifs/old.mp4", size: 1000, age: 2 * day, now: now)
        self.write("convertedGifs/new.mp4", size: 10, age: 60, now: now)
        self.write("convertedLivePhotos/old.mp4", size: 2000, age: day + 60, now: now)
        self.write("convertedLivePhotos/old.mp4.123.part", size: 300, age: 3 * day, now: now)
        self.write("convertedLivePhotos/new.mp4", size: 10, age: day - 60, now: now)
        self.write("photoeditorresults/old.jpg", size: 10, age: 5 * day, now: now)

        let removed = chatMediaSendRemoveStaleConvertedMedia(basePath: self.basePath, now: now)

        XCTAssertEqual(removed, 3300)
        XCTAssertFalse(self.exists("convertedGifs/old.mp4"))
        XCTAssertFalse(self.exists("convertedLivePhotos/old.mp4"))
        XCTAssertFalse(self.exists("convertedLivePhotos/old.mp4.123.part"))
        XCTAssertTrue(self.exists("convertedGifs/new.mp4"))
        XCTAssertTrue(self.exists("convertedLivePhotos/new.mp4"))
        XCTAssertTrue(self.exists("photoeditorresults/old.jpg"))
    }

    func testWithoutTheFoldersRemovesNothing() {
        XCTAssertEqual(chatMediaSendRemoveStaleConvertedMedia(basePath: self.basePath, now: Date()), 0)
        XCTAssertEqual(chatMediaSendRemoveStaleConvertedMedia(basePath: "", now: Date()), 0)
    }
}
