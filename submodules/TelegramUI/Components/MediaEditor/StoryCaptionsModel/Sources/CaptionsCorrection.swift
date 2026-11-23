import Foundation

/// The words after the user corrected the one at `index` to `text`: the text is trimmed, an empty result removes the
/// word, and otherwise only the word's text changes (its timing stays, also when the correction is several words).
public func captionsApplyingCorrection(_ words: [CaptionWord], at index: Int, text: String) -> [CaptionWord] {
    guard index >= 0 && index < words.count else {
        return words
    }
    var result = words
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty {
        result.remove(at: index)
    } else {
        result[index].text = trimmed
    }
    return result
}
