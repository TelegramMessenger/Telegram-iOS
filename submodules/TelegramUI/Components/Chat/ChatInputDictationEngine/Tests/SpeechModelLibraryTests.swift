import Foundation
import XCTest
@testable import ChatInputDictationEngine

/// A fetcher the test drives: it records each fetch and answers when told to.
private final class FakeFetcher: SpeechModelFetching {
    final class Call {
        let record: SpeechModelRecord
        let progress: (Double) -> Void
        let completion: (URL?) -> Void
        var cancelled = false

        init(record: SpeechModelRecord, progress: @escaping (Double) -> Void, completion: @escaping (URL?) -> Void) {
            self.record = record
            self.progress = progress
            self.completion = completion
        }
    }

    private let lock = NSLock()
    private var calls: [Call] = []
    private var discarded: [Int64] = []
    let folder = GzipTestHelper.temporaryFolder()

    func fetch(_ record: SpeechModelRecord, progress: @escaping (Double) -> Void, completion: @escaping (URL?) -> Void) -> () -> Void {
        let call = Call(record: record, progress: progress, completion: completion)
        self.lock.lock()
        self.calls.append(call)
        self.lock.unlock()
        return { [weak self] in
            self?.lock.lock()
            call.cancelled = true
            self?.lock.unlock()
        }
    }

    func discardFetched(_ record: SpeechModelRecord) {
        self.lock.lock()
        self.discarded.append(record.documentId)
        self.lock.unlock()
    }

    var callCount: Int {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.calls.count
    }

    var discardedIds: [Int64] {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.discarded
    }

    func call(_ documentId: Int64, file: StaticString = #filePath, line: UInt = #line) -> Call {
        let found = waitFor(file: file, line: line) {
            self.lock.lock()
            defer { self.lock.unlock() }
            return self.calls.contains(where: { $0.record.documentId == documentId })
        }
        self.lock.lock()
        defer { self.lock.unlock() }
        precondition(found)
        return self.calls.last(where: { $0.record.documentId == documentId })!
    }

    /// Delivers `content` gzipped (or `gzipped` as it is) as the fetched file.
    func finish(_ documentId: Int64, content: Data? = nil, gzipped: Data? = nil) {
        let call = self.call(documentId)
        let url = self.folder.appendingPathComponent("\(documentId)-\(UUID().uuidString).gz")
        try! (gzipped ?? GzipTestHelper.gzip(content ?? Data())).write(to: url)
        call.progress(1.0)
        call.completion(url)
    }

    func fail(_ documentId: Int64) {
        self.call(documentId).completion(nil)
    }
}

/// Polls `condition` for up to `timeout` seconds.
@discardableResult
private func waitFor(timeout: Double = 5.0, file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() {
            return true
        }
        Thread.sleep(forTimeInterval: 0.01)
    }
    XCTFail("timed out", file: file, line: line)
    return false
}

final class SpeechModelLibraryTests: XCTestCase {
    private var folder: URL!
    private let callbackQueue = DispatchQueue(label: "SpeechModelLibraryTests.callbacks")
    private let lock = NSLock()
    private var progressValues: [Double] = []
    private var completions: [Bool] = []

    override func setUp() {
        super.setUp()
        self.folder = GzipTestHelper.temporaryFolder().appendingPathComponent("SpeechModels")
        self.progressValues = []
        self.completions = []
    }

    private func record(_ id: Int64, _ languages: [String], size: Int64 = 1000, fileName: String? = nil) -> SpeechModelRecord {
        return SpeechModelRecord(documentId: id, languages: languages, version: 1, size: size, fileName: fileName ?? "\(languages.joined(separator: "-")).tzf.gz")
    }

    /// `stallTimeout`: long enough for a test that answers at its own pace; the stall test passes 0.3 s.
    private func library(_ fetcher: FakeFetcher?, stallTimeout: Double = 2.0) -> SpeechModelLibrary {
        let library = SpeechModelLibrary(folder: self.folder, stallTimeout: stallTimeout, callbackQueue: self.callbackQueue, log: { line in
            print("LIBRARY \(line)")
        })
        library.fetcher = fetcher
        return library
    }

    private func ensure(_ library: SpeechModelLibrary, _ records: [SpeechModelRecord]) -> SpeechModelRequest {
        return library.ensure(records, progress: { [weak self] value in
            self?.lock.lock()
            self?.progressValues.append(value)
            self?.lock.unlock()
        }, completion: { [weak self] success in
            self?.lock.lock()
            self?.completions.append(success)
            self?.lock.unlock()
        })
    }

    private var currentCompletions: [Bool] {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.completions
    }

    private var currentProgress: [Double] {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.progressValues
    }

    private func files() -> [String] {
        return ((try? FileManager.default.contentsOfDirectory(atPath: self.folder.path)) ?? []).sorted()
    }

    func testEnsureDownloadsUnzipsAndReportsProgress() throws {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher)
        let small = self.record(1, ["tinylid"], size: 1_000_000, fileName: "tinylid.bin.gz")
        let large = self.record(2, ["silero-vad"], size: 3_000_000, fileName: "silero_vad.onnx.gz")
        // Gzipped before the downloads start: compressing 3 MiB takes a while.
        let smallContent = GzipTestHelper.noiseBytes(count: 1024 * 1024)
        let largeContent = GzipTestHelper.noiseBytes(count: 3 * 1024 * 1024)
        let smallGzipped = GzipTestHelper.gzip(smallContent)
        let largeGzipped = GzipTestHelper.gzip(largeContent)
        let request = self.ensure(library, [small, large])
        fetcher.call(1).progress(0.5)
        waitFor { self.currentProgress.last.map { abs($0 - 0.125) < 0.001 } ?? false }
        fetcher.finish(1, gzipped: smallGzipped)
        waitFor { self.currentProgress.last.map { abs($0 - 0.25) < 0.001 } ?? false }
        fetcher.finish(2, gzipped: largeGzipped)
        waitFor { self.currentCompletions == [true] }
        XCTAssertEqual(self.currentProgress.last ?? 0.0, 1.0, accuracy: 0.001)
        XCTAssertEqual(self.currentProgress, self.currentProgress.sorted())
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(library.localURL(for: small))), smallContent)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(library.localURL(for: large))), largeContent)
        XCTAssertTrue(library.isDownloaded(small))
        XCTAssertEqual(Set(fetcher.discardedIds), [1, 2])
        withExtendedLifetime(request) {
        }
    }

    func testAPresentRecordIsNotFetched() {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher)
        let lid = self.record(1, ["tinylid"], fileName: "tinylid.bin.gz")
        let first = self.ensure(library, [lid])
        fetcher.finish(1, content: Data("model".utf8))
        waitFor { self.currentCompletions == [true] }
        let second = self.ensure(library, [lid])
        waitFor { self.currentCompletions == [true, true] }
        XCTAssertEqual(fetcher.callCount, 1)
        withExtendedLifetime((first, second)) {
        }
    }

    /// Dictation is offered whatever the keyboards once a language model is on the device (the user, 2026-11-26): the
    /// composer asks on every layout, so the answer is cached, and tinylid or the VAD alone isn't one.
    func testHasDownloadedPackFollowsTheLanguageModels() {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher)
        let tinylid = self.record(1, ["tinylid"], fileName: "tinylid.bin.gz")
        let pack = self.record(2, ["en", "ru"])
        _ = library.catalog
        XCTAssertFalse(library.hasDownloadedPack)
        let first = self.ensure(library, [tinylid])
        fetcher.finish(1, gzipped: GzipTestHelper.gzip(GzipTestHelper.noiseBytes(count: 1000)))
        waitFor { self.currentCompletions == [true] }
        XCTAssertFalse(library.hasDownloadedPack)
        let second = self.ensure(library, [pack])
        fetcher.finish(2, gzipped: GzipTestHelper.gzip(GzipTestHelper.noiseBytes(count: 1000)))
        waitFor { self.currentCompletions == [true, true] }
        XCTAssertTrue(library.hasDownloadedPack)
        _ = (first, second)
    }

    func testTwoRequestsShareOneDownload() {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher)
        let pack = self.record(3, ["en", "ru", "uk"])
        var firstCompletions: [Bool] = []
        let first = library.ensure([pack], progress: { _ in }, completion: { firstCompletions.append($0) })
        let second = self.ensure(library, [pack])
        let call = fetcher.call(3)
        first.cancel()
        // The other request still waits: the fetch goes on.
        Thread.sleep(forTimeInterval: 0.05)
        XCTAssertFalse(call.cancelled)
        fetcher.finish(3, content: Data("pack".utf8))
        waitFor { self.currentCompletions == [true] }
        XCTAssertEqual(fetcher.callCount, 1)
        self.callbackQueue.sync {
        }
        XCTAssertEqual(firstCompletions, [])
        withExtendedLifetime(second) {
        }
    }

    func testCancelStopsAnUnsharedDownload() {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher)
        let pack = self.record(3, ["en", "ru", "uk"])
        let request = self.ensure(library, [pack])
        let call = fetcher.call(3)
        request.cancel()
        waitFor { call.cancelled }
        // A late answer changes nothing.
        call.completion(nil)
        Thread.sleep(forTimeInterval: 0.05)
        self.callbackQueue.sync {
        }
        XCTAssertEqual(self.currentCompletions, [])
        XCTAssertFalse(library.isDownloaded(pack))
    }

    func testReleaseLetsTheDownloadFinish() {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher)
        let pack = self.record(3, ["en", "ru", "uk"])
        let request = self.ensure(library, [pack])
        let call = fetcher.call(3)
        request.release()
        XCTAssertFalse(call.cancelled)
        fetcher.finish(3, content: Data("pack".utf8))
        waitFor { library.isDownloaded(pack) }
        self.callbackQueue.sync {
        }
        XCTAssertEqual(self.currentCompletions, [])
    }

    func testAStallFails() {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher, stallTimeout: 0.3)
        let pack = self.record(3, ["en", "ru", "uk"])
        let request = self.ensure(library, [pack])
        let call = fetcher.call(3)
        call.progress(0.1)
        // Then nothing for longer than the stall timeout (0.3 s).
        waitFor { self.currentCompletions == [false] }
        XCTAssertTrue(call.cancelled)
        withExtendedLifetime(request) {
        }
    }

    func testABadGzipFailsAndLeavesNothing() {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher)
        let pack = self.record(3, ["en", "ru", "uk"])
        let request = self.ensure(library, [pack])
        var gzipped = GzipTestHelper.gzip(GzipTestHelper.noiseBytes(count: 100_000))
        gzipped[gzipped.count - 8] ^= 0xff
        fetcher.finish(3, gzipped: gzipped)
        waitFor { self.currentCompletions == [false] }
        XCTAssertFalse(library.isDownloaded(pack))
        XCTAssertNil(library.localURL(for: pack))
        XCTAssertTrue(self.files().allSatisfy { $0 == "manifest.json" }, "\(self.files())")
        withExtendedLifetime(request) {
        }
    }

    func testAPartialFileIsIgnoredAfterRelaunch() throws {
        try FileManager.default.createDirectory(at: self.folder, withIntermediateDirectories: true)
        // The app was killed mid-unzip, and before it, a file landed but its manifest entry never did.
        try Data("half".utf8).write(to: self.folder.appendingPathComponent("1-tinylid.bin.partial"))
        try Data("orphan".utf8).write(to: self.folder.appendingPathComponent("2-silero_vad.onnx"))
        let library = self.library(FakeFetcher())
        let lid = self.record(1, ["tinylid"], fileName: "tinylid.bin.gz")
        let vad = self.record(2, ["silero-vad"], fileName: "silero_vad.onnx.gz")
        XCTAssertFalse(library.isDownloaded(lid))
        XCTAssertFalse(library.isDownloaded(vad))
        XCTAssertTrue(self.files().allSatisfy { $0 == "manifest.json" }, "\(self.files())")
    }

    func testAnOlderFileServesItsLineWhileTheNewOneDownloads() throws {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher)
        let old = self.record(3, ["en", "ru", "uk"])
        let first = self.ensure(library, [old])
        fetcher.finish(3, content: Data("old".utf8))
        waitFor { self.currentCompletions == [true] }
        let oldURL = try XCTUnwrap(library.localURL(for: old))

        // The server now lists another document for the line.
        let new = self.record(4, ["en", "ru", "uk"])
        library.update(records: [new])
        XCTAssertEqual(library.localURL(for: new), oldURL)
        let second = self.ensure(library, [new])
        // Served by the old file: nothing to wait for.
        waitFor { self.currentCompletions == [true, true] }
        // The new one downloads in the background, then replaces the old.
        fetcher.finish(4, content: Data("new".utf8))
        waitFor { library.isDownloaded(new) }
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(library.localURL(for: new))), Data("new".utf8))
        waitFor { !FileManager.default.fileExists(atPath: oldURL.path) }
        XCTAssertFalse(library.isDownloaded(old))
        withExtendedLifetime((first, second)) {
        }
    }

    /// The guide: a file the library can't load counts as missing. It is removed and downloaded again at the next use,
    /// two bad copies a launch at most.
    func testAFileThatDoesNotLoadIsMissing() throws {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher)
        let fa = self.record(5, ["fa"], fileName: "en-fa.tzf.gz")
        library.update(records: [fa])
        let first = self.ensure(library, [fa])
        fetcher.finish(5, content: Data("not a model".utf8))
        waitFor { self.currentCompletions == [true] }
        let url = try XCTUnwrap(library.localURL(for: fa))
        library.fileDidNotLoad(at: url)
        XCTAssertFalse(library.isDownloaded(fa))
        XCTAssertFalse(library.hasGivenUp(on: fa))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertNotNil(library.catalog.pack(for: "fa"))
        XCTAssertEqual(fetcher.discardedIds.filter { $0 == 5 }.count, 2)
        // Missing: the next use downloads it again.
        let second = self.ensure(library, [fa])
        waitFor { fetcher.callCount == 2 }
        fetcher.finish(5, content: Data("still not a model".utf8))
        waitFor { self.currentCompletions == [true, true] }
        library.fileDidNotLoad(at: try XCTUnwrap(library.localURL(for: fa)))
        // Twice bad: not again this launch (Speech to Text's row then unchecks on tap: `SpeechModelRowTap`).
        XCTAssertTrue(library.hasGivenUp(on: fa))
        let third = self.ensure(library, [fa])
        waitFor { self.currentCompletions == [true, true, false] }
        XCTAssertEqual(fetcher.callCount, 2)
        // Delete All Models starts over.
        library.deleteAll()
        XCTAssertFalse(library.hasGivenUp(on: fa))
        withExtendedLifetime((first, second, third)) {
        }
    }

    /// The guide: a file that isn't gzipped is stored as it came.
    func testARawFileIsStoredAsItCame() throws {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher)
        let lid = self.record(1, ["tinylid"], fileName: "tinylid.bin.gz")
        let request = self.ensure(library, [lid])
        let raw = Data("raw model bytes".utf8)
        fetcher.finish(1, gzipped: raw)
        waitFor { self.currentCompletions == [true] }
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(library.localURL(for: lid))), raw)
        XCTAssertEqual(library.downloadedSize, Int64(raw.count))
        withExtendedLifetime(request) {
        }
    }

    /// The guide: a newer document for a line downloads in the background only when allowed (Wi-Fi with auto-download
    /// on); the older file serves meanwhile.
    func testUpdatesWaitForPermission() throws {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher)
        var allowed = false
        let allowedLock = NSLock()
        library.allowsUpdates = {
            allowedLock.lock()
            defer { allowedLock.unlock() }
            return allowed
        }
        let old = self.record(3, ["en", "ru", "uk"])
        let first = self.ensure(library, [old])
        fetcher.finish(3, content: Data("old".utf8))
        waitFor { self.currentCompletions == [true] }
        let oldURL = try XCTUnwrap(library.localURL(for: old))
        let new = self.record(4, ["en", "ru", "uk"])
        library.update(records: [new])
        let second = self.ensure(library, [new])
        waitFor { self.currentCompletions == [true, true] }
        library.downloadUpdates()
        Thread.sleep(forTimeInterval: 0.05)
        XCTAssertEqual(fetcher.callCount, 1)
        allowedLock.lock()
        allowed = true
        allowedLock.unlock()
        library.downloadUpdates()
        waitFor { fetcher.callCount == 2 }
        fetcher.finish(4, content: Data("new".utf8))
        waitFor { library.isDownloaded(new) }
        waitFor { !FileManager.default.fileExists(atPath: oldURL.path) }
        withExtendedLifetime((first, second)) {
        }
    }

    /// The store reports the file that didn't load: the record it belongs to is dropped, which may be an older one
    /// serving its line while the new one waits to download.
    func testRefusingAFileDropsTheRecordItBelongsTo() throws {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher)
        let old = self.record(3, ["en", "ru", "uk"])
        let request = self.ensure(library, [old])
        fetcher.finish(3, content: Data("broken".utf8))
        waitFor { self.currentCompletions == [true] }
        let new = self.record(4, ["en", "ru", "uk"])
        library.update(records: [new])
        let url = try XCTUnwrap(library.localURL(for: new))
        library.fileDidNotLoad(at: url)
        XCTAssertNil(library.localURL(for: new))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        // The new record is still offered, and downloads.
        XCTAssertEqual(library.catalog.packs.map(\.documentId), [4])
        withExtendedLifetime(request) {
        }
    }

    /// The server lists another document for a line: the older file keeps serving until the new one is in, prune or
    /// not (final review, Important #1).
    func testPruneKeepsAnOlderFileWhoseLineIsStillListed() throws {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher)
        let old = self.record(3, ["en", "ru", "uk"])
        let request = self.ensure(library, [old])
        fetcher.finish(3, content: Data("old".utf8))
        waitFor { self.currentCompletions == [true] }
        let new = self.record(4, ["en", "ru", "uk"])
        library.update(records: [new])
        library.prune(keeping: [4], lines: [new.line])
        XCTAssertNotNil(library.localURL(for: new))
        // `lines` (every account's lists, a second subscription that can lag) lacking the line keeps it all the same:
        // this account's list names it (the re-review of 21de266078).
        library.prune(keeping: [4], lines: ["fa"])
        XCTAssertNotNil(library.localURL(for: new))
        // A line no list has any more: the file stays, usable as an unlisted model (the guide of 2026-11-24, §3.3; until
        // then it went).
        let persian = self.record(5, ["fa"], fileName: "en-fa.tzf.gz")
        library.update(records: [persian])
        library.prune(keeping: [5], lines: [persian.line])
        XCTAssertTrue(library.catalog.packs.contains(old))
        withExtendedLifetime(request) {
        }
    }

    /// A download that fails or stalls is reported, so the app can ask for the list again: an expired file reference
    /// then works on the next try (final review, Important #3).
    func testAFailedOrStalledDownloadIsReported() {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher, stallTimeout: 0.3)
        let lock = NSLock()
        var reported: [Int64] = []
        library.downloadFailed = { record in
            lock.lock()
            reported.append(record.documentId)
            lock.unlock()
        }
        let failing = self.ensure(library, [self.record(3, ["en", "ru", "uk"])])
        fetcher.fail(3)
        let stalling = self.ensure(library, [self.record(5, ["fa"], fileName: "en-fa.tzf.gz")])
        _ = fetcher.call(5)
        waitFor {
            lock.lock()
            defer { lock.unlock() }
            return Set(reported) == [3, 5]
        }
        withExtendedLifetime((failing, stalling)) {
        }
    }

    /// Before the first unlock after a reboot the app can't read its files: a manifest that is there but unreadable
    /// deletes nothing, and is read once it can be (final review, Minor #6, re-graded).
    func testAnUnreadableManifestDeletesNothing() throws {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher)
        let pack = self.record(3, ["en", "ru", "uk"])
        let request = self.ensure(library, [pack])
        fetcher.finish(3, content: Data("pack".utf8))
        waitFor { self.currentCompletions == [true] }
        let file = try XCTUnwrap(library.localURL(for: pack))
        let manifest = self.folder.appendingPathComponent("manifest.json")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: manifest.path)
        let locked = self.library(fetcher)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertFalse(locked.isDownloaded(pack))
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: manifest.path)
        XCTAssertTrue(locked.isDownloaded(pack))
        withExtendedLifetime(request) {
        }
    }

    /// Callbacks already queued when a request is cancelled or released don't run (deferred minor 1).
    func testCallbacksStopAtCancelAndRelease() {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher)
        for (index, stop) in [{ (request: SpeechModelRequest) in request.cancel() }, { (request: SpeechModelRequest) in request.release() }].enumerated() {
            self.progressValues = []
            let pack = self.record(Int64(10 + index), ["en", "ru", "uk"])
            let request = self.ensure(library, [pack])
            let call = fetcher.call(pack.documentId)
            self.callbackQueue.sync {
            }
            // The callback queue is held while a progress is queued on it, then the request stops.
            let hold = DispatchSemaphore(value: 0)
            self.callbackQueue.async {
                hold.wait()
            }
            call.progress(0.5)
            _ = library.isDownloaded(pack)
            stop(request)
            hold.signal()
            self.callbackQueue.sync {
            }
            XCTAssertEqual(self.currentProgress, [0.0], "stop \(index)")
        }
    }

    /// The fetcher that downloaded a file is the one told it can drop its copy, also after an account switch
    /// (deferred minor 2).
    func testTheDownloadingFetcherDiscards() {
        let first = FakeFetcher()
        let library = self.library(first)
        let pack = self.record(3, ["en", "ru", "uk"])
        let request = self.ensure(library, [pack])
        _ = first.call(3)
        let second = FakeFetcher()
        library.fetcher = second
        first.finish(3, content: Data("pack".utf8))
        waitFor { library.isDownloaded(pack) }
        waitFor { first.discardedIds == [3] }
        XCTAssertEqual(second.discardedIds, [])
        withExtendedLifetime(request) {
        }
    }

    /// A fetched file that fails the check leaves the media cache, so the next try downloads it again instead of
    /// unzipping the same bad copy (deferred minor 3).
    func testABadGzipIsDropped() {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher)
        let pack = self.record(3, ["en", "ru", "uk"])
        let request = self.ensure(library, [pack])
        var gzipped = GzipTestHelper.gzip(GzipTestHelper.noiseBytes(count: 10_000))
        gzipped[gzipped.count - 8] ^= 0xff
        fetcher.finish(3, gzipped: gzipped)
        waitFor { self.currentCompletions == [false] }
        waitFor { fetcher.discardedIds == [3] }
        withExtendedLifetime(request) {
        }
    }

    /// A file that comes bad twice isn't downloaded again until the next launch, so a broken upload doesn't cost a full
    /// download at every use. Delete Downloaded clears the count.
    func testABadFileIsNotDownloadedAgainThisLaunch() {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher)
        let pack = self.record(3, ["en", "ru", "uk"])
        var gzipped = GzipTestHelper.gzip(GzipTestHelper.noiseBytes(count: 10_000))
        gzipped[gzipped.count - 8] ^= 0xff
        var requests: [SpeechModelRequest] = []
        for attempt in 1 ... 2 {
            requests.append(self.ensure(library, [pack]))
            fetcher.finish(3, gzipped: gzipped)
            waitFor { self.currentCompletions.count == attempt }
        }
        XCTAssertEqual(fetcher.callCount, 2)
        requests.append(self.ensure(library, [pack]))
        waitFor { self.currentCompletions.count == 3 }
        XCTAssertEqual(self.currentCompletions, [false, false, false])
        XCTAssertEqual(fetcher.callCount, 2)
        library.deleteAll()
        requests.append(self.ensure(library, [pack]))
        waitFor { fetcher.callCount == 3 }
        withExtendedLifetime(requests) {
        }
    }

    /// The server's file name is a name, never a path (deferred minor 7).
    func testAFileNameCantLeaveTheFolder() throws {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher)
        let pack = self.record(3, ["en", "ru", "uk"], fileName: "../../escape/en-ru-uk.tzf.gz")
        let request = self.ensure(library, [pack])
        fetcher.finish(3, content: Data("pack".utf8))
        waitFor { self.currentCompletions == [true] }
        let url = try XCTUnwrap(library.localURL(for: pack))
        XCTAssertEqual(url.deletingLastPathComponent().standardizedFileURL.path, self.folder.standardizedFileURL.path)
        XCTAssertEqual(url.lastPathComponent, "3-en-ru-uk.tzf")
        withExtendedLifetime(request) {
        }
    }

    func testPruneKeepsWhatAnyListNamesAndNeverRunsOnEmpty() {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher)
        let lid = self.record(1, ["tinylid"], fileName: "tinylid.bin.gz")
        let pack = self.record(3, ["en", "ru", "uk"])
        let request = self.ensure(library, [lid, pack])
        fetcher.finish(1, content: Data("lid".utf8))
        fetcher.finish(3, content: Data("pack".utf8))
        waitFor { self.currentCompletions == [true] }
        library.prune(keeping: [])
        XCTAssertTrue(library.isDownloaded(lid))
        XCTAssertTrue(library.isDownloaded(pack))
        library.prune(keeping: [1])
        XCTAssertTrue(library.isDownloaded(lid))
        // A downloaded model no list names stays usable (the guide of 2026-11-24, §3.3; until then it was pruned).
        XCTAssertTrue(library.isDownloaded(pack))
        XCTAssertEqual(library.catalog.packs.map(\.documentId), [3])
        XCTAssertEqual(self.files(), ["1-tinylid.bin", "3-en-ru-uk.tzf", "manifest.json"])
        withExtendedLifetime(request) {
        }
    }

    /// A model the list drops stays usable and is kept (§3.3); a superseded one goes (the old `id` once `id-ms` is
    /// listed: kept, it was never used nor updated, and counted in the size until Delete All; the review of phase 1).
    func testPruneKeepsAnUnlistedModelAndDropsASupersededOne() {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher, stallTimeout: 60.0)
        let khmer = self.record(7, ["km"], fileName: "en-km.tzf.gz")
        let indonesian = self.record(20, ["id"], fileName: "id.tzf.gz")
        let request = self.ensure(library, [khmer, indonesian])
        fetcher.finish(7, content: Data("km".utf8))
        fetcher.finish(20, content: Data("id".utf8))
        waitFor { self.currentCompletions == [true] }
        let enRuUk = self.record(3, ["en", "ru", "uk"])
        let indonesianMalay = self.record(21, ["id", "ms"], fileName: "id-ms.tzf.gz")
        library.update(records: [enRuUk, indonesian, indonesianMalay])
        XCTAssertEqual(library.catalog.packs.map(\.documentId), [3, 21, 7])
        library.prune(keeping: [3, 20, 21], lines: [enRuUk.line, indonesian.line, indonesianMalay.line])
        XCTAssertTrue(library.isDownloaded(khmer))
        XCTAssertFalse(library.isDownloaded(indonesian))
        withExtendedLifetime(request) {
        }
    }

    /// tinylid updates on any network (the guide's §2.3: an old file doesn't know the newer languages), where a pack's
    /// update waits for `allowsUpdates` (Wi-Fi with auto-download on).
    func testTinyLIDUpdatesOnAnyNetwork() {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher, stallTimeout: 60.0)
        library.allowsUpdates = { false }
        let oldLid = self.record(1, ["tinylid"], fileName: "tinylid.bin.gz")
        let oldPack = self.record(3, ["en", "ru", "uk"])
        let request = self.ensure(library, [oldLid, oldPack])
        fetcher.finish(1, content: Data("lid v12".utf8))
        fetcher.finish(3, content: Data("pack".utf8))
        waitFor { self.currentCompletions == [true] }
        let newLid = self.record(2, ["tinylid"], fileName: "tinylid.bin.gz")
        let newPack = self.record(4, ["en", "ru", "uk"])
        library.update(records: [newLid, newPack])
        library.downloadUpdates()
        waitFor { fetcher.callCount == 3 }
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual(fetcher.callCount, 3)
        fetcher.finish(2, content: Data("lid v5".utf8))
        waitFor { library.isDownloaded(newLid) }
        XCTAssertFalse(library.isDownloaded(newPack))
        withExtendedLifetime(request) {
        }
    }

    /// A stalled download is given up after 2 minutes without progress (the guide's §2.3; was 20 s).
    func testTheDefaultStallIsTwoMinutes() {
        XCTAssertEqual(SpeechModelLibrary.defaultStallTimeout, 120.0)
    }

    /// With two tinylid records listed and the newest in, updates fetch nothing (no swap; the review of phase 2).
    func testUpdatesDontSwapTwoLanguageIdentifiers() {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher, stallTimeout: 60.0)
        let old = SpeechModelRecord(documentId: 70, languages: ["tinylid"], version: 1, size: 1000, fileName: "tinylid.bin.gz")
        let new = SpeechModelRecord(documentId: 71, languages: ["tinylid"], version: 5, size: 1000, fileName: "tinylid.bin.gz")
        library.update(records: [old, new])
        let request = self.ensure(library, [new])
        fetcher.finish(71, content: Data("v5".utf8))
        waitFor { library.isDownloaded(new) }
        library.downloadUpdates()
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual(fetcher.callCount, 1)
        withExtendedLifetime(request) {
        }
    }

    /// A background update that keeps failing isn't started again this launch after two failures (the review of
    /// phase 2: tinylid's, on any network, looped: failure, list refresh, update).
    func testAFailingBackgroundUpdateStopsAfterTwoTries() {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher, stallTimeout: 60.0)
        let old = self.record(1, ["tinylid"], fileName: "tinylid.bin.gz")
        let request = self.ensure(library, [old])
        fetcher.finish(1, content: Data("v12".utf8))
        waitFor { self.currentCompletions == [true] }
        let new = self.record(2, ["tinylid"], fileName: "tinylid.bin.gz")
        library.update(records: [new])
        for attempt in 0 ..< 3 {
            library.downloadUpdates()
            Thread.sleep(forTimeInterval: 0.1)
            if attempt < 2 {
                waitFor { fetcher.callCount == 2 + attempt }
                fetcher.fail(2)
                Thread.sleep(forTimeInterval: 0.1)
            }
        }
        XCTAssertEqual(fetcher.callCount, 3)
        withExtendedLifetime(request) {
        }
    }

    /// The files changed (a download landed, a prune, Delete All): `filesChanged` says so, on the callback queue, so the
    /// speech settings redraw (the review of phase 2, finding 3: a background update that landed left "Update" shown).
    func testFilesChangedIsReported() {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher, stallTimeout: 60.0)
        let lock = NSLock()
        var changes = 0
        library.filesChanged = {
            lock.lock()
            changes += 1
            lock.unlock()
        }
        let pack = self.record(3, ["en", "ru", "uk"])
        let request = self.ensure(library, [pack])
        fetcher.finish(3, content: Data("pack".utf8))
        waitFor {
            lock.lock()
            defer { lock.unlock() }
            return changes >= 1
        }
        withExtendedLifetime(request) {
        }
    }

    /// A manifest entry whose file is gone is no unlisted pack, from the first read on (the review of phase 2, finding 6:
    /// the catalog was cached before the entry was dropped).
    func testAMissingFileIsNoPackAfterRelaunch() throws {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher, stallTimeout: 60.0)
        let pack = self.record(3, ["en", "ru", "uk"])
        let request = self.ensure(library, [pack])
        fetcher.finish(3, content: Data("pack".utf8))
        waitFor { library.isDownloaded(pack) }
        let url = try XCTUnwrap(library.localURL(for: pack))
        try FileManager.default.removeItem(at: url)
        let relaunched = self.library(nil)
        XCTAssertEqual(relaunched.catalog.packs, [])
        withExtendedLifetime(request) {
        }
    }

    /// A file serving a listed line is kept whatever `lines` says (the re-review of 21de266078: the lines of every
    /// account's list came from a second subscription, which can lag; a withdrawn Uzbek v3 serving the listed v2 was
    /// pruned when they did).
    func testPruneKeepsAFileServingAListedLine() {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher, stallTimeout: 60.0)
        let uzbekV3 = SpeechModelRecord(documentId: 51, languages: ["uz-cyrl", "uz-latin-russian", "uz-latn"], version: 3, size: 1000, fileName: "uz-v3.tzf.gz")
        let request = self.ensure(library, [uzbekV3])
        fetcher.finish(51, content: Data("v3".utf8))
        waitFor { library.isDownloaded(uzbekV3) }
        let uzbekV2 = SpeechModelRecord(documentId: 50, languages: ["uz"], version: 2, size: 1000, fileName: "uz.tzf.gz")
        library.update(records: [uzbekV2])
        library.prune(keeping: [50], lines: [])
        XCTAssertNotNil(library.localURL(for: uzbekV2))
        withExtendedLifetime(request) {
        }
    }

    /// A failed background update counts no more once its file is in, nor after Delete All (the re-review of
    /// 21de266078: two flaky failures parked an update for the whole launch).
    func testAFailedUpdatesCountResetsWhenTheFileIsIn() {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher, stallTimeout: 60.0)
        let old = self.record(1, ["tinylid"], fileName: "tinylid.bin.gz")
        let first = self.ensure(library, [old])
        fetcher.finish(1, content: Data("v12".utf8))
        waitFor { self.currentCompletions == [true] }
        let new = self.record(2, ["tinylid"], fileName: "tinylid.bin.gz")
        library.update(records: [new])
        for attempt in 0 ..< 2 {
            library.downloadUpdates()
            waitFor { fetcher.callCount == 2 + attempt }
            fetcher.fail(2)
            Thread.sleep(forTimeInterval: 0.1)
        }
        // Parked now: no third try.
        library.downloadUpdates()
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual(fetcher.callCount, 3)
        library.deleteAll()
        let second = self.ensure(library, [old])
        waitFor { fetcher.callCount == 4 }
        fetcher.finish(1, content: Data("v12".utf8))
        waitFor { library.isDownloaded(old) }
        // After Delete All the update tries again.
        library.downloadUpdates()
        waitFor { fetcher.callCount == 5 }
        withExtendedLifetime((first, second)) {
        }
    }

    func testTheManifestSurvivesANewLibrary() {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher)
        let pack = self.record(3, ["en", "ru", "uk"])
        let request = self.ensure(library, [pack])
        fetcher.finish(3, content: Data("pack".utf8))
        waitFor { self.currentCompletions == [true] }
        let relaunched = self.library(nil)
        XCTAssertTrue(relaunched.isDownloaded(pack))
        XCTAssertEqual(relaunched.localURL(for: pack), library.localURL(for: pack))
        withExtendedLifetime(request) {
        }
    }

    func testWithoutAFetcherAMissingRecordFails() {
        let library = self.library(nil)
        let request = self.ensure(library, [self.record(3, ["en", "ru", "uk"])])
        waitFor { self.currentCompletions == [false] }
        withExtendedLifetime(request) {
        }
    }

    // MARK: - The review of Speech to Text (2026-11-24)
    // A long stall timeout throughout: the 2 s default cancels an unanswered fetch by itself, which passed a pause or a
    // delete that cancelled nothing.

    /// The server lists version 2's Uzbek record beside version 3's (one line). With version 3 in, updates take only
    /// the line's newest: version 2 isn't downloaded as an "update" of it (which then deleted version 3's file, and the
    /// next update fetched version 3 again, 33 MB a swap).
    func testUpdatesTakeOnlyEachLinesNewestRecord() {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher, stallTimeout: 60.0)
        let older = SpeechModelRecord(documentId: 5, languages: ["uz"], version: 2, size: 1000, fileName: "uz.tzf.gz")
        let newer = SpeechModelRecord(documentId: 6, languages: ["uz-cyrl", "uz-latin-russian", "uz-latn"], version: 3, size: 1000, fileName: "uz.tzf.gz")
        library.update(records: [older, newer])
        let request = self.ensure(library, [newer])
        fetcher.finish(6, content: Data("v3".utf8))
        waitFor { library.isDownloaded(newer) }
        library.downloadUpdates()
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual(fetcher.callCount, 1)
        XCTAssertTrue(library.isDownloaded(newer))
        withExtendedLifetime(request) {
        }
    }

    /// Checking a language in Speech to Text is an explicit action: on any network it downloads the line's newest file
    /// even while an older one serves the line, and waits for it (updates alone wait for Wi-Fi).
    func testAnExplicitEnsureDownloadsTheNewestOverAnOlderFile() throws {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher, stallTimeout: 60.0)
        library.allowsUpdates = {
            return false
        }
        let old = self.record(3, ["en", "ru", "uk"])
        let first = self.ensure(library, [old])
        fetcher.finish(3, content: Data("old".utf8))
        waitFor { self.currentCompletions == [true] }
        let new = self.record(4, ["en", "ru", "uk"])
        library.update(records: [new])
        let second = library.ensure([new], updatingOlder: true, progress: { _ in }, completion: { [weak self] success in
            self?.lock.lock()
            self?.completions.append(success)
            self?.lock.unlock()
        })
        let call = fetcher.call(4)
        XCTAssertFalse(call.cancelled)
        Thread.sleep(forTimeInterval: 0.05)
        XCTAssertEqual(self.currentCompletions, [true])
        fetcher.finish(4, content: Data("new".utf8))
        waitFor { self.currentCompletions == [true, true] }
        XCTAssertTrue(library.isDownloaded(new))
        withExtendedLifetime((first, second)) {
        }
    }

    /// A pause stops the download even when an earlier request was released (a Speech to Text screen left while it ran,
    /// so it was kept to finish for next time): before, it ran on, on the person's data plan, while the row said paused.
    func testAPauseStopsADownloadAnEarlierReleaseKept() {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher, stallTimeout: 60.0)
        let pack = self.record(3, ["en", "ru", "uk"])
        let first = self.ensure(library, [pack])
        let call = fetcher.call(3)
        first.release()
        let second = self.ensure(library, [pack])
        second.pause()
        waitFor { call.cancelled }
        XCTAssertEqual(fetcher.callCount, 1)
    }

    /// A pause leaves a download another live request waits for (a dictation) running.
    func testAPauseLeavesADownloadAnotherRequestWaitsFor() {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher, stallTimeout: 60.0)
        let pack = self.record(3, ["en", "ru", "uk"])
        let dictation = self.ensure(library, [pack])
        let call = fetcher.call(3)
        let screen = self.ensure(library, [pack])
        screen.pause()
        Thread.sleep(forTimeInterval: 0.05)
        XCTAssertFalse(call.cancelled)
        fetcher.finish(3, content: Data("pack".utf8))
        waitFor { library.isDownloaded(pack) }
        withExtendedLifetime(dictation) {
        }
    }

    /// Delete All Models stops every download (kept ones too) and fails the requests waiting for them: before, a kept or
    /// background download ran on and put its model back after the delete.
    func testDeleteAllStopsEveryDownload() {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher, stallTimeout: 60.0)
        let kept = self.record(3, ["en", "ru", "uk"])
        let awaited = self.record(4, ["es", "it", "pt"])
        let released = self.ensure(library, [kept])
        let keptCall = fetcher.call(3)
        released.release()
        let waiting = self.ensure(library, [awaited])
        let awaitedCall = fetcher.call(4)
        library.deleteAll()
        waitFor { keptCall.cancelled && awaitedCall.cancelled }
        waitFor { self.currentCompletions == [false] }
        // Late answers put nothing back.
        keptCall.completion(nil)
        Thread.sleep(forTimeInterval: 0.05)
        XCTAssertFalse(library.isDownloaded(kept))
        XCTAssertFalse(library.isDownloaded(awaited))
        withExtendedLifetime(waiting) {
        }
    }

    /// The guide's §3.1: once a file is loaded its own languages win over its record's. The library keeps the codes a
    /// file named when it loaded (`DictationModelStore.loaded` reports them) while that file is on the device, across
    /// launches; none before its first load.
    func testAFilesOwnLanguagesAreKeptWhileTheFileIs() throws {
        let fetcher = FakeFetcher()
        let library = self.library(fetcher)
        let uz = self.record(5, ["uz-Latn", "uz-Cyrl"], fileName: "uz-v3.tzf.gz")
        let request = self.ensure(library, [uz])
        fetcher.finish(5, content: Data("model".utf8))
        waitFor { self.currentCompletions == [true] }
        XCTAssertNil(library.fileLanguages(for: uz))
        let codes = ["en", "uz-Latn", "uz-Latin-Russian", "uz-Cyrl"]
        library.noteLanguages(codes, ofFileAt: try XCTUnwrap(library.localURL(for: uz)))
        XCTAssertEqual(library.fileLanguages(for: uz), codes)
        XCTAssertEqual(self.library(nil).fileLanguages(for: uz), codes)
        // A file the library doesn't hold is no one's.
        library.noteLanguages(["en"], ofFileAt: self.folder.appendingPathComponent("elsewhere.tzf"))
        XCTAssertEqual(library.fileLanguages(for: uz), codes)
        library.deleteAll()
        XCTAssertNil(library.fileLanguages(for: uz))
        XCTAssertNil(self.library(nil).fileLanguages(for: uz))
        withExtendedLifetime(request) {
        }
    }
}
