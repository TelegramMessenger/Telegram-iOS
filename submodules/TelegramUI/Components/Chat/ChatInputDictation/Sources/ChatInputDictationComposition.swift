import Foundation
import AccountContext

/// What a dictation puts in the composer, decided from values alone (no views, so it can be tested): its words go
/// after the text that was there, a space between the two, and the field is only ever the dictation's to change while
/// it still holds what the dictation last left in it.
public struct ChatInputDictationComposition {
    /// The composer before dictation; discarding restores it.
    public let initialState: ChatTextInputState
    /// Put between the text that was there and the dictated one.
    public let prefix: String

    public init(initialState: ChatTextInputState) {
        self.initialState = initialState
        if let last = initialState.content.plainText.unicodeScalars.last, !CharacterSet.whitespacesAndNewlines.contains(last) {
            self.prefix = " "
        } else {
            self.prefix = ""
        }
    }

    /// Where the dictated words start, in the field's flat text.
    public var transcriptLocation: Int {
        return (self.initialState.content.plainText as NSString).length + (self.prefix as NSString).length
    }

    public struct Written {
        /// The composer with the words in, the caret after them.
        public var state: ChatTextInputState
        /// The words as written (from `transcriptLocation`).
        public var text: String
        /// How many UTF-16 units at the end of `text` are still unsure: the word being spoken.
        public var volatileLength: Int
    }

    /// The composer with `transcript` in it.
    public func written(_ transcript: ChatInputDictationSession.Transcript) -> Written {
        var text = transcript.text
        while text.hasPrefix(" ") {
            text.removeFirst()
        }
        // Only the word being spoken reads as unsure; the rest of an unfinalized sentence rarely changes.
        var volatileTail = transcript.volatile
        if let space = volatileTail.rangeOfCharacter(from: .whitespacesAndNewlines, options: .backwards) {
            volatileTail = String(volatileTail[space.upperBound...])
        }
        let volatileLength = min((volatileTail as NSString).length, (text as NSString).length)

        let initialLength = (self.initialState.content.plainText as NSString).length
        let inserted = text.isEmpty ? "" : self.prefix + text
        let updatedState = self.initialState.replacingFlatRange(NSRange(location: initialLength, length: 0), with: inserted)
        let caret = initialLength + (inserted as NSString).length
        return Written(state: ChatTextInputState(content: updatedState.content, selectionRange: caret ..< caret), text: text, volatileLength: volatileLength)
    }

    /// What happens to the composer once the dictation has finished.
    public struct Ending: Equatable {
        /// The message goes as the field holds it.
        public var sends: Bool
        /// The field goes back to `initialState`.
        public var restoresInitialState: Bool
        /// The dictated words stay, as the dictation's (lit up once more, with the Enhance control offered for them).
        public var keepsDictatedText: Bool
    }

    /// `ownsField`: the field still holds what the dictation last left in it. `fieldText`: what it holds.
    public func ending(transcript: ChatInputDictationSession.Transcript, ownsField: Bool, sendsWhenFinished: Bool, fieldText: String) -> Ending {
        // Send goes with whatever the field holds, the text that was there before the dictation too.
        if sendsWhenFinished && !fieldText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return Ending(sends: true, restoresInitialState: false, keepsDictatedText: false)
        }
        // A field someone else has changed since is theirs: it is neither put back nor enhanced.
        let hasText = !transcript.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return Ending(sends: false, restoresInitialState: !hasText && ownsField, keepsDictatedText: hasText && ownsField)
    }
}
