import Foundation

/// tinyasr's model file (`.tzf`, TZF1 to TZF7) read as its `Tensors::parse` reads it: the settings, then each tensor's
/// place in the file (floats, or int4/int8 codes with one scale per `group` values of a row); the pieces after them
/// are not read. The file is memory-mapped and kept, so the GPU can read the codes where they are.
public final class TZFTensors {
    public enum ReadError: Error, Equatable {
        case notAModelFile
        case truncated
        case malformed(String)
        case missing(String)
    }

    /// A tensor's place in the file: its dims, and for codes their width, group and padded row (in values), and
    /// whether the scales are fp16; byte offsets from the file's start.
    public struct Tensor: Equatable {
        public let dims: [Int]
        public let integer: Bool
        public let bits: Int
        public let group: Int
        public let row: Int
        public let f16Scale: Bool
        public let dataAt: Int
        public let scaleAt: Int

        public var count: Int {
            return self.dims.reduce(1, *)
        }
    }

    /// The whole file (mapped when read from a URL).
    public let data: Data
    /// The model's integer settings.
    public let cfg: [String: Int]
    /// The model's text settings (TZF3 on: the languages, the writing rules, TZF7's VAD thresholds, an `arch`).
    public let text: [String: String]
    public let tensors: [String: Tensor]

    /// A Zapformer model (tinyasr 9, `arch` 1, as `Model::from_weights` tells it): another encoder than the
    /// Zipformer2 the GPU runs.
    public var isZapformer: Bool {
        return self.cfg["arch"] == 1 || self.text["arch"] == "zapformer"
    }

    public convenience init(url: URL) throws {
        try self.init(data: try Data(contentsOf: url, options: .alwaysMapped))
    }

    public init(data: Data) throws {
        self.data = data
        (self.cfg, self.text, self.tensors) = try data.withUnsafeBytes { bytes in
            var reader = Reader(bytes: bytes)
            return try reader.parse()
        }
    }

    public func dims(_ name: String) throws -> [Int] {
        return try self.tensor(name).dims
    }

    /// The tensor's values, row-major in its own dims (integer rows' padding dropped).
    public func floats(_ name: String) throws -> [Float] {
        let t = try self.tensor(name)
        let n = t.count
        return self.data.withUnsafeBytes { raw -> [Float] in
            let base = raw.baseAddress!
            if !t.integer {
                return [Float](unsafeUninitializedCapacity: n) { buffer, count in
                    UnsafeMutableRawPointer(buffer.baseAddress!).copyMemory(from: base + t.dataAt, byteCount: n * 4)
                    count = n
                }
            }
            let rows = t.dims[0], k = n / rows
            return [Float](unsafeUninitializedCapacity: n) { buffer, count in
                for r in 0 ..< rows {
                    TZFTensors.dequantizeRow(t, base: base, row: r, k: k) { c, value in
                        buffer[r * k + c] = value
                    }
                }
                count = n
            }
        }
    }

    /// The tensor's values as fp16, written into `dst` (rows x k): one pass, no intermediate arrays; safe to call for
    /// different tensors at once.
    public func dequantF16(_ name: String, into dst: UnsafeMutablePointer<Float16>) throws {
        let t = try self.tensor(name)
        let n = t.count
        self.data.withUnsafeBytes { raw in
            let base = raw.baseAddress!
            if !t.integer {
                for i in 0 ..< n {
                    dst[i] = Float16(base.loadUnaligned(fromByteOffset: t.dataAt + i * 4, as: Float.self))
                }
                return
            }
            let rows = t.dims[0], k = n / rows
            for r in 0 ..< rows {
                let o = dst + r * k
                TZFTensors.dequantizeRow(t, base: base, row: r, k: k) { c, value in
                    o[c] = Float16(value)
                }
            }
        }
    }

    private func tensor(_ name: String) throws -> Tensor {
        guard let t = self.tensors[name] else {
            throw ReadError.missing(name)
        }
        return t
    }

    /// Row `r` of an integer tensor, value by value: code times its group's scale (int8: a byte each; int4: two a
    /// byte, low nibble first, value - 8).
    @inline(__always)
    private static func dequantizeRow(_ t: Tensor, base: UnsafeRawPointer, row r: Int, k: Int, _ write: (Int, Float) -> Void) {
        let groupsPerRow = t.row / t.group
        let codes = (base + t.dataAt).assumingMemoryBound(to: UInt8.self)
        var c = 0
        while c < k {
            let si = r * groupsPerRow + c / t.group
            let scale: Float = t.f16Scale
                ? Float(base.loadUnaligned(fromByteOffset: t.scaleAt + si * 2, as: Float16.self))
                : base.loadUnaligned(fromByteOffset: t.scaleAt + si * 4, as: Float.self)
            let end = min(k, (c / t.group + 1) * t.group)
            if t.bits == 8 {
                for cc in c ..< end {
                    write(cc, Float(Int8(bitPattern: codes[r * t.row + cc])) * scale)
                }
            } else {
                for cc in c ..< end {
                    let i = r * t.row + cc
                    let b = codes[i / 2]
                    write(cc, Float(Int(i % 2 == 0 ? b & 15 : b >> 4) - 8) * scale)
                }
            }
            c = end
        }
    }
}

/// The parse, over the file's bytes; every length is checked against the file's end.
private struct Reader {
    let bytes: UnsafeRawBufferPointer
    var p = 0

    init(bytes: UnsafeRawBufferPointer) {
        self.bytes = bytes
    }

    mutating func parse() throws -> ([String: Int], [String: String], [String: TZFTensors.Tensor]) {
        guard self.bytes.count >= 4 else {
            throw TZFTensors.ReadError.notAModelFile
        }
        let magic = String(decoding: try self.take(4), as: UTF8.self)
        guard ["TZF1", "TZF2", "TZF3", "TZF4", "TZF5", "TZF6", "TZF7"].contains(magic) else {
            throw TZFTensors.ReadError.notAModelFile
        }
        let v2 = magic != "TZF1", v3 = v2 && magic != "TZF2"
        var cfg: [String: Int] = [:]
        for _ in 0 ..< (try self.u32()) {
            let key = try self.string()
            cfg[key] = try self.i32()
        }
        var text: [String: String] = [:]
        if v3 {
            for _ in 0 ..< (try self.u32()) {
                let key = try self.string()
                text[key] = try self.string()
            }
        }
        var tensors: [String: TZFTensors.Tensor] = [:]
        for _ in 0 ..< (try self.u32()) {
            let name = try self.string()
            let integer = (v2 ? try self.u8() : 0) == 1
            let nd = try self.u8()
            var dims: [Int] = []
            var n = 1
            for _ in 0 ..< nd {
                let d = try self.u32()
                let (product, overflow) = n.multipliedReportingOverflow(by: d)
                guard !overflow, product <= Int(Int32.max) else {
                    throw TZFTensors.ReadError.malformed(name)
                }
                dims.append(d)
                n = product
            }
            if !integer {
                self.align4()
                tensors[name] = TZFTensors.Tensor(dims: dims, integer: false, bits: 32, group: 0, row: 0, f16Scale: false, dataAt: self.p, scaleAt: 0)
                try self.skip(n * 4)
                continue
            }
            let bits = try self.u8(), group = try self.u32(), scaleType = try self.u8()
            // as tinyasr refuses them: no row dimension, no values, no group, another width
            guard nd >= 1, n > 0, group > 0, bits == 4 || bits == 8 else {
                throw TZFTensors.ReadError.malformed(name)
            }
            self.align4()
            let rows = dims[0]
            let row = ((n / rows) + group - 1) / group * group
            let total = rows * row
            let dataAt = self.p
            try self.skip(bits == 8 ? total : (total + 1) / 2)
            self.align4()
            let scaleAt = self.p
            try self.skip((total / group) * (scaleType == 1 ? 2 : 4))
            tensors[name] = TZFTensors.Tensor(dims: dims, integer: true, bits: bits, group: group, row: row, f16Scale: scaleType == 1, dataAt: dataAt, scaleAt: scaleAt)
        }
        return (cfg, text, tensors)
    }

    mutating func take(_ n: Int) throws -> UnsafeRawBufferPointer {
        guard n >= 0, self.p <= self.bytes.count, n <= self.bytes.count - self.p else {
            throw TZFTensors.ReadError.truncated
        }
        defer {
            self.p += n
        }
        return UnsafeRawBufferPointer(rebasing: self.bytes[self.p ..< self.p + n])
    }

    mutating func skip(_ n: Int) throws {
        _ = try self.take(n)
    }

    mutating func u8() throws -> Int {
        return Int(try self.take(1)[0])
    }

    mutating func u16() throws -> Int {
        let b = try self.take(2)
        return Int(b[0]) | Int(b[1]) << 8
    }

    mutating func u32() throws -> Int {
        return Int(UInt32(littleEndian: try self.take(4).loadUnaligned(as: UInt32.self)))
    }

    mutating func i32() throws -> Int {
        return Int(Int32(littleEndian: try self.take(4).loadUnaligned(as: Int32.self)))
    }

    mutating func string() throws -> String {
        return String(decoding: try self.take(try self.u16()), as: UTF8.self)
    }

    mutating func align4() {
        self.p += (4 - self.p % 4) % 4
    }
}
