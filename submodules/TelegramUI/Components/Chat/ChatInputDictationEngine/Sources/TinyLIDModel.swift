import Foundation
import TinyLID

/// tinylid: which language mono 16 kHz speech is in, as a probability for each of the model's classes (v12: 15
/// languages, ISO 639-1 codes plus `yue`, and `other` for any language outside them; no silence class). A loaded model
/// is immutable: any thread, shared.
public final class TinyLIDModel {
    private let handle: OpaquePointer
    /// The model's classes, in its order.
    public let languages: [String]

    /// Nil when `data` is not a valid model file (the bytes are copied).
    public init?(data: Data) {
        let handle: OpaquePointer? = data.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else {
                return nil
            }
            return tinylid_load(base, raw.count)
        }
        guard let handle else {
            return nil
        }
        self.handle = handle
        var languages: [String] = []
        let count = tinylid_num_languages(handle)
        for i in 0 ..< count {
            if let name = tinylid_language(handle, i) {
                languages.append(String(cString: name))
            } else {
                languages.append("")
            }
        }
        self.languages = languages
    }

    deinit {
        tinylid_free(self.handle)
    }

    /// Probabilities by class for `samples` (16 kHz mono in -1...1; only the first 30 s are used). `exact`: padded to
    /// 30 s as in training, a fixed cost; otherwise only the real audio, faster for short clips. Empty when the audio is.
    public func predict(_ samples: [Float], exact: Bool) -> [String: Double] {
        guard !samples.isEmpty else {
            return [:]
        }
        var probabilities = [Float](repeating: 0.0, count: self.languages.count)
        let status = samples.withUnsafeBufferPointer { audio in
            probabilities.withUnsafeMutableBufferPointer { output in
                tinylid_predict(self.handle, audio.baseAddress, audio.count, 16000, exact ? 1 : 0, output.baseAddress)
            }
        }
        guard status == 0 else {
            return [:]
        }
        var result: [String: Double] = [:]
        for (index, language) in self.languages.enumerated() {
            result[language] = Double(probabilities[index])
        }
        return result
    }
}
