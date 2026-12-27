import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

final class HistoryImportNetworkContracts: OfflineAccountCase {
    private let partMethod = "upload.saveFilePart"
    private let initMethod = "messages.initHistoryImport"
    private let startMethod = "messages.startHistoryImport"
    private let importMediaMethod = "messages.uploadImportedMedia"
    private let cloudMethod = "messages.uploadMedia"
    private let flagTrue = wireWords(0x997275b5)
    private let flagFalse = wireWords(0xbc799737)
    private let sample = Data([0x61, 0x62, 0x63])

    func testImportHeaderClassifiesFlagsPreservesTitleAndMapsErrors() throws {
        try withAccount { account, rpc in
            let method = "messages.checkHistoryImport"
            let api = TelegramEngine(account: account).historyImport
            rpc.enqueue(method, [
                .value(wireWords(0x5e0fb7b9, 7) + tlString("Personal")),
                .value(wireWords(0x5e0fb7b9, 2)),
                .value(wireWords(0x5e0fb7b9, 4) + tlString("Unknown")),
                .error("IMPORT_FORMAT_INVALID")
            ])
            let personal = try onlyValue(api.getInfo(header: "head personal"))
            guard case .privateChat(title: "Personal") = personal else {
                XCTFail("Expected a named private chat")
                return
            }
            let group = try onlyValue(api.getInfo(header: "head group"))
            guard case .group(title: nil) = group else {
                XCTFail("Expected an unnamed group")
                return
            }
            let unknown = try onlyValue(api.getInfo(header: "head unknown"))
            guard case .unknown(title: "Unknown") = unknown else {
                XCTFail("Expected an unknown chat with the supplied title")
                return
            }
            let failure = observe(api.getInfo(header: "bad"))
            XCTAssertTrue(failure.values.isEmpty)
            guard case .some(.generic) = failure.error else {
                XCTFail("Expected a generic header error")
                return
            }
            XCTAssertEqual(rpc.payloads(method), ["head personal", "head group", "head unknown", "bad"].map { wireWords(0x43fe19f3) + tlString($0) })
        }
    }

    func testCheckImportPeerReturnsPromptAndMapsEachRefusal() throws {
        try withAccount { account, rpc in
            try seedUsers([1301], in: account)
            let api = TelegramEngine(account: account).historyImport
            let method = "messages.checkHistoryImportPeer"
            let peer = PeerId(1301)
            let cases: [(String, String)] = [
                ("CHAT_ADMIN_REQUIRED", "chatAdminRequired"),
                ("IMPORT_PEER_TYPE_INVALID", "invalidChatType"),
                ("USER_IS_BLOCKED", "userBlocked"),
                ("USER_NOT_MUTUAL_CONTACT", "notMutualContact"),
                ("FLOOD_WAIT", "limitExceeded"),
                ("PEER_ID_INVALID", "generic")
            ]
            let responses: [ScriptedEngine.Reply] = [
                .value(wireWords(0xa24de717) + tlString("")),
                .value(wireWords(0xa24de717) + tlString("Import here?"))
            ]
            rpc.enqueue(method, responses + cases.map { .error($0.0) })
            guard case .allowed = try onlyValue(api.checkPeerImport(peerId: peer)) else {
                XCTFail("Expected import permission")
                return
            }
            guard case .alert("Import here?") = try onlyValue(api.checkPeerImport(peerId: peer)) else {
                XCTFail("Expected the server's confirmation text")
                return
            }
            for (_, expected) in cases {
                let result = observe(api.checkPeerImport(peerId: peer))
                XCTAssertTrue(result.values.isEmpty)
                XCTAssertEqual(result.error.map { String(describing: $0) }, expected)
            }
            let missing = observe(api.checkPeerImport(peerId: PeerId(1302)))
            XCTAssertTrue(missing.values.isEmpty)
            XCTAssertEqual(missing.error.map { String(describing: $0) }, "generic")
            XCTAssertEqual(rpc.payloads(method), Array(repeating: wireWords(0x5dc60f03) + inputPeer(), count: 8))
        }
    }

    func testImportSessionUploadsHeaderPassesMediaCountAndStartsByReturnedID() throws {
        try withAccount { account, rpc in
            try seedUsers([1301], in: account)
            TempBox.initializeShared(basePath: account.basePath, processType: "history-import-contracts", launchSpecificId: 1)
            let api = TelegramEngine(account: account).historyImport
            let file = try tempFile("history.txt", bytes: sample)
            defer { TempBox.shared.dispose(file) }
            acceptParts(rpc)
            rpc.enqueue(initMethod, [.value(wireWords(0x1662af0b) + wireLong(9001))])
            let session = try onlyValue(api.initSession(peerId: PeerId(1301), file: file, mediaCount: 6))
            let part = try XCTUnwrap(rpc.payloads(partMethod).first)
            let upload = try inputFile(fromPart: part, bytes: sample)
            XCTAssertEqual(rpc.payloads(partMethod).count, 1)
            XCTAssertEqual(rpc.payloads(initMethod), [wireWords(0x34090c3b) + inputPeer() + upload + wireWords(6)])

            rpc.enqueue(startMethod, [.value(flagTrue), .value(flagFalse), .error("IMPORT_ID_INVALID")])
            XCTAssertTrue(try terminal(api.startImport(session: session)))
            for _ in 0..<2 {
                let result = observe(api.startImport(session: session))
                XCTAssertTrue(result.values.isEmpty)
                guard case .some(.generic) = result.error else {
                    XCTFail("Expected generic start failure")
                    return
                }
            }
            let request = wireWords(0xb43df344) + inputPeer() + wireLong(9001)
            XCTAssertEqual(rpc.payloads(startMethod), [request, request, request])
        }
    }

    func testImportSessionMapsErrorsAndRejectsMissingPeerAfterUploading() throws {
        try withAccount { account, rpc in
            try seedUsers([1301], in: account)
            TempBox.initializeShared(basePath: account.basePath, processType: "history-import-contracts", launchSpecificId: 1)
            let api = TelegramEngine(account: account).historyImport
            let file = try tempFile("history.txt", bytes: sample)
            defer { TempBox.shared.dispose(file) }
            acceptParts(rpc)
            let cases: [(String, String)] = [
                ("CHAT_ADMIN_REQUIRED", "chatAdminRequired"),
                ("IMPORT_PEER_TYPE_INVALID", "invalidChatType"),
                ("USER_IS_BLOCKED", "userBlocked"),
                ("FLOOD_WAIT", "limitExceeded"),
                ("IMPORT_ID_INVALID", "generic")
            ]
            rpc.enqueue(initMethod, cases.map { .error($0.0) })
            for (_, expected) in cases {
                let result = observe(api.initSession(peerId: PeerId(1301), file: file, mediaCount: 0))
                XCTAssertTrue(result.values.isEmpty)
                XCTAssertEqual(result.error.map { String(describing: $0) }, expected)
            }
            let missingPeer = observe(api.initSession(peerId: PeerId(1302), file: file, mediaCount: 0))
            XCTAssertTrue(missingPeer.values.isEmpty)
            XCTAssertEqual(missingPeer.error.map { String(describing: $0) }, "generic")

            let missingFile = TempBox.shared.tempFile(fileName: "missing.txt")
            defer { TempBox.shared.dispose(missingFile) }
            let unavailable = observe(api.initSession(peerId: PeerId(1301), file: missingFile, mediaCount: 0))
            XCTAssertTrue(unavailable.values.isEmpty)
            XCTAssertEqual(unavailable.error.map { String(describing: $0) }, "generic")
            XCTAssertEqual(rpc.payloads(partMethod).count, 6)
            XCTAssertEqual(rpc.payloads(initMethod).count, 5)
        }
    }

    func testImportAttachmentTypesSerializeMediaAndEmptyFileSkipsRPC() throws {
        try withAccount { account, rpc in
            try seedUsers([1301], in: account)
            TempBox.initializeShared(basePath: account.basePath, processType: "history-import-contracts", launchSpecificId: 1)
            let api = TelegramEngine(account: account).historyImport
            let file = try tempFile("fixture", bytes: sample)
            let empty = try tempFile("empty", bytes: Data())
            defer {
                TempBox.shared.dispose(file)
                TempBox.shared.dispose(empty)
            }
            acceptParts(rpc)
            rpc.enqueue(initMethod, [.value(wireWords(0x1662af0b) + wireLong(9002))])
            let session = try onlyValue(api.initSession(peerId: PeerId(1301), file: file, mediaCount: 5))
            let zero = observe(api.uploadMedia(session: session, file: empty, disposeFileAfterDone: false, fileName: "empty", mimeType: "image/jpeg", type: .photo))
            XCTAssertEqual(zero.values, [1])
            XCTAssertNil(zero.error)
            XCTAssertTrue(rpc.payloads(importMediaMethod).isEmpty)

            let kinds: [(TelegramEngine.HistoryImport.MediaType, String?)] = [
                (.photo, nil), (.file, "application/x-fixture"), (.video, "video/mp4"), (.sticker, "image/webp"), (.voice, "audio/ogg")
            ]
            rpc.enqueue(importMediaMethod, Array(repeating: .value(wireWords(0x3ded6320)), count: 5) + [.error("CHAT_ADMIN_REQUIRED"), .error("MEDIA_EMPTY")])
            let fileName = "attachment.dat"
            for (kind, _) in kinds {
                let result = observe(api.uploadMedia(session: session, file: file, disposeFileAfterDone: false, fileName: fileName, mimeType: "application/x-fixture", type: kind))
                XCTAssertEqual(result.values, [1, 1])
                XCTAssertNil(result.error)
            }
            for expected in ["chatAdminRequired", "generic"] {
                let result = observe(api.uploadMedia(session: session, file: file, disposeFileAfterDone: false, fileName: fileName, mimeType: "application/x-fixture", type: .file))
                XCTAssertEqual(result.values, [1])
                XCTAssertEqual(result.error.map { String(describing: $0) }, expected)
            }

            let uploads = rpc.payloads(importMediaMethod)
            let parts = Array(rpc.payloads(partMethod).dropFirst())
            XCTAssertEqual(uploads.count, 7)
            XCTAssertEqual(parts.count, 7)
            let mimeTypes = kinds.map(\.1) + ["application/x-fixture", "application/x-fixture"]
            for (payload, input) in zip(uploads, zip(parts, mimeTypes)) {
                let uploaded = try inputFile(fromPart: input.0, bytes: sample)
                let media: Data
                if let mime = input.1 {
                    media = uploadDocument(uploaded, mime: mime, name: fileName)
                } else {
                    media = uploadPhoto(uploaded)
                }
                let prefix = wireWords(0x2a862092) + inputPeer() + wireLong(9002)
                XCTAssertEqual(payload, prefix + tlString(fileName) + media)
            }
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        }
    }

    func testStandaloneImagePromotesCloudPhotoAndRejectsWrongMediaOrMissingPeer() throws {
        try withAccount { account, rpc in
            try seedUsers([1301], in: account)
            acceptParts(rpc)
            rpc.enqueue(cloudMethod, [.value(photo(2001)), .value(wireWords(0x3ded6320)), .error("MEDIA_EMPTY")])
            let peer = PeerId(1301)
            let dimensions = PixelDimensions(width: 10, height: 20)
            let uploaded = observe(standaloneUploadedImage(postbox: account.postbox, network: account.network, peerId: peer, text: "ignored caption", source: .data(sample), dimensions: dimensions))
            XCTAssertNil(uploaded.error)
            let image = try XCTUnwrap(standaloneMedia(uploaded.values) as? TelegramMediaImage)
            XCTAssertEqual(image.imageId, MediaId(namespace: Namespaces.Media.CloudImage, id: 2001))
            XCTAssertEqual(image.reference, .cloud(imageId: 2001, accessHash: 2501, fileReference: Data([3, 4])))
            XCTAssertEqual(image.representations.map(\.dimensions), [dimensions])
            XCTAssertEqual(progress(uploaded.values), [1])

            for target in [peer, peer, PeerId(1302)] {
                let result = observe(standaloneUploadedImage(postbox: account.postbox, network: account.network, peerId: target, text: "", source: .data(sample), dimensions: dimensions))
                XCTAssertEqual(progress(result.values), [1])
                XCTAssertNil(standaloneMedia(result.values))
                guard case .some(.generic) = result.error else {
                    XCTFail("Expected a generic upload failure")
                    return
                }
            }
            let parts = rpc.payloads(partMethod)
            let uploads = rpc.payloads(cloudMethod)
            XCTAssertEqual(parts.count, 4)
            XCTAssertEqual(uploads.count, 3)
            for (part, payload) in zip(parts, uploads) {
                let input = try inputFile(fromPart: part, bytes: sample)
                XCTAssertEqual(payload, wireWords(0x14967978, 0) + inputPeer() + uploadPhoto(input))
            }
        }
    }

    func testStandaloneFileUploadsOptionalThumbnailAndReturnsCloudDocument() throws {
        try withAccount { account, rpc in
            try seedUsers([1301], in: account)
            let thumb = Data([7, 8])
            let thumbnailPart = tlBytes(thumb)
            let thumbnailDelivered = DispatchGroup()
            thumbnailDelivered.enter()
            let firstThumbnail = Atomic<Bool>(value: true)
            rpc.route(partMethod) { [flagTrue] payload in
                if payload.suffix(thumbnailPart.count) == thumbnailPart, firstThumbnail.swap(false) {
                    return .releasing(thumbnailDelivered, flagTrue)
                }
                return .after(thumbnailDelivered, delay: .milliseconds(100), flagTrue)
            }
            rpc.enqueue(cloudMethod, [.value(document(2101)), .value(wireWords(0x52d8ccd9, 1, 0x36f8c871) + wireLong(2101))])
            let params: [TelegramMediaFileAttribute] = [.FileName(fileName: "client.bin")]
            let signal = standaloneUploadedFile(postbox: account.postbox, network: account.network, peerId: PeerId(1301), text: "", source: .data(sample), thumbnailData: thumb, mimeType: "application/x-fixture", attributes: params, hintFileIsLarge: false)
            let outcome = observe(signal)
            XCTAssertNil(outcome.error)
            let file = try XCTUnwrap(standaloneMedia(outcome.values) as? TelegramMediaFile)
            let resource = try XCTUnwrap(file.resource as? CloudDocumentMediaResource)
            XCTAssertEqual(resource.fileId, 2101)
            XCTAssertEqual(resource.fileReference, Data([3, 4]))
            XCTAssertEqual(file.fileName, "server.bin")
            XCTAssertEqual(file.size, 23)

            acceptParts(rpc)
            let noThumb = standaloneUploadedFile(postbox: account.postbox, network: account.network, peerId: PeerId(1301), text: "", source: .data(sample), mimeType: "application/x-fixture", attributes: params, hintFileIsLarge: false)
            let rejected = observe(noThumb)
            XCTAssertNil(standaloneMedia(rejected.values))
            guard case .some(.generic) = rejected.error else {
                XCTFail("Expected an empty document to fail")
                return
            }
            let parts = rpc.payloads(partMethod)
            XCTAssertEqual(parts.count, 3)
            let mainPart = try XCTUnwrap(parts.prefix(2).first { $0.suffix(4) == tlBytes(sample) })
            let thumbPart = try XCTUnwrap(parts.prefix(2).first { $0.suffix(4) == tlBytes(thumb) })
            let mainInput = try inputFile(fromPart: mainPart, bytes: sample)
            let thumbInput = try inputFile(fromPart: thumbPart, bytes: thumb)
            let nextInput = try inputFile(fromPart: XCTUnwrap(parts.last), bytes: sample)
            let prefix = wireWords(0x14967978, 0) + inputPeer()
            XCTAssertEqual(rpc.payloads(cloudMethod), [
                prefix + uploadDocument(mainInput, thumb: thumbInput, mime: "application/x-fixture", name: "client.bin"),
                prefix + uploadDocument(nextInput, mime: "application/x-fixture", name: "client.bin")
            ])
        }
    }

    func testCloudImageDeduplicatesPreviouslyUploadedBytesAcrossLocalResources() throws {
        try withAccount { account, rpc in
            try seedUsers([1301], in: account)
            acceptParts(rpc)
            rpc.enqueue(cloudMethod, [.value(photo(2201))])
            let first = localImage(301)
            let duplicate = localImage(302)
            for image in [first, duplicate] {
                account.postbox.mediaBox.storeResourceData(image.representations[0].resource.id, data: sample, synchronous: true)
                let result = observe(cloudUpload(image, account: account))
                XCTAssertNil(result.error)
                XCTAssertEqual(cloudProgress(result.values), [1])
                let uploaded = try XCTUnwrap(cloudMedia(result.values) as? TelegramMediaImage)
                XCTAssertEqual(uploaded.imageId, MediaId(namespace: Namespaces.Media.CloudImage, id: 2201))
                XCTAssertFalse(isPreuploadableMedia(uploaded))
                XCTAssertTrue(isPreuploadableMedia(uploaded, allowAlreadyCloud: true))
            }
            let payload = try XCTUnwrap(rpc.payloads(partMethod).first)
            let file = try inputFile(fromPart: payload, bytes: sample)
            XCTAssertEqual(rpc.payloads(partMethod).count, 1)
            XCTAssertEqual(rpc.payloads(cloudMethod), [wireWords(0x14967978, 0) + inputPeer() + uploadPhoto(file)])
        }
    }

    func testCloudFilePromotesLocalBytesAndRejectsUnsupportedMedia() throws {
        try withAccount { account, rpc in
            try seedUsers([1301], in: account)
            let location = TelegramMediaMap(latitude: 1, longitude: 2, heading: nil, accuracyRadius: nil, venue: nil)
            let emptyImage = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: 351), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            for medium in [location as Media, emptyImage as Media] {
                XCTAssertFalse(isPreuploadableMedia(medium))
                let failed = observe(cloudUpload(medium, account: account))
                XCTAssertTrue(failed.values.isEmpty)
                XCTAssertNotNil(failed.error)
            }
            XCTAssertTrue(rpc.payloads(partMethod).isEmpty)
            XCTAssertTrue(rpc.payloads(cloudMethod).isEmpty)

            acceptParts(rpc)
            rpc.enqueue(cloudMethod, [.value(document(2301)), .value(wireWords(0x3ded6320))])
            let resource = LocalFileMediaResource(fileId: 353)
            let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 353), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-fixture", size: 3, attributes: [.FileName(fileName: "local.bin")], alternativeRepresentations: [])
            account.postbox.mediaBox.storeResourceData(resource.id, data: sample, synchronous: true)
            XCTAssertTrue(isPreuploadableMedia(file))
            let outcome = observe(cloudUpload(file, account: account))
            XCTAssertNil(outcome.error)
            XCTAssertEqual(cloudProgress(outcome.values), [1])
            let cloud = try XCTUnwrap(cloudMedia(outcome.values) as? TelegramMediaFile)
            XCTAssertEqual(cloud.fileId, MediaId(namespace: Namespaces.Media.CloudFile, id: 2301))
            XCTAssertEqual(cloud.fileName, "server.bin")
            XCTAssertFalse(isPreuploadableMedia(cloud))
            XCTAssertTrue(isPreuploadableMedia(cloud, allowAlreadyCloud: true))
            let wrong = observe(cloudUpload(file, account: account))
            XCTAssertNil(cloudMedia(wrong.values))
            XCTAssertNotNil(wrong.error)

            let parts = rpc.payloads(partMethod)
            let payloads = rpc.payloads(cloudMethod)
            XCTAssertEqual(parts.count, 2)
            XCTAssertEqual(payloads.count, 2)
            for (part, payload) in zip(parts, payloads) {
                let input = try inputFile(fromPart: part, bytes: sample)
                let prefix = wireWords(0x14967978, 0) + inputPeer()
                XCTAssertEqual(payload, prefix + uploadDocument(input, mime: "application/x-fixture", name: "local.bin"))
            }
        }
    }

    private func observe<T, E>(_ signal: Signal<T, E>) -> (values: [T], error: E?) {
        let completed = expectation(description: "Signal ended")
        let values = Atomic<[T]>(value: [])
        let failure = Atomic<E?>(value: nil)
        let disposable = signal.start(next: { value in
            _ = values.modify { $0 + [value] }
        }, error: { error in
            _ = failure.swap(error)
            completed.fulfill()
        }, completed: {
            completed.fulfill()
        })
        defer { disposable.dispose() }
        wait(for: [completed], timeout: 5)
        return (values.with { $0 }, failure.with { $0 })
    }

    private func onlyValue<T, E>(_ signal: Signal<T, E>) throws -> T {
        let result = observe(signal)
        XCTAssertNil(result.error)
        XCTAssertEqual(result.values.count, 1)
        return try XCTUnwrap(result.values.first)
    }

    private func tempFile(_ name: String, bytes: Data) throws -> TempBoxFile {
        let file = TempBox.shared.tempFile(fileName: name)
        try bytes.write(to: URL(fileURLWithPath: file.path))
        return file
    }

    private func acceptParts(_ rpc: ScriptedEngine) {
        rpc.route(partMethod) { [flagTrue] _ in .value(flagTrue) }
    }

    private func inputPeer() -> Data {
        wireWords(0xdde8a54c) + wireLong(1301) + wireLong(2301)
    }

    private func tlBytes(_ data: Data) -> Data {
        let size = data.count + 1
        return Data([UInt8(data.count)]) + data + Data(count: (4 - size % 4) % 4)
    }

    private func tlString(_ string: String) -> Data {
        tlBytes(Data(string.utf8))
    }

    private func inputFile(fromPart part: Data, bytes: Data) throws -> Data {
        XCTAssertEqual(Data(part.prefix(4)), wireWords(0xb304a621))
        XCTAssertEqual(Data(part.dropFirst(12)), wireWords(0) + tlBytes(bytes))
        let nonce = Data(part.dropFirst(4).prefix(8))
        XCTAssertEqual(nonce.count, 8)
        return wireWords(0xf52ff27f) + nonce + wireWords(1) + tlString("file.jpg") + tlString("")
    }

    private func uploadPhoto(_ file: Data) -> Data {
        wireWords(0x7d8375da, 0) + file
    }

    private func uploadDocument(_ file: Data, thumb: Data? = nil, mime: String, name: String) -> Data {
        var result = wireWords(0x037c9330, thumb == nil ? 0 : 4) + file
        if let thumb { result += thumb }
        result += tlString(mime) + wireVector([wireWords(0x15590068) + tlString(name)])
        return result
    }

    private func photo(_ id: Int64) -> Data {
        let size = wireWords(0x75c78e60) + tlString("m") + wireWords(10, 20, 123)
        var result = wireWords(0xe216eb63, 1, 0xfb197a65, 0) + wireLong(id) + wireLong(id + 500)
        result += tlBytes(Data([3, 4])) + wireWords(7200) + wireVector([size]) + wireWords(2)
        return result
    }

    private func document(_ id: Int64) -> Data {
        var result = wireWords(0x52d8ccd9, 1, 0x8fd4c4d8, 0) + wireLong(id) + wireLong(id + 500)
        result += tlBytes(Data([3, 4])) + wireWords(7200) + tlString("application/octet-stream")
        result += wireLong(23) + wireWords(2) + wireVector([wireWords(0x15590068) + tlString("server.bin")])
        return result
    }

    private func standaloneMedia(_ events: [StandaloneUploadMediaEvent]) -> Media? {
        for event in events {
            if case let .result(.media(.standalone(media))) = event { return media }
        }
        return nil
    }

    private func progress(_ events: [StandaloneUploadMediaEvent]) -> [Float] {
        events.compactMap { if case let .progress(progress) = $0 { return progress }; return nil }
    }

    private func localImage(_ id: Int64) -> TelegramMediaImage {
        let resource = LocalFileMediaResource(fileId: id)
        let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 10, height: 20), resource: resource, progressiveSizes: [], immediateThumbnailData: nil)
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: id), representations: [representation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    private func cloudUpload(_ media: Media, account: Account) -> Signal<CloudUploadEvent, PendingMessageUploadError> {
        uploadMediaToCloud(network: account.network, postbox: account.postbox, messageMediaPreuploadManager: account.messageMediaPreuploadManager, peerId: PeerId(1301), media: media)
    }

    private func cloudProgress(_ events: [CloudUploadEvent]) -> [Float] {
        events.compactMap { if case let .progress(progress) = $0 { return progress }; return nil }
    }

    private func cloudMedia(_ events: [CloudUploadEvent]) -> Media? {
        for event in events {
            if case let .done(media) = event { return media }
        }
        return nil
    }
}
