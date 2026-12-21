import Foundation
import Postbox
import FlatBuffers
import FlatSerialization

public final class StickerPackItem: ItemCollectionItem, Equatable {
    public let index: ItemCollectionItemIndex
    public let file: TelegramMediaFile.Accessor
    public let indexKeys: [MemoryBuffer]
    
    public init(index: ItemCollectionItemIndex, file: TelegramMediaFile, indexKeys: [MemoryBuffer]) {
        self.index = index
        self.file = TelegramMediaFile.Accessor(file)
        self.indexKeys = indexKeys
    }
    
    public init?(index: ItemCollectionItemIndex, serializedFile: Data, indexKeys: [MemoryBuffer]) {
        self.index = index
        
        var byteBuffer = ByteBuffer(referencing: serializedFile)
        guard let file = TelegramMediaFile.Accessor(verifying: &byteBuffer, data: serializedFile, source: "StickerPackItem(serializedFile:)") else {
            return nil
        }
        self.file = file
        
        self.indexKeys = indexKeys
    }
    
    public convenience init(decoder: PostboxDecoder) {
        self.init(decoder: decoder, dropsMalformedFile: false)!
    }
    
    /// A stored item whose serialized file is malformed is nil with `dropsMalformedFile`, and otherwise keeps its place
    /// in the pack as a blank placeholder (`malformedFilePlaceholder`), since a pack's items cannot be skipped here.
    init?(decoder: PostboxDecoder, dropsMalformedFile: Bool) {
        self.index = ItemCollectionItemIndex(index: decoder.decodeInt32ForKey("i.n", orElse: 0), id: decoder.decodeInt64ForKey("i.i", orElse: 0))
        
        if let serializedFileData = decoder.decodeDataForKey("fd") {
            var byteBuffer = ByteBuffer(referencing: serializedFileData)
            if let file = TelegramMediaFile.Accessor(verifying: &byteBuffer, data: serializedFileData, source: "StickerPackItem.fd") {
                self.file = file
            } else if dropsMalformedFile {
                return nil
            } else {
                self.file = malformedFilePlaceholder(id: self.index.id)
            }
        } else if let file = decoder.decodeObjectForKey("f") as? TelegramMediaFile {
            self.file = TelegramMediaFile.Accessor(file)
        } else if dropsMalformedFile {
            return nil
        } else {
            self.file = malformedFilePlaceholder(id: self.index.id)
        }
        
        self.indexKeys = decoder.decodeBytesArrayForKey("s")
    }
    
    /// Whether the item's stored file was malformed and is shown as a blank placeholder. Sticker search finds items
    /// through Postbox's stored index of the original keys, so its results skip these: such a file cannot be sent.
    var hasMalformedFilePlaceholder: Bool {
        return self.file.fileId.namespace == Namespaces.Media.LocalFile
    }
    
    public func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt32(self.index.index, forKey: "i.n")
        encoder.encodeInt64(self.index.id, forKey: "i.i")
        if let serializedFile = self.file._wrappedData {
            encoder.encodeData(serializedFile, forKey: "fd")
        } else if let file = self.file._wrappedFile {
            var builder = FlatBufferBuilder(initialSize: 1024)
            let value = file.encodeToFlatBuffers(builder: &builder)
            builder.finish(offset: value)
            let serializedFile = builder.data
            encoder.encodeData(serializedFile, forKey: "fd")
        } else {
            preconditionFailure()
        }
        encoder.encodeBytesArray(self.indexKeys, forKey: "s")
    }
    
    public static func ==(lhs: StickerPackItem, rhs: StickerPackItem) -> Bool {
        if lhs.index != rhs.index {
            return false
        }
        if lhs.indexKeys != rhs.indexKeys {
            return false
        }
        if lhs.file != rhs.file {
            return false
        }
        return true
    }
    
    public func getStringRepresentationsOfIndexKeys() -> [String] {
        var stringRepresentations: [String] = []
        for key in self.indexKeys {
            key.withDataNoCopy { data in
                if let string = String(data: data, encoding: .utf8) {
                    stringRepresentations.append(string)
                }
            }
        }
        return stringRepresentations
    }
}

/// Stands in for a pack item whose stored file is malformed: nothing to show or fetch, and an id in a local namespace,
/// so no cloud file's caches are involved, that keeps the pack's items distinct. Serialized, so that two decodes of the
/// item compare equal (`Accessor ==` compares the bytes, not file objects).
private func malformedFilePlaceholder(id: Int64) -> TelegramMediaFile.Accessor {
    let file = TelegramMediaFile(
        fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id),
        partialReference: nil,
        resource: LocalFileMediaResource(fileId: id),
        previewRepresentations: [],
        videoThumbnails: [],
        immediateThumbnailData: nil,
        mimeType: "application/octet-stream",
        size: nil,
        attributes: [],
        alternativeRepresentations: []
    )
    var builder = FlatBufferBuilder(initialSize: 256)
    let value = file.encodeToFlatBuffers(builder: &builder)
    builder.finish(offset: value)
    let data = builder.data
    var byteBuffer = ByteBuffer(data: data)
    return TelegramMediaFile.Accessor(FlatBuffers_getRoot(byteBuffer: &byteBuffer) as TelegramCore_TelegramMediaFile, data)
}
