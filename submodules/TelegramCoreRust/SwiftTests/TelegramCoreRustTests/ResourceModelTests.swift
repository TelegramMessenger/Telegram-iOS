import Foundation
import Postbox
import XCTest
@testable import TelegramCore

final class ResourceModelTests: XCTestCase {
    func testCloudFileDecodesLegacySizeAndKeepsCacheIDWhenReferenceChanges() {
        let legacy = CloudFileMediaResource(decoder: postboxDecoder {
            $0.encodeInt32(2, forKey: "d")
            $0.encodeInt64(9_007_199_254_740_993, forKey: "v")
            $0.encodeInt32(7, forKey: "l")
            $0.encodeInt64(91, forKey: "s")
            $0.encodeInt32(123, forKey: "n")
        })
        XCTAssertEqual(legacy.id, MediaResourceId("telegram-cloud-file-2-9007199254740993-7-91"))
        XCTAssertEqual(legacy.size, 123)
        XCTAssertNil(legacy.fileReference)

        let refreshed = CloudFileMediaResource(datacenterId: 2, volumeId: 9_007_199_254_740_993, localId: 7, secret: 91, size: 123, fileReference: Data([0, 255]))
        XCTAssertEqual(refreshed.id, legacy.id)
        XCTAssertFalse(refreshed.isEqual(to: legacy))
        let encoder = PostboxEncoder()
        refreshed.encode(encoder)
        let fields = PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData()))
        XCTAssertEqual(fields.decodeOptionalInt64ForKey("n64"), 123)
        XCTAssertFalse(fields.containsKey("n"))
        XCTAssertEqual(fields.decodeBytesForKey("fr")?.makeData(), Data([0, 255]))
        XCTAssertTrue(CloudFileMediaResource(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData()))).isEqual(to: refreshed))
    }

    func testCloudDocumentSizePrecedenceAndFileNameOutsideEquality() {
        let cached = CloudDocumentMediaResource(decoder: postboxDecoder {
            $0.encodeInt32(4, forKey: "d")
            $0.encodeInt64(77, forKey: "f")
            $0.encodeInt64(33, forKey: "a")
            $0.encodeInt32(100, forKey: "n")
            $0.encodeInt64(5_000_000_000, forKey: "n64")
            $0.encodeString("old.mov", forKey: "fn")
        })
        let renamed = CloudDocumentMediaResource(datacenterId: 4, fileId: 77, accessHash: 33, size: 5_000_000_000, fileReference: nil, fileName: "new.mov")
        let changedHash = CloudDocumentMediaResource(datacenterId: 4, fileId: 77, accessHash: 34, size: 5_000_000_000, fileReference: nil, fileName: "new.mov")
        XCTAssertEqual(cached.id, MediaResourceId("telegram-cloud-document-4-77"))
        XCTAssertEqual(cached.size, 5_000_000_000)
        XCTAssertEqual(cached.fileName, "old.mov")
        XCTAssertEqual(renamed.id, cached.id)
        XCTAssertTrue(renamed.isEqual(to: cached))
        XCTAssertEqual(changedHash.id, cached.id)
        XCTAssertFalse(changedHash.isEqual(to: cached))

        let stored = postboxDecoder { renamed.encode($0) }
        XCTAssertFalse(stored.containsKey("n"))
        XCTAssertTrue(stored.decodeNilForKey("fr"))
        XCTAssertEqual(stored.decodeOptionalStringForKey("fn"), "new.mov")
        XCTAssertEqual(stored.decodeOptionalInt64ForKey("n64"), 5_000_000_000)
    }

    func testPhotoAndDocumentThumbnailsUseDifferentCacheNamespaces() {
        let photo = CloudPhotoSizeMediaResource(datacenterId: 3, photoId: 12, accessHash: -5, sizeSpec: "m", size: 0, fileReference: Data())
        let document = CloudDocumentSizeMediaResource(datacenterId: 3, documentId: 12, accessHash: -5, sizeSpec: "m", fileReference: nil)
        XCTAssertEqual(photo.id, MediaResourceId("telegram-cloud-photo-size-3-12-m"))
        XCTAssertEqual(document.id, MediaResourceId("telegram-cloud-document-size-3-12-m"))
        XCTAssertFalse(photo.isEqual(to: document))

        let decodedPhoto = CloudPhotoSizeMediaResource(decoder: postboxDecoder { photo.encode($0) })
        let decodedDocument = CloudDocumentSizeMediaResource(decoder: postboxDecoder { document.encode($0) })
        XCTAssertEqual(decodedPhoto.size, 0)
        XCTAssertEqual(decodedPhoto.fileReference, Data())
        XCTAssertTrue(decodedPhoto.isEqual(to: photo))
        XCTAssertNil(decodedDocument.size)
        XCTAssertNil(decodedDocument.fileReference)
        XCTAssertTrue(decodedDocument.isEqual(to: document))
    }

    func testPeerPhotoLegacyIDAndUnknownSizeFallback() {
        let legacy = CloudPeerPhotoSizeMediaResource(decoder: postboxDecoder {
            $0.encodeInt32(6, forKey: "d")
            $0.encodeInt32(60, forKey: "s")
            $0.encodeInt64(200, forKey: "v")
            $0.encodeInt32(9, forKey: "l")
        })
        let modern = CloudPeerPhotoSizeMediaResource(datacenterId: 6, photoId: 150, sizeSpec: .fullSize, volumeId: nil, localId: nil)
        let explicitZero = CloudPeerPhotoSizeMediaResource(datacenterId: 6, photoId: 150, sizeSpec: .fullSize, volumeId: 0, localId: 0)
        XCTAssertNil(legacy.photoId)
        XCTAssertEqual(legacy.sizeSpec, .small)
        XCTAssertEqual(legacy.id, MediaResourceId("telegram-peer-photo-size-6-0-200-9"))
        XCTAssertEqual(modern.id, MediaResourceId("telegram-peer-photo-size-6-150-1-0-0"))
        XCTAssertEqual(modern.id, explicitZero.id)
        XCTAssertFalse(modern.isEqual(to: explicitZero))
        let stored = postboxDecoder { modern.encode($0) }
        XCTAssertEqual(stored.decodeOptionalInt64ForKey("p"), 150)
        XCTAssertEqual(stored.decodeOptionalInt32ForKey("s"), 1)
        XCTAssertTrue(stored.decodeNilForKey("v"))
        XCTAssertTrue(stored.decodeNilForKey("l"))
    }

    func testStickerThumbnailVersionZeroDiffersFromMissingVersion() {
        let unversioned = CloudStickerPackThumbnailMediaResource(datacenterId: 2, thumbVersion: nil, volumeId: 80, localId: 4)
        let versioned = CloudStickerPackThumbnailMediaResource(datacenterId: 2, thumbVersion: 0, volumeId: 80, localId: 4)
        XCTAssertEqual(unversioned.id, MediaResourceId("telegram-stickerpackthumbnail-2-80-4"))
        XCTAssertEqual(versioned.id, MediaResourceId("telegram-stickerpackthumbnail-2-0-80-4"))
        XCTAssertFalse(unversioned.isEqual(to: versioned))
        XCTAssertTrue(postboxDecoder { unversioned.encode($0) }.decodeNilForKey("t"))
        let stored = postboxDecoder { versioned.encode($0) }
        XCTAssertEqual(stored.decodeOptionalInt32ForKey("t"), 0)
        XCTAssertEqual(stored.decodeOptionalInt64ForKey("v"), 80)
        XCTAssertEqual(stored.decodeOptionalInt32ForKey("l"), 4)
    }

    func testLocalFilePostboxAndJSONUseCurrent64BitSizeKey() throws {
        let cached = LocalFileMediaResource(decoder: postboxDecoder {
            $0.encodeInt64(123, forKey: "f")
            $0.encodeInt32(8, forKey: "s")
        })
        XCTAssertEqual(cached.id, MediaResourceId("telegram-local-file-123"))
        XCTAssertEqual(cached.size, 8)
        XCTAssertFalse(cached.isSecretRelated)

        let json = Data(#"{"f":123,"s":8,"s64":5000000000,"sr":true}"#.utf8)
        let upgraded = try JSONDecoder().decode(LocalFileMediaResource.self, from: json)
        XCTAssertEqual(upgraded.id, cached.id)
        XCTAssertEqual(upgraded.size, 5_000_000_000)
        XCTAssertTrue(upgraded.isSecretRelated)
        XCTAssertFalse(upgraded.isEqual(to: LocalFileMediaResource(fileId: 123, size: 5_000_000_000)))
        let storedJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(upgraded)) as? [String: Any])
        XCTAssertEqual(storedJSON["s64"] as? Int64, 5_000_000_000)
        XCTAssertEqual(storedJSON["sr"] as? Bool, true)
        XCTAssertNil(storedJSON["s"])
        let stored = postboxDecoder { upgraded.encode($0) }
        XCTAssertEqual(stored.decodeOptionalInt64ForKey("s64"), 5_000_000_000)
        XCTAssertTrue(stored.decodeBoolForKey("sr", orElse: false))
        XCTAssertFalse(stored.containsKey("s"))
    }

    func testLocalReferenceUsesRandomIDAndNormalizesLegacyTemporaryFlag() {
        let cached = LocalFileReferenceMediaResource(decoder: postboxDecoder {
            $0.encodeString("/fixture/old", forKey: "p")
            $0.encodeInt64(71, forKey: "r")
            $0.encodeInt32(-3, forKey: "t")
            $0.encodeInt32(30, forKey: "s")
        })
        let moved = LocalFileReferenceMediaResource(localFilePath: "/fixture/new", randomId: 71, isUniquelyReferencedTemporaryFile: true, size: 30)
        XCTAssertEqual(cached.id, MediaResourceId("local-file-71"))
        XCTAssertEqual(cached.size, 30)
        XCTAssertTrue(cached.isUniquelyReferencedTemporaryFile)
        XCTAssertEqual(cached.id, moved.id)
        XCTAssertFalse(cached.isEqual(to: moved))
        let stored = postboxDecoder { cached.encode($0) }
        XCTAssertEqual(stored.decodeOptionalStringForKey("p"), "/fixture/old")
        XCTAssertEqual(stored.decodeOptionalInt32ForKey("t"), 1)
        XCTAssertEqual(stored.decodeOptionalInt64ForKey("s64"), 30)
    }

    func testHTTPIdentityUsesURLWhileWebIdentityIncludesSizeAndAccessHash() {
        let url = "https://example.invalid/file"
        let http = HttpReferenceMediaResource(decoder: postboxDecoder {
            $0.encodeString(url, forKey: "u")
            $0.encodeInt32(32, forKey: "s")
        })
        let web = WebFileReferenceMediaResource(decoder: postboxDecoder {
            $0.encodeString(url, forKey: "u")
            $0.encodeInt32(32, forKey: "s")
            $0.encodeInt64(8, forKey: "h")
        })
        XCTAssertEqual(http.id, MediaResourceId("http-1584953852"))
        XCTAssertEqual(web.id, MediaResourceId("proxy-1584953852-32-8"))
        XCTAssertEqual(http.size, 32)
        XCTAssertEqual(web.actualSize, 32)
        XCTAssertTrue(http.isEqual(to: HttpReferenceMediaResource(url: url, size: nil)))
        XCTAssertFalse(http.isEqual(to: HttpReferenceMediaResource(url: url + "?v=2", size: 32)))
        XCTAssertFalse(http.isEqual(to: web))
        XCTAssertFalse(web.isEqual(to: WebFileReferenceMediaResource(url: url, size: 33, accessHash: 8)))
        XCTAssertFalse(web.isEqual(to: WebFileReferenceMediaResource(url: url, size: 32, accessHash: 9)))
        let stored = postboxDecoder { web.encode($0) }
        XCTAssertEqual(stored.decodeOptionalStringForKey("u"), url)
        XCTAssertEqual(stored.decodeOptionalInt64ForKey("s64"), 32)
        XCTAssertEqual(stored.decodeOptionalInt64ForKey("h"), 8)
        XCTAssertFalse(stored.containsKey("s"))
    }

    func testSecureFileUsesStoredIDAndPreservesOpaqueMetadata() {
        let stored = SecureFileMediaResource(decoder: postboxDecoder {
            $0.encodeInt64(92, forKey: "f")
            $0.encodeInt64(31, forKey: "a")
            $0.encodeInt32(64, forKey: "n")
            $0.encodeInt32(5, forKey: "d")
            $0.encodeInt32(12, forKey: "t")
            $0.encodeBytes(MemoryBuffer(data: Data([1, 2])), forKey: "h")
            $0.encodeBytes(MemoryBuffer(data: Data([3, 4])), forKey: "s")
        })
        XCTAssertEqual(stored.id, MediaResourceId("telegram-secure-file-92"))
        XCTAssertEqual(stored.datacenterId, 5)
        XCTAssertEqual(stored.size, 64)
        XCTAssertEqual(stored.file, SecureIdFileReference(id: 92, accessHash: 31, size: 64, datacenterId: 5, timestamp: 12, fileHash: Data([1, 2]), encryptedSecret: Data([3, 4])))
        let encoded = postboxDecoder { stored.encode($0) }
        XCTAssertEqual(encoded.decodeOptionalInt64ForKey("n64"), 64)
        XCTAssertFalse(encoded.containsKey("n"))
        XCTAssertEqual(encoded.decodeBytesForKey("h")?.makeData(), Data([1, 2]))
        XCTAssertEqual(encoded.decodeBytesForKey("s")?.makeData(), Data([3, 4]))
    }

    func testSecretFileKeepsContainerAndDecryptedSizesSeparate() {
        let keyBytes = Data(repeating: 10, count: 32)
        let ivBytes = Data(repeating: 20, count: 32)
        let key = SecretFileEncryptionKey(aesKey: keyBytes, aesIv: ivBytes)
        let resource = SecretFileMediaResource(decoder: postboxDecoder {
            $0.encodeInt64(88, forKey: "i")
            $0.encodeInt64(23, forKey: "a")
            $0.encodeInt32(2, forKey: "d")
            $0.encodeInt32(1_024, forKey: "s")
            $0.encodeInt64(5_000_000_016, forKey: "s64")
            $0.encodeInt32(1_000, forKey: "ds")
            $0.encodeObject(key, forKey: "k")
        })
        XCTAssertEqual(resource.id, MediaResourceId("secret-file-88-2"))
        XCTAssertEqual(resource.size, 1_000)
        XCTAssertEqual(resource.containerSize, 5_000_000_016)
        XCTAssertEqual(resource.key.aesKey, keyBytes)
        XCTAssertEqual(resource.key.aesIv, ivBytes)
        let otherContainer = SecretFileMediaResource(fileId: 88, accessHash: 23, containerSize: 1_024, decryptedSize: 1_000, datacenterId: 2, key: key)
        XCTAssertEqual(otherContainer.id, resource.id)
        XCTAssertFalse(otherContainer.isEqual(to: resource))
        let stored = postboxDecoder { resource.encode($0) }
        XCTAssertEqual(stored.decodeOptionalInt64ForKey("s64"), 5_000_000_016)
        XCTAssertEqual(stored.decodeOptionalInt64ForKey("ds64"), 1_000)
        XCTAssertFalse(stored.containsKey("ds"))
    }

    func testAlbumCoverUsesObjectIdentityEvenWithMatchingCacheIDs() {
        let cover = AlbumCoverResource(datacenterId: 2, file: nil, title: "Title", performer: "Artist", isThumbnail: false)
        let copy = AlbumCoverResource(datacenterId: 2, file: nil, title: "Title", performer: "Artist", isThumbnail: false)
        let thumbnail = AlbumCoverResource(datacenterId: 2, file: nil, title: "Title", performer: "Artist", isThumbnail: true)
        XCTAssertEqual(cover.id, MediaResourceId("AlbumCoverResource-2-Title-Artist"))
        XCTAssertEqual(copy.id, cover.id)
        XCTAssertEqual(thumbnail.id, cover.id)
        XCTAssertTrue(cover.isEqual(to: cover))
        XCTAssertFalse(cover.isEqual(to: copy))
        XCTAssertFalse(cover.isEqual(to: thumbnail))
        XCTAssertNil(cover.fileReference)
        XCTAssertNil(cover.size)
    }

    func testWallpaperAndEmptyResourcesRetainDistinctIdentities() {
        let wallpaper = WallpaperDataResource(slug: "Slate-42")
        let empty = EmptyMediaResource()
        XCTAssertEqual(wallpaper.id, MediaResourceId("wallpaper-Slate-42"))
        XCTAssertEqual(empty.id, MediaResourceId("empty-resource"))
        XCTAssertNil(wallpaper.size)
        XCTAssertNil(empty.size)
        XCTAssertFalse(wallpaper.isEqual(to: WallpaperDataResource(slug: "slate-42")))
        XCTAssertFalse(empty.isEqual(to: wallpaper))
        XCTAssertTrue(EmptyMediaResource(decoder: postboxDecoder { empty.encode($0) }).isEqual(to: empty))
        XCTAssertEqual(postboxDecoder { wallpaper.encode($0) }.decodeOptionalStringForKey("s"), "Slate-42")
    }

    private func postboxDecoder(_ encode: (PostboxEncoder) -> Void) -> PostboxDecoder {
        let encoder = PostboxEncoder()
        encode(encoder)
        return PostboxDecoder(buffer: encoder.makeReadBufferAndReset())
    }
}
