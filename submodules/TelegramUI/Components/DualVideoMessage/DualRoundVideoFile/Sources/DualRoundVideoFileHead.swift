import Foundation

/// What a dual round video's first bytes tell before the rest of the file has arrived.
public enum DualRoundVideoFileHead {
    /// The first read of the file's start for its index (`moov`), doubled until it holds the whole index, up to
    /// `readLength`. Ours and the server's copies keep the index at the front: 7 KB for a short take, 20 KB for a
    /// minute's (measured on the test server's copies, 2026-12-17). Each read waits until all of it is here, so it is
    /// kept small: the player plays the first part fetched (128 KB on a slow link) at once.
    public static let firstReadLength: Int64 = 32 * 1024
    /// The most of the file's start read for its index; an index past it is read from the complete file.
    public static let readLength: Int64 = 256 * 1024

    /// The video track's timescale (its media header's, AVFoundation's `naturalTimeScale`): the ticks the display
    /// metadata's pts count. Nil when `head` does not hold the whole index (a file that keeps it after its media data)
    /// or the index has no video track.
    public static func videoTimescale(in head: Data) -> Int32? {
        let bytes = [UInt8](head)
        guard let moov = Self.boxes(in: bytes, from: 0, to: bytes.count).first(where: { $0.type == "moov" }) else {
            return nil
        }
        for trak in Self.boxes(in: bytes, from: moov.content.lowerBound, to: moov.content.upperBound) where trak.type == "trak" {
            guard let mdia = Self.boxes(in: bytes, from: trak.content.lowerBound, to: trak.content.upperBound).first(where: { $0.type == "mdia" }) else {
                continue
            }
            let children = Self.boxes(in: bytes, from: mdia.content.lowerBound, to: mdia.content.upperBound)
            // hdlr: version and flags (4), pre_defined (4), handler_type (4).
            guard let hdlr = children.first(where: { $0.type == "hdlr" }), hdlr.content.count >= 12, Self.type(bytes, at: hdlr.content.lowerBound + 8) == "vide" else {
                continue
            }
            // mdhd: version (1) and flags (3), then creation and modification times (4 each, 8 in version 1), then the
            // timescale (4).
            guard let mdhd = children.first(where: { $0.type == "mdhd" }), !mdhd.content.isEmpty else {
                return nil
            }
            let offset = mdhd.content.lowerBound + (bytes[mdhd.content.lowerBound] == 1 ? 20 : 12)
            guard offset + 4 <= mdhd.content.upperBound else {
                return nil
            }
            let timescale = Self.uint32(bytes, at: offset)
            guard timescale > 0, timescale <= UInt32(Int32.max) else {
                return nil
            }
            return Int32(timescale)
        }
        return nil
    }

    private struct Box {
        let type: String
        let content: Range<Int>
    }

    /// The boxes laid one after another in `start ..< end`, up to the first that is broken or does not end inside it
    /// (a head stops partway through a box).
    private static func boxes(in bytes: [UInt8], from start: Int, to end: Int) -> [Box] {
        var result: [Box] = []
        var position = start
        while position + 8 <= end {
            var size = UInt64(Self.uint32(bytes, at: position))
            var header = 8
            if size == 1 {
                guard position + 16 <= end else {
                    break
                }
                size = UInt64(Self.uint32(bytes, at: position + 8)) << 32 | UInt64(Self.uint32(bytes, at: position + 12))
                header = 16
            } else if size == 0 {
                // To the end of the file, which a head cannot tell.
                break
            }
            guard size >= UInt64(header), size <= UInt64(end - position) else {
                break
            }
            let boxEnd = position + Int(size)
            result.append(Box(type: Self.type(bytes, at: position + 4), content: position + header ..< boxEnd))
            position = boxEnd
        }
        return result
    }

    private static func uint32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        return UInt32(bytes[offset]) << 24 | UInt32(bytes[offset + 1]) << 16 | UInt32(bytes[offset + 2]) << 8 | UInt32(bytes[offset + 3])
    }

    private static func type(_ bytes: [UInt8], at offset: Int) -> String {
        return String(decoding: bytes[offset ..< offset + 4], as: UTF8.self)
    }
}
