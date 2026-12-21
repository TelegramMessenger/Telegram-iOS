import Foundation

/// tinylid's model file (`TLID` v1, read as `third-party/tinylid/tinylid/src/lib.rs`'s `Model::from_bytes` reads it),
/// for the GPU: the shapes, and each tensor's place in the file (nothing is copied; the 4-bit matrices stay the file's
/// codes and scales, which `dequant_w` expands per product). Nil for a file tinylid would refuse, or one whose vectors
/// aren't f32 (the shipped file's are; the GPU path needs them so).
public struct TinyLIDTensors {
    public struct Matrix {
        public let rows: Int
        public let cols: Int
        /// 0: f32 (`floatsOffset`); 1: 4-bit, an fp16 scale per `group` values (`scalesOffset`, then `codesOffset`).
        public let kind: Int
        public let group: Int
        public let scalesOffset: Int
        public let codesOffset: Int
        public let floatsOffset: Int
    }

    public let melBins: Int
    public let width: Int
    public let heads: Int
    public let layers: Int
    public let classes: Int
    public let feedForward: [Int]
    /// By `lib.rs`'s names: `conv1`, `conv2`, `l{i}.q` / `.k` / `.v` / `.o` / `.fc1` / `.fc2`, `pool`, `head`.
    public let matrices: [String: Matrix]
    /// f32 vectors: `conv1_b`, `conv2_b`, `l{i}.ln1_w` / `.ln1_b` / `.q_b` / `.v_b` / `.o_b` / `.ln2_w` / `.ln2_b` /
    /// `.fc1_b` / `.fc2_b`, `ln_out_w`, `ln_out_b`, `pool_b`, `norm_w`, `norm_b`, `head_b`.
    public let vectors: [String: (offset: Int, count: Int)]
    /// Where the parse ended: the file's length (tinylid refuses trailing bytes).
    public let parsedBytes: Int

    /// The mel filters' bins (`N_FFT / 2 + 1`).
    private static let bins = 201

    public init?(data: Data) {
        let parsed: TinyLIDTensors? = data.withUnsafeBytes { raw -> TinyLIDTensors? in
            var reader = Reader(bytes: raw)
            return TinyLIDTensors(reader: &reader)
        }
        guard let parsed else {
            return nil
        }
        self = parsed
    }

    private init?(reader r: inout Reader) {
        guard r.take(4).map({ Array($0) }) == Array("TLID".utf8), r.u32() == 1 else {
            return nil
        }
        guard let melBins = r.u32(), let width = r.u32(), let heads = r.u32(), let layers = r.u32(), let classes = r.u32() else {
            return nil
        }
        guard heads > 0, width % heads == 0, width % 2 == 0, layers <= 64, (1 ... 1024).contains(melBins), width <= 8192, classes <= 4096 else {
            return nil
        }
        var feedForward: [Int] = []
        for _ in 0 ..< layers {
            guard let size = r.u32(), size <= 65536 else {
                return nil
            }
            feedForward.append(size)
        }
        for _ in 0 ..< classes {
            guard let length = r.u8(), r.take(Int(length)) != nil else {
                return nil
            }
        }
        // mel_filters: raw f32, no kind or shape (the mel is tinylid's, on the CPU)
        guard r.take(melBins * TinyLIDTensors.bins * 4) != nil else {
            return nil
        }
        var matrices: [String: Matrix] = [:]
        var vectors: [String: (offset: Int, count: Int)] = [:]
        func matrix(_ name: String, _ rows: Int, _ cols: Int) -> Bool {
            guard let read = r.matrix(rows, cols) else {
                return false
            }
            matrices[name] = read
            return true
        }
        func vector(_ name: String, _ count: Int) -> Bool {
            guard let read = r.matrix(count, 1), read.kind == 0 else {
                return false
            }
            vectors[name] = (read.floatsOffset, count)
            return true
        }
        let d = width
        guard matrix("conv1", d, melBins * 3), vector("conv1_b", d), matrix("conv2", d, d * 3), vector("conv2_b", d) else {
            return nil
        }
        for (i, f) in feedForward.enumerated() {
            let l = "l\(i)."
            guard vector(l + "ln1_w", d), vector(l + "ln1_b", d),
                  matrix(l + "q", d, d), vector(l + "q_b", d),
                  matrix(l + "k", d, d),
                  matrix(l + "v", d, d), vector(l + "v_b", d),
                  matrix(l + "o", d, d), vector(l + "o_b", d),
                  vector(l + "ln2_w", d), vector(l + "ln2_b", d),
                  matrix(l + "fc1", f, d), vector(l + "fc1_b", f),
                  matrix(l + "fc2", d, f), vector(l + "fc2_b", d) else {
                return nil
            }
        }
        guard vector("ln_out_w", d), vector("ln_out_b", d), matrix("pool", 1, d), vector("pool_b", 1),
              vector("norm_w", d), vector("norm_b", d), matrix("head", classes, d), vector("head_b", classes) else {
            return nil
        }
        guard r.position == r.count else {
            return nil
        }
        self.melBins = melBins
        self.width = width
        self.heads = heads
        self.layers = layers
        self.classes = classes
        self.feedForward = feedForward
        self.matrices = matrices
        self.vectors = vectors
        self.parsedBytes = r.position
    }

    /// Little-endian reads over the file, refusing to run past its end.
    private struct Reader {
        let bytes: UnsafeRawBufferPointer
        var position = 0

        var count: Int {
            return self.bytes.count
        }

        init(bytes: UnsafeRawBufferPointer) {
            self.bytes = bytes
        }

        mutating func take(_ n: Int) -> UnsafeRawBufferPointer? {
            guard n >= 0, n <= self.bytes.count - self.position else {
                return nil
            }
            let slice = UnsafeRawBufferPointer(rebasing: self.bytes[self.position ..< self.position + n])
            self.position += n
            return slice
        }

        mutating func u8() -> UInt8? {
            return self.take(1)?[0]
        }

        mutating func u32() -> Int? {
            guard let b = self.take(4) else {
                return nil
            }
            return Int(UInt32(b[0]) | UInt32(b[1]) << 8 | UInt32(b[2]) << 16 | UInt32(b[3]) << 24)
        }

        /// A tensor as `Reader::mat` reads one: its kind, its shape (which must be the one expected), then f32 values,
        /// or a group, the fp16 scales and the nibbles.
        mutating func matrix(_ rows: Int, _ cols: Int) -> Matrix? {
            guard let kind = self.u8(), self.u32() == rows, self.u32() == cols else {
                return nil
            }
            let n = rows * cols
            switch kind {
            case 0:
                let at = self.position
                guard self.take(n * 4) != nil else {
                    return nil
                }
                return Matrix(rows: rows, cols: cols, kind: 0, group: 0, scalesOffset: 0, codesOffset: 0, floatsOffset: at)
            case 1:
                guard let group = self.u32(), group > 0, n % group == 0, n % 2 == 0 else {
                    return nil
                }
                let scales = self.position
                guard self.take(n / group * 2) != nil else {
                    return nil
                }
                let codes = self.position
                guard self.take(n / 2) != nil else {
                    return nil
                }
                return Matrix(rows: rows, cols: cols, kind: 1, group: group, scalesOffset: scales, codesOffset: codes, floatsOffset: 0)
            default:
                return nil
            }
        }
    }
}
