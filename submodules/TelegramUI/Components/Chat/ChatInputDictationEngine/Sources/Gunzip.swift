import Foundation
import zlib

public enum GunzipError: Error, Equatable {
    /// Not a gzip file (its header is missing or not deflate).
    case notGzip
    /// The data ends before the compressed stream does.
    case truncated
    /// The trailer's CRC-32 doesn't match what was decompressed.
    case checksumMismatch
    /// The trailer's length doesn't match what was decompressed.
    case lengthMismatch
    case zlib(Int32)
    case io(String)

    /// The file is bad (another download of it may be fine), not this device: reading or writing failed, or zlib ran
    /// out of memory.
    public var isBadData: Bool {
        switch self {
        case .io:
            return false
        case let .zlib(code):
            return code != Z_MEM_ERROR
        case .notGzip, .truncated, .checksumMismatch, .lengthMismatch:
            return true
        }
    }
}

/// The speech models arrive gzipped (`messages.getTranscriptionModels`), and the libraries load uncompressed bytes. A
/// single-member gzip stream: its header is read here, the deflate data inflated raw, and the trailer's CRC-32 and
/// length checked against the output, which is what catches a truncated or corrupt download before a library that
/// aborts on a bug sees it.
public enum Gunzip {
    private static let pieceSize = 1024 * 1024
    private static let trailerSize = 8

    /// Whether the file starts with gzip's magic bytes (`1f 8b`); the guide stores any other file as it came.
    public static func isGzip(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return false
        }
        defer {
            try? handle.close()
        }
        guard let head = try? handle.read(upToCount: 2), head.count == 2 else {
            return false
        }
        return head[head.startIndex] == 0x1f && head[head.startIndex + 1] == 0x8b
    }

    /// Streams `source` to `destination` in 1 MiB pieces. On any error `destination` doesn't exist afterwards: the
    /// output goes to `destination` + ".partial", renamed when it checks out.
    public static func decompress(_ source: URL, to destination: URL) throws {
        let partial = destination.appendingPathExtension("partial")
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: partial)
        guard fileManager.createFile(atPath: partial.path, contents: nil) else {
            throw GunzipError.io("can't create \(partial.lastPathComponent)")
        }
        do {
            let input = try FileHandle(forReadingFrom: source)
            defer {
                try? input.close()
            }
            let output = try FileHandle(forWritingTo: partial)
            defer {
                try? output.close()
            }
            let length = try input.seekToEnd()
            try Gunzip.run(length: Int(length), read: { offset, count in
                try input.seek(toOffset: UInt64(offset))
                return try input.read(upToCount: count) ?? Data()
            }, write: { data in
                try output.write(contentsOf: data)
            })
            try output.synchronize()
        } catch {
            try? fileManager.removeItem(at: partial)
            throw Gunzip.wrap(error)
        }
        do {
            try? fileManager.removeItem(at: destination)
            try fileManager.moveItem(at: partial, to: destination)
        } catch {
            try? fileManager.removeItem(at: partial)
            throw GunzipError.io(error.localizedDescription)
        }
    }

    public static func decompress(_ data: Data) throws -> Data {
        var result = Data()
        do {
            try Gunzip.run(length: data.count, read: { offset, count in
                return data.subdata(in: (data.startIndex + offset) ..< (data.startIndex + min(offset + count, data.count)))
            }, write: { piece in
                result.append(piece)
            })
        } catch {
            throw Gunzip.wrap(error)
        }
        return result
    }

    private static func wrap(_ error: Error) -> GunzipError {
        return (error as? GunzipError) ?? .io(error.localizedDescription)
    }

    /// The whole stream: header, raw inflate up to the trailer, then the trailer's checks.
    private static func run(length: Int, read: (_ offset: Int, _ count: Int) throws -> Data, write: (Data) throws -> Void) throws {
        let headerLength = try Gunzip.headerLength(read(0, min(length, 64 * 1024)))
        guard length >= headerLength + Gunzip.trailerSize else {
            throw GunzipError.truncated
        }
        let deflateEnd = length - Gunzip.trailerSize

        var stream = z_stream()
        // Negative window bits: raw deflate, no zlib or gzip wrapper (the header and trailer are read here).
        let initResult = inflateInit2_(&stream, -MAX_WBITS, zlibVersion(), Int32(MemoryLayout<z_stream>.size))
        guard initResult == Z_OK else {
            throw GunzipError.zlib(initResult)
        }
        defer {
            inflateEnd(&stream)
        }

        var crc = crc32(0, nil, 0)
        var outputLength: UInt64 = 0
        var offset = headerLength
        var ended = false
        var outputBuffer = [UInt8](repeating: 0, count: Gunzip.pieceSize)
        while !ended {
            guard offset < deflateEnd else {
                throw GunzipError.truncated
            }
            var piece = [UInt8](try read(offset, min(Gunzip.pieceSize, deflateEnd - offset)))
            guard !piece.isEmpty else {
                throw GunzipError.truncated
            }
            offset += piece.count
            try piece.withUnsafeMutableBufferPointer { inputBuffer in
                stream.next_in = inputBuffer.baseAddress
                stream.avail_in = uInt(inputBuffer.count)
                while stream.avail_in > 0 && !ended {
                    let produced: Int = try outputBuffer.withUnsafeMutableBufferPointer { outputPointer in
                        stream.next_out = outputPointer.baseAddress
                        stream.avail_out = uInt(outputPointer.count)
                        let result = inflate(&stream, Z_NO_FLUSH)
                        switch result {
                        case Z_OK:
                            break
                        case Z_STREAM_END:
                            ended = true
                        case Z_BUF_ERROR:
                            // No progress possible with what is left of this piece: the next one continues.
                            break
                        default:
                            throw GunzipError.zlib(result)
                        }
                        let count = outputPointer.count - Int(stream.avail_out)
                        if count > 0 {
                            crc = crc32(crc, outputPointer.baseAddress, uInt(count))
                        }
                        return count
                    }
                    if produced > 0 {
                        outputLength += UInt64(produced)
                        try write(Data(outputBuffer[0 ..< produced]))
                    } else if !ended && stream.avail_out > 0 {
                        // Input left but nothing came out and zlib wants more input.
                        break
                    }
                }
            }
            if ended && (offset - Int(stream.avail_in)) != deflateEnd {
                // The deflate stream ended before the trailer: more data follows (another member, or junk).
                throw GunzipError.lengthMismatch
            }
        }

        let trailer = [UInt8](try read(deflateEnd, Gunzip.trailerSize))
        guard trailer.count == Gunzip.trailerSize else {
            throw GunzipError.truncated
        }
        func littleEndian(_ start: Int) -> UInt32 {
            return UInt32(trailer[start]) | UInt32(trailer[start + 1]) << 8 | UInt32(trailer[start + 2]) << 16 | UInt32(trailer[start + 3]) << 24
        }
        guard littleEndian(0) == UInt32(crc) else {
            throw GunzipError.checksumMismatch
        }
        // ISIZE: the length modulo 2^32.
        guard littleEndian(4) == UInt32(truncatingIfNeeded: outputLength) else {
            throw GunzipError.lengthMismatch
        }
    }

    /// The header's length (RFC 1952: magic, deflate, flags, then the optional fields the flags name).
    private static func headerLength(_ bytes: Data) throws -> Int {
        let header = [UInt8](bytes)
        guard header.count >= 10, header[0] == 0x1f, header[1] == 0x8b, header[2] == 8 else {
            throw GunzipError.notGzip
        }
        let flags = header[3]
        var offset = 10
        if flags & 0x04 != 0 {
            // FEXTRA: a little-endian length, then that many bytes.
            guard header.count >= offset + 2 else {
                throw GunzipError.truncated
            }
            offset += 2 + (Int(header[offset]) | Int(header[offset + 1]) << 8)
        }
        for flag: UInt8 in [0x08, 0x10] where flags & flag != 0 {
            // FNAME, FCOMMENT: zero-terminated.
            guard let end = header[min(offset, header.count)...].firstIndex(of: 0) else {
                throw GunzipError.truncated
            }
            offset = end + 1
        }
        if flags & 0x02 != 0 {
            // FHCRC.
            offset += 2
        }
        guard offset <= header.count else {
            throw GunzipError.truncated
        }
        return offset
    }
}
