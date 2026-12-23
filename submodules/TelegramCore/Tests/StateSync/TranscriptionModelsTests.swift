import Foundation
import XCTest
import Postbox
@testable import TelegramCore

/// The stored speech model list (`messages.getTranscriptionModels`, spec 2026-11-16): what is kept after each request,
/// and when the next one is due (the integration guide, spec 2026-11-17).
final class TranscriptionModelsTests: XCTestCase {
    private func file(_ id: Int64, _ name: String) -> TelegramMediaFile {
        let resource = CloudDocumentMediaResource(datacenterId: 5, fileId: id, accessHash: 77, size: 3_859_718, fileReference: Data([1, 2, 3]), fileName: name)
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/gzip", size: 3_859_718, attributes: [.FileName(fileName: name)], alternativeRepresentations: [])
    }

    private func answer() -> [TelegramEngine.Messages.TranscriptionModel] {
        return [
            TelegramEngine.Messages.TranscriptionModel(document: self.file(1, "tinylid.bin.gz"), languages: ["tinylid"], version: 1),
            TelegramEngine.Messages.TranscriptionModel(document: self.file(3, "en-ru-uk.tzf.gz"), languages: ["en", "ru", "uk"], version: 1)
        ]
    }

    private func stored(_ answer: [TelegramEngine.Messages.TranscriptionModel]? = nil, version: Int32 = 1, fetchedAt: Int32 = 1000, appBuild: String = "100") throws -> CachedTranscriptionModels {
        return try XCTUnwrap(nextStoredTranscriptionModels(stored: nil, answer: answer ?? self.answer(), clientVersion: version, now: fetchedAt, appBuild: appBuild))
    }

    func testTheListRoundTrips() throws {
        let list = try self.stored()
        let data = try JSONEncoder().encode(list)
        let decoded = try JSONDecoder().decode(CachedTranscriptionModels.self, from: data)
        XCTAssertEqual(decoded, list)
        XCTAssertEqual(decoded.clientVersion, 1)
        XCTAssertEqual(decoded.fetchedAt, 1000)
        XCTAssertEqual(decoded.appBuild, "100")
        XCTAssertEqual(decoded.models.map(\.languages), [["tinylid"], ["en", "ru", "uk"]])
        XCTAssertEqual(decoded.models.map { $0.file._parse().fileName }, ["tinylid.bin.gz", "en-ru-uk.tzf.gz"])
        XCTAssertEqual(decoded.models.map { $0.file._parse().fileId.id }, [1, 3])
        XCTAssertEqual(decoded.models.first?.file._parse().size, 3_859_718)
    }

    func testAFailedRequestKeepsTheStoredList() throws {
        let stored = try self.stored()
        XCTAssertEqual(nextStoredTranscriptionModels(stored: stored, answer: nil, clientVersion: 1, now: 5000, appBuild: "100"), stored)
        XCTAssertNil(nextStoredTranscriptionModels(stored: nil, answer: nil, clientVersion: 1, now: 5000, appBuild: "100"))
    }

    func testAnEmptyAnswerReplacesIt() throws {
        let stored = try self.stored()
        let empty = try XCTUnwrap(nextStoredTranscriptionModels(stored: stored, answer: [], clientVersion: 1, now: 5000, appBuild: "100"))
        XCTAssertEqual(empty.models, [])
        XCTAssertEqual(empty.fetchedAt, 5000)
    }

    /// A list stored before the schedule existed decodes, due at once (fetched at 0, no build).
    func testOldStoredListDecodes() throws {
        let list = try self.stored()
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: try JSONEncoder().encode(list)) as? [String: Any])
        object.removeValue(forKey: "fetchedAt")
        object.removeValue(forKey: "appBuild")
        let decoded = try JSONDecoder().decode(CachedTranscriptionModels.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(decoded.fetchedAt, 0)
        XCTAssertEqual(decoded.appBuild, "")
        XCTAssertEqual(decoded.models.count, 2)
    }

    // MARK: - The schedule

    private func next(_ stored: CachedTranscriptionModels?, version: Int32 = 1, appBuild: String = "100", lastAttempt: Int32? = nil, failed: Bool = false, requested: Bool = false) -> Int32 {
        return transcriptionModelsNextRequest(stored: stored, version: version, appBuild: appBuild, lastAttempt: lastAttempt, lastAttemptFailed: failed, refreshRequested: requested)
    }

    func testNothingStoredIsDueAtOnce() {
        XCTAssertEqual(self.next(nil), 0)
    }

    func testDailyWithModels() throws {
        XCTAssertEqual(self.next(try self.stored(fetchedAt: 1000)), 87400)
    }

    func testHourlyWhenEmpty() throws {
        XCTAssertEqual(self.next(try self.stored([], fetchedAt: 1000)), 4600)
    }

    func testAppUpdateIsDueAtOnce() throws {
        XCTAssertEqual(self.next(try self.stored(appBuild: "99"), appBuild: "100"), 0)
    }

    func testVersionChangeIsDueAtOnce() throws {
        XCTAssertEqual(self.next(try self.stored(version: 1), version: 2), 0)
    }

    func testFailedAttemptRetriesInAnHour() throws {
        XCTAssertEqual(self.next(nil, lastAttempt: 5000, failed: true), 8600)
        XCTAssertEqual(self.next(try self.stored(fetchedAt: 1000), lastAttempt: 5000, failed: true), 8600)
    }

    /// The method's flood limit is 20 a minute: never more than once a minute, a request from the settings included.
    func testNeverTwiceInAMinute() throws {
        XCTAssertEqual(self.next(try self.stored(fetchedAt: 1000), lastAttempt: 2000, requested: true), 2060)
        XCTAssertEqual(self.next(nil, lastAttempt: 2000), 2060)
    }
}
