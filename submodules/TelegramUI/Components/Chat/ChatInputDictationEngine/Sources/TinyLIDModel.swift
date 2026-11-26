import Foundation
import TinyLID

/// tinylid: which language mono 16 kHz speech is in, as a probability for each of the model's classes (the model's own
/// list: `dc720ee`'s 58 languages, ISO 639-1 codes, and `other` for any language outside them; v12 had 15; no silence
/// class). A loaded model is immutable: any thread, shared.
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

    /// `scores` (from `predict`) folded onto `languages` (`tinylid_restrict`, the guide's §6): a language outside them
    /// gives its probability to its most likely listed close language (Ukrainian with only "ru" listed counts as
    /// Russian; the groups are in the model file), else to `other`, so the result sums to 1 over `languages` and
    /// `other`. A code with subtags counts as its base ("uz-Cyrl" → "uz"). No languages: `scores` as they are. For the
    /// user's own speech only, never other people's.
    public func restricted(_ scores: [String: Double], to languages: [String]) -> [String: Double] {
        guard !scores.isEmpty else {
            return scores
        }
        let probabilities = self.languages.map { Float(scores[$0] ?? 0.0) }
        var output = [Float](repeating: 0.0, count: self.languages.count)
        let status = languages.joined(separator: ",").withCString { list in
            probabilities.withUnsafeBufferPointer { input in
                output.withUnsafeMutableBufferPointer { result in
                    tinylid_restrict(self.handle, input.baseAddress, list, result.baseAddress)
                }
            }
        }
        guard status == 0 else {
            return scores
        }
        var result: [String: Double] = [:]
        for (index, language) in self.languages.enumerated() {
            result[language] = Double(output[index])
        }
        return result
    }

    /// The one of `languages` that tinylid counts `language` as when only they are listed (`restricted`, the model
    /// file's close groups: Ukrainian with Russian listed): all of `language`'s probability lands on it. Nil when it
    /// goes to `other` (none of them is close), when `language` is listed itself, or when the model has no class for it.
    /// For `SpeechRouting.closeFolds` (the user, 2026-11-26).
    public func closeLanguage(of language: String, among languages: [String]) -> String? {
        guard !languages.contains(language), self.languages.contains(language) else {
            return nil
        }
        let folded = self.restricted([language: 1.0], to: languages)
        return languages.first(where: { (folded[$0] ?? 0.0) > 0.5 })
    }
}
