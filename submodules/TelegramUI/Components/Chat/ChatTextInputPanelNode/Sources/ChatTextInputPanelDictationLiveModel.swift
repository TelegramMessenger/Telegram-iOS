import Foundation
import ChatInputDictation

// What the live card (`ChatTextInputPanelDictationLive.swift`) decides from values alone, so that it can be tested.

/// The words of the transcript said inside `trimRange` (a word goes if its middle is outside), as segment indices; nil
/// when nothing is cut (no trim, or the recognizer gave no times).
func chatInputDictationKeptSegments(_ transcript: ChatInputDictationSession.Transcript, trimRange: Range<Double>?) -> Set<Int>? {
    guard let trimRange, !transcript.segments.isEmpty else {
        return nil
    }
    var kept = Set<Int>()
    for (index, segment) in transcript.segments.enumerated() {
        let middle = (segment.start + segment.end) * 0.5
        if middle >= trimRange.lowerBound && middle <= trimRange.upperBound {
            kept.insert(index)
        }
    }
    return kept.count == transcript.segments.count ? nil : kept
}

/// A transcript as the live card shows it: the text, and for each word shown (by its index in `segments`) its range in
/// it and the range of the word with what follows it up to the next word (its piece: what goes or comes with it).
struct ChatInputDictationLiveBuiltText: Equatable {
    var text: String
    var wordRanges: [Int: NSRange]
    var pieceRanges: [Int: NSRange]
}

/// The transcript with only the words in `kept` (all of them when nil). Leading spaces are dropped; a text that no
/// longer starts with its first word starts with a capital. A segment outside the text keeps its index (it is not
/// shown), so the indices stay those of `chatInputDictationKeptSegments`.
func chatInputDictationBuildText(_ transcript: ChatInputDictationSession.Transcript, kept: Set<Int>?) -> ChatInputDictationLiveBuiltText {
    let raw = transcript.text as NSString
    var lead = 0
    while lead < raw.length, let scalar = UnicodeScalar(raw.character(at: lead)), CharacterSet.whitespacesAndNewlines.contains(scalar) {
        lead += 1
    }
    // The words in the text, each with its own index (a stale one, past the text's end, is left out without moving the
    // others' indices).
    let segments = transcript.segments.enumerated().filter { $0.element.range.location >= lead && NSMaxRange($0.element.range) <= raw.length }
    guard let first = segments.first else {
        return ChatInputDictationLiveBuiltText(text: raw.substring(from: lead), wordRanges: [:], pieceRanges: [:])
    }
    var text = ""
    var length = 0
    var wordRanges: [Int: NSRange] = [:]
    var pieceRanges: [Int: NSRange] = [:]
    // Whatever comes before the first word stays.
    let head = raw.substring(with: NSRange(location: lead, length: first.element.range.location - lead))
    text += head
    length += (head as NSString).length
    var startsWithFirstWord = true
    var isFirstKept = true
    for (position, entry) in segments.enumerated() {
        let (index, segment) = entry
        let pieceEnd = position + 1 < segments.count ? max(segment.range.location, segments[position + 1].element.range.location) : raw.length
        guard kept?.contains(index) ?? true else {
            if isFirstKept {
                startsWithFirstWord = false
            }
            continue
        }
        isFirstKept = false
        let piece = raw.substring(with: NSRange(location: segment.range.location, length: pieceEnd - segment.range.location))
        let pieceLength = (piece as NSString).length
        wordRanges[index] = NSRange(location: length, length: segment.range.length)
        pieceRanges[index] = NSRange(location: length, length: pieceLength)
        text += piece
        length += pieceLength
    }
    if !startsWithFirstWord, head.isEmpty, let firstCharacter = text.first {
        let capital = firstCharacter.uppercased()
        if (capital as NSString).length == (String(firstCharacter) as NSString).length {
            text = capital + text.dropFirst()
        }
    }
    return ChatInputDictationLiveBuiltText(text: text, wordRanges: wordRanges, pieceRanges: pieceRanges)
}

/// What the trim handles keep of the transcript, as text.
func chatInputDictationKeptText(_ transcript: ChatInputDictationSession.Transcript, trimRange: Range<Double>?) -> String {
    return chatInputDictationBuildText(transcript, kept: chatInputDictationKeptSegments(transcript, trimRange: trimRange)).text.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// The part of a paused recording that goes on when it is resumed: `ManagedAudioRecorder.resume` trims its voice draft
/// to the trim handles only if they cut its end.
func chatInputDictationLiveResumeTrim(trimRange: Range<Double>?, draftDuration: Double?) -> Range<Double>? {
    guard let trimRange, let draftDuration, trimRange.upperBound < draftDuration - 0.01 else {
        return nil
    }
    return trimRange
}

/// What a tap on the recorder a paused recording goes on in has heard of the draft: the draft trimmed as that recorder
/// trims it. A recorder made from the draft (after Undo gave the draft back) holds the trim only if the handles moved
/// since (the chat gives it the trim then); one made when the recording is resumed holds none and keeps the whole draft.
func chatInputDictationLiveSeedRange(trimRange: Range<Double>?, draftDuration: Double?, trimReachedRecorder: Bool) -> Range<Double>? {
    guard trimReachedRecorder else {
        return nil
    }
    return chatInputDictationLiveResumeTrim(trimRange: trimRange, draftDuration: draftDuration)
}

/// The part of the recording the card's words are kept to once a paused recording goes on. None when the recorder
/// trimmed its draft (the handles cut its end: the tap was cut the same way, so what the recognizer hears is the trimmed
/// recording) or holds no trim (`trimReachedRecorder`, as `chatInputDictationLiveSeedRange`). A trim that cuts only the
/// start stays with the recorder (`ManagedAudioRecorder.resume` keeps it), so the words said before it stay off; it has
/// no end, the recording going on past the draft's.
func chatInputDictationLiveTrimAfterResume(trimRange: Range<Double>?, draftDuration: Double?, trimReachedRecorder: Bool) -> Range<Double>? {
    guard trimReachedRecorder, let trimRange, let draftDuration, chatInputDictationLiveResumeTrim(trimRange: trimRange, draftDuration: draftDuration) == nil, trimRange.lowerBound > 0.0 else {
        return nil
    }
    return trimRange.lowerBound ..< Double.infinity
}

/// `transcript` as a recording trimmed to `range` has it (`ChatInputDictationRecordingTap.cut`): the words said inside
/// it (as the trim handles keep them, the text as the card shows them), their times counted from the range's start.
func chatInputDictationLiveTranscript(_ transcript: ChatInputDictationSession.Transcript, keeping range: Range<Double>) -> ChatInputDictationSession.Transcript {
    let built = chatInputDictationBuildText(transcript, kept: chatInputDictationKeptSegments(transcript, trimRange: range))
    var segments: [ChatInputDictationSession.Transcript.Segment] = []
    for (index, segment) in transcript.segments.enumerated() {
        if let wordRange = built.wordRanges[index] {
            segments.append(ChatInputDictationSession.Transcript.Segment(range: wordRange, start: segment.start - range.lowerBound, end: segment.end - range.lowerBound))
        }
    }
    return ChatInputDictationSession.Transcript(finalized: built.text, volatile: "", segments: segments)
}

/// What Edit or Enhance takes into the field from the card, by the part of the recording its words are kept to
/// (`Live.trimRange`).
enum ChatInputDictationLiveTakeIn: Equatable {
    /// The recognizer goes on in the field (while it still runs), every word it writes there.
    case following
    /// The recognizer goes on in the field, the words said before `start` kept off: a resumed recording whose draft's
    /// start was cut (`chatInputDictationLiveTrimAfterResume`), its words still coming after it.
    case followingFrom(start: Double)
    /// The words the trim handles keep, finished: the recognizer stops (whatever it would still write is past the trim's
    /// end).
    case keptText
}

func chatInputDictationLiveTakeIn(trimRange: Range<Double>?) -> ChatInputDictationLiveTakeIn {
    guard let trimRange else {
        return .following
    }
    if trimRange.upperBound.isFinite {
        return .keptText
    }
    return .followingFrom(start: trimRange.lowerBound)
}

/// `transcript` without the words said before `start`, as the card shows it under a trim of the start alone: the text as
/// `chatInputDictationBuildText` builds it, the words' times as they were, and what the recognizer is still unsure of
/// still at its end.
func chatInputDictationLiveTranscript(_ transcript: ChatInputDictationSession.Transcript, from start: Double) -> ChatInputDictationSession.Transcript {
    guard let kept = chatInputDictationKeptSegments(transcript, trimRange: start ..< Double.infinity) else {
        // Nothing said before it (or no times to tell).
        return transcript
    }
    let built = chatInputDictationBuildText(transcript, kept: kept)
    var segments: [ChatInputDictationSession.Transcript.Segment] = []
    for (index, segment) in transcript.segments.enumerated() {
        if let wordRange = built.wordRanges[index] {
            segments.append(ChatInputDictationSession.Transcript.Segment(range: wordRange, start: segment.start, end: segment.end))
        }
    }
    // The words kept are the last ones: the unsure tail is still the text's end.
    let text = built.text as NSString
    let volatileLength = min((transcript.volatile as NSString).length, text.length)
    return ChatInputDictationSession.Transcript(finalized: text.substring(to: text.length - volatileLength), volatile: text.substring(from: text.length - volatileLength), segments: segments)
}

/// The card's transcript from a recognizer that heard the recording only from `heardFrom` on (seconds; the recording tap
/// keeps its last `ChatInputDictationRecordingTap.maximumDuration`, so one that starts over on a long recording misses
/// its beginning): the words written before (`earlier`, times in the same recording) for what was said before then, and
/// the recognizer's own (`heard`) from there on. An earlier word begun before the window is kept whole (the recognizer
/// heard its end at most), and what the recognizer wrote of it goes, a piece of it or the whole word again: its first
/// words that end where that word ends (give or take `chatInputDictationLiveSeamTolerance`), when that word reaches into
/// the window (of one that ended before it, the recognizer heard nothing). The recognizer starts its text as a
/// sentence: its first word goes on the earlier sentence in lowercase (`chatInputDictationContinuingSentence`), unless
/// that sentence ended, by the earlier text or by what the recognizer wrote of the word that went (its period is carried
/// over, also when all it wrote so far went). With nothing to keep (`heardFrom` 0, or `earlier` without times), `heard`
/// as it is.
///
/// The recording tap hands a recognizer that starts over the recording from a whole frame of the one before
/// (`ChatInputDictationRecordingTap`), so a word on the window's start begins or ends on it in both recognizers' times;
/// those are float32 (tinyasr's `spans`), a hair either side of it, so the window's start is told by half a frame.
func chatInputDictationLiveJoinedTranscript(earlier: ChatInputDictationSession.Transcript?, heard: ChatInputDictationSession.Transcript, heardFrom: Double) -> ChatInputDictationSession.Transcript {
    typealias Segment = ChatInputDictationSession.Transcript.Segment
    guard heardFrom > 0.0, let earlier, !earlier.segments.isEmpty else {
        return heard
    }
    let halfFrame = chatInputDictationLiveFrame * 0.5
    let earlierText = earlier.text as NSString
    // The earlier words begun before the window, from the first one on (one begun on its start the recognizer heard).
    let keptEarlier = Array(earlier.segments.prefix(while: { NSMaxRange($0.range) <= earlierText.length && $0.start < heardFrom - halfFrame }))
    guard let lastEarlier = keptEarlier.last else {
        return heard
    }
    // Up to the last of them with what follows it up to the next word (its punctuation), without the space.
    var headEnd = earlierText.length
    if keptEarlier.count < earlier.segments.count {
        headEnd = max(NSMaxRange(lastEarlier.range), min(earlierText.length, earlier.segments[keptEarlier.count].range.location))
    }
    var head = earlierText.substring(to: headEnd)
    while let last = head.unicodeScalars.last, CharacterSet.whitespacesAndNewlines.contains(last) {
        head.unicodeScalars.removeLast()
    }
    let heardText = heard.text as NSString
    // Not what the recognizer wrote of the last earlier word, if it heard any of it (the word ends past the window's
    // start): that ends with the word, where a word after it ends a frame or more later (tinyasr starts a word where the
    // one before it ends). Nor anything before the window.
    let reachesIntoWindow = lastEarlier.end > heardFrom + halfFrame
    let fragmentEnd = lastEarlier.end + chatInputDictationLiveSeamTolerance
    let keptHeard = heard.segments.drop(while: { (reachesIntoWindow && $0.end <= fragmentEnd) || ($0.start + $0.end) * 0.5 < heardFrom }).filter { NSMaxRange($0.range) <= heardText.length }
    guard let firstHeard = keptHeard.first else {
        // Nothing heard past them yet: a sentence what went of the recognizer's text ended ends after the earlier word.
        let _ = chatInputDictationCarrySentenceEnd(dropped: heardText as String, onto: &head)
        return ChatInputDictationSession.Transcript(finalized: head, volatile: "", segments: keptEarlier)
    }
    var tail = heardText.substring(from: firstHeard.range.location)
    // What went of the recognizer's text before its first word kept: a sentence it ended there ends after the earlier word.
    if !chatInputDictationCarrySentenceEnd(dropped: heardText.substring(to: firstHeard.range.location), onto: &head) && !chatInputDictationEndsSentence(head) {
        tail = chatInputDictationContinuingSentence(tail)
    }
    let text = head + " " + tail
    let offset = (head as NSString).length + 1 - firstHeard.range.location
    let segments = keptEarlier + keptHeard.map { Segment(range: NSRange(location: $0.range.location + offset, length: $0.range.length), start: $0.start, end: $0.end) }
    // What the recognizer is still unsure about is the end of its own part.
    let joined = text as NSString
    let volatileLength = min((heard.volatile as NSString).length, (tail as NSString).length)
    return ChatInputDictationSession.Transcript(finalized: joined.substring(to: joined.length - volatileLength), volatile: joined.substring(from: joined.length - volatileLength), segments: segments)
}

/// What became of a text sent from the live card over its voice draft, a moment after its send was pressed.
enum ChatInputDictationLiveSendOutcome: Equatable {
    /// The field emptied: the message went, and the voice draft with the text in its place can go.
    case sent
    /// The chat is still rewriting it to send it (AI Editor's "Always use in this chat"): wait.
    case pending
    /// The text is still in the field: the send was stopped (slow mode, a paid-message prompt, the schedule picker), and
    /// the voice is offered back.
    case kept
}

/// How long after a send from the card the chat may take to hand the message over (or empty the field) before the text
/// still in the field is taken as held by a prompt (a paid chat's confirmation, an alert): the lookups some sends make
/// first take a moment, the history's update that empties the field longer.
let chatInputDictationLiveSendStopWait: Double = 2.5

/// `isEnqueued`: the chat has taken the message to be sent (`ChatTextInputPanelNode.textMessageEnqueued`, past its
/// refusals), however late the field empties after. `isRefused`: the chat refused it when asked to send it
/// (`ChatTextInputPanelNode.textMessageRefused`: in slow mode, a text it would split in several, or one with a forward).
/// `isSlowMode`, `isScheduledMessages`: the chat refuses it before that (slow mode's tooltip) or asks for the time first
/// (a scheduled-messages chat). `waited`: seconds since the send was asked for, the chat not rewriting it meanwhile. A
/// send that is only slow is never taken for a stopped one before `chatInputDictationLiveSendStopWait`. A refusal is
/// believed over an emptied field (whatever emptied it, the message did not go), a send taken after it over the refusal.
func chatInputDictationLiveSendOutcome(fieldIsEmpty: Bool, isEnqueued: Bool, isRefused: Bool, isRewritingToSend: Bool, isSlowMode: Bool, isScheduledMessages: Bool, waited: Double) -> ChatInputDictationLiveSendOutcome {
    if isEnqueued {
        return .sent
    }
    if isRefused {
        return .kept
    }
    if fieldIsEmpty {
        return .sent
    }
    if isRewritingToSend {
        return .pending
    }
    if isSlowMode || isScheduledMessages || waited >= chatInputDictationLiveSendStopWait {
        return .kept
    }
    return .pending
}

/// tinyasr's frame, seconds: its word times are whole frames from the first sample it heard
/// (third-party/tinyasr/tinyasr/src/text.rs, `spans`).
let chatInputDictationLiveFrame: Double = 0.04

/// How far past the end of the last earlier word a word the restarted recognizer wrote may end and still be taken for
/// that word (a piece of it, or the whole word again) rather than the next one. tinyasr times words on 40 ms frames: a
/// word starts at its first emission less a fixed 0.32 s, never before the previous word's end, and ends at its last
/// emission's frame less the same, the previous word's end stretched to touch it across a gap of up to 120 ms. So a
/// piece of a word ends about with it, and the next word, starting there, ends a frame or more later (one frame before a
/// pause: "today,", "поэтому"); the restarted recognizer, which heard less of the word, times it a few frames apart
/// from the earlier one. Measured on the engine's clips (en, ru, uk; a recognizer started on the frames against one that
/// heard the whole clip, 290 seams, 184 with a word across the start; fix4-seam-measure.log in the dictation port's
/// ledger), by how far past that word's end they ended: of 56 pieces and twins, 50 at most a frame, 3 two frames, 3
/// three or four; of 167 next real words, none within a frame, 3 at two frames, 7 at three, the rest later. Dropping up
/// to a frame (this), no real word went and 6 twins stayed; up to two frames (0.1 before), 3 real words went and 3 twins
/// stayed. A twin left is a word written twice, there to be seen; a real word dropped is lost. Halfway between frames,
/// so that the times' float rounding never decides.
let chatInputDictationLiveSeamTolerance: Double = 0.06

/// What ends a sentence: the period, the question and exclamation marks and the ellipsis, in their Latin, CJK, Arabic and
/// Devanagari forms.
private let chatInputDictationSentenceEnds: Set<Character> = [".", "!", "?", "…", "。", "！", "？", "｡", "؟", "۔", "।", "॥"]
/// What ends a clause, which a sentence's end replaces: the comma, semicolon and colon, in their Latin, CJK and Arabic forms.
private let chatInputDictationClauseMarks: Set<Character> = [",", ";", ":", "，", "；", "：", "、", "،", "؛"]
/// What may follow it: closing quotes and brackets.
private let chatInputDictationClosingMarks: Set<Character> = ["\"", "'", "\u{201D}", "\u{2019}", "\u{00BB}", "\u{203A}", ")", "]", "\u{300D}", "\u{300F}", "\u{FF09}"]

/// The marks that end a sentence at the end of `text` (before closing quotes and brackets, and spaces), "" when none.
func chatInputDictationTrailingSentenceEnd(_ text: String) -> String {
    var characters = Substring(text.trimmingCharacters(in: .whitespacesAndNewlines))
    while let last = characters.last, chatInputDictationClosingMarks.contains(last) {
        characters.removeLast()
    }
    var marks = ""
    while let last = characters.last, chatInputDictationSentenceEnds.contains(last) {
        marks.insert(last, at: marks.startIndex)
        characters.removeLast()
    }
    return marks
}

/// What went of a recognizer's text at the seam (`dropped`, its piece of an earlier word) ended a sentence: so does
/// `head`, the earlier text up to that word, in place of a comma (or the like) it ends with, unless it ends one already.
/// Whether `dropped` ended a sentence (what follows keeps its capital).
func chatInputDictationCarrySentenceEnd(dropped: String, onto head: inout String) -> Bool {
    let droppedEnd = chatInputDictationTrailingSentenceEnd(dropped)
    guard !droppedEnd.isEmpty else {
        return false
    }
    if !chatInputDictationEndsSentence(head) {
        while let last = head.last, chatInputDictationClauseMarks.contains(last) {
            head.removeLast()
        }
        head += droppedEnd
    }
    return true
}

/// Whether what follows `text` starts a sentence: it ends one, or is empty.
func chatInputDictationEndsSentence(_ text: String) -> Bool {
    if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return true
    }
    return !chatInputDictationTrailingSentenceEnd(text).isEmpty
}

/// `text`, a recognizer's that goes on a sentence begun before it, without the capital it started with: not an acronym's
/// (its second letter a capital too), nor "I" (English's pronoun, alone or with an apostrophe). A proper name loses its
/// capital too: nothing tells it apart.
func chatInputDictationContinuingSentence(_ text: String) -> String {
    guard let first = text.first, first.isLetter, first.isUppercase else {
        return text
    }
    let rest = text.dropFirst()
    if let second = rest.first, second.isUppercase {
        return text
    }
    if first == "I", !(rest.first?.isLetter ?? false) {
        return text
    }
    let lowered = String(first).lowercased()
    // The words' ranges in the text after it stay where they are.
    guard (lowered as NSString).length == (String(first) as NSString).length else {
        return text
    }
    return lowered + rest
}

/// Where a selection in the field's text `old` is once the text is `new` (UTF-16): in what the two share at the start it
/// stays, in what they share at the end it moves with it, and inside what changed it goes to the end of the new text
/// there (at its start it stays before it).
func chatInputDictationMapSelection(_ selection: Range<Int>, from old: String, to new: String) -> Range<Int> {
    let oldText = old as NSString
    let newText = new as NSString
    let oldLength = oldText.length
    let newLength = newText.length
    let limit = min(oldLength, newLength)
    var prefix = 0
    while prefix < limit && oldText.character(at: prefix) == newText.character(at: prefix) {
        prefix += 1
    }
    var suffix = 0
    while suffix < limit - prefix && oldText.character(at: oldLength - 1 - suffix) == newText.character(at: newLength - 1 - suffix) {
        suffix += 1
    }
    let oldChangeEnd = oldLength - suffix
    let newChangeEnd = newLength - suffix
    func map(_ position: Int) -> Int {
        let position = max(0, min(oldLength, position))
        if position < prefix || (position == prefix && prefix < oldChangeEnd) {
            return position
        }
        if position >= oldChangeEnd {
            return position + (newLength - oldLength)
        }
        return newChangeEnd
    }
    let lower = map(selection.lowerBound)
    return lower ..< max(lower, map(selection.upperBound))
}

/// Whether a transcript from a recognizer hearing a paused recording again from its start still waits behind the text
/// shown before it went on (`heldWordCount` words; nil: nothing held), rather than replacing it: until it has as many
/// words, unless it is the recognizer's last.
func chatInputDictationLiveHoldsText(heldWordCount: Int?, text: String, isFinal: Bool) -> Bool {
    guard let heldWordCount, !isFinal else {
        return false
    }
    return chatInputDictationWordCount(text) < heldWordCount
}

/// How a text held behind the text shown comes in once it is let go (the card's `heldText` over a resumed recording, the
/// field's `heldWordCount` after one was taken in): as a whole (true: laid out at once, the old text fading out over it,
/// as the stand-in's hand-over is) or as dictated words (false: the text effect brings in every word from the first
/// difference on). As a whole when a replacement was held meanwhile (`replacesText`: Apple's stand-in's text giving way
/// to the pack's), or when it parts from the text shown before that text's last word: typed in, the words shown would go
/// and come back (tinyasr's text over Apple's after Record more). One that only grows, or changes only its last word
/// (still unsure), comes in as dictated words do; with nothing shown, a first burst types in.
func chatInputDictationLiveReleaseReplacesText(shownText: String, text: String, replacesText: Bool) -> Bool {
    let shownWords = shownText.split(whereSeparator: { $0.isWhitespace || $0.isNewline })
    guard !shownWords.isEmpty else {
        return false
    }
    if replacesText {
        return true
    }
    let words = text.split(whereSeparator: { $0.isWhitespace || $0.isNewline })
    return !words.starts(with: shownWords.dropLast())
}

/// How an update of the live card's text comes in against its hold over a resumed recording (`showLiveTranscript`):
/// nil while it is still held (`heldWordCount` words held, `chatInputDictationLiveHoldsText`); else whether it comes in
/// as a whole. Let go over the text shown, the release rule decides (`chatInputDictationLiveReleaseReplacesText`): at
/// the hold's end, and at the first update after the hold's timer let it go with nothing caught up yet
/// (`releasedByTimer`), which as an ordinary update would be typed in from the first difference, its words going and
/// coming back (the review of stand-in fix pass 2, M2). Any other update comes in as `replacesText` says.
func chatInputDictationLiveUpdateReplacesText(heldWordCount: Int?, releasedByTimer: Bool, shownText: String, text: String, isFinal: Bool, replacesText: Bool) -> Bool? {
    if chatInputDictationLiveHoldsText(heldWordCount: heldWordCount, text: text, isFinal: isFinal) {
        return nil
    }
    if heldWordCount != nil || releasedByTimer {
        return chatInputDictationLiveReleaseReplacesText(shownText: shownText, text: text, replacesText: replacesText)
    }
    return replacesText
}

/// How long the text shown before a paused recording went on stays (from the recognizer's `started`) while the
/// recognizer, hearing the recording again from its start, catches up with it. `heardDuration`: what it has to hear
/// again, in seconds. tinyasr replays at a real-time factor of about 0.1 on a Mac's simulator; unmeasured on a phone,
/// hence 0.3, and at most 20 s.
func chatInputDictationLiveHoldDuration(heardDuration: Double?) -> Double {
    return min(20.0, 2.0 + 0.3 * max(0.0, heardDuration ?? 0.0))
}

/// A row of the live card's language menu: a locale identifier, and whether it is the one the card is heard in.
struct ChatInputDictationLanguageMenuItem: Equatable {
    var identifier: String
    var isChecked: Bool
}

/// The live card's language menu: the dictation's candidates, the remembered language (it starts the dictation but is
/// no candidate: once tinylid moves away it can be picked back, the review of phase 3), then the language heard (tinylid
/// can find one outside them) and the one picked, one row per language, only languages dictation writes
/// (`transcribed`, when known). The check is on the language heard, else the one picked, else the first candidate.
func chatInputDictationLanguageMenu(candidates: [String], remembered: String? = nil, picked: String?, heard: String?, transcribed: [String]) -> [ChatInputDictationLanguageMenuItem] {
    var identifiers: [String] = []
    for identifier in candidates + [remembered, heard, picked].compactMap({ $0 }) {
        if !transcribed.isEmpty && !transcribed.contains(where: { ChatInputDictationLanguages.isSameLanguage($0, identifier) }) {
            continue
        }
        if identifiers.contains(where: { ChatInputDictationLanguages.isSameLanguage($0, identifier) }) {
            continue
        }
        identifiers.append(identifier)
    }
    let checked = heard ?? picked ?? identifiers.first
    var hasChecked = false
    return identifiers.map { identifier in
        let isChecked = !hasChecked && checked.map { ChatInputDictationLanguages.isSameLanguage($0, identifier) } == true
        if isChecked {
            hasChecked = true
        }
        return ChatInputDictationLanguageMenuItem(identifier: identifier, isChecked: isChecked)
    }
}

/// Whether a locked recording is written out live now: not while a card is up, not for a recording that goes on from a
/// voice draft no card heard (`resumesUnheardDraft`), and not again for a recording whose card has gone while it goes on
/// (its session failed, or its text was taken): a new card would fail or repeat the same way, layout after layout.
func chatInputDictationLiveStarts(isLocked: Bool, hasCard: Bool, resumesUnheardDraft: Bool, cardEndedForRecorder: Bool) -> Bool {
    return isLocked && !hasCard && !resumesUnheardDraft && !cardEndedForRecorder
}

/// The user, 2026-11-26: in a chat whose user doesn't accept voice messages the mic is greyed, and a tap says why; where
/// the composer can dictate, a long press starts a pinned recording whose words the live card writes out, for a text.
func chatInputDictationRecordsWhileVoiceForbidden(voiceMessagesAvailable: Bool, canDictate: Bool) -> Bool {
    return !voiceMessagesAvailable && canDictate
}

/// Whether a voice recording (locked, or its draft) offers send once: in a private chat with another user, not a bot,
/// without paid messages, and only where the user accepts voice messages (issue #360): where they don't, the only
/// recording is dictation's (`chatInputDictationRecordsWhileVoiceForbidden`), whose voice is never sent.
func chatInputRecordingOffersViewOnce(isOtherUser: Bool, isBot: Bool, paysForMessages: Bool, voiceMessagesAvailable: Bool) -> Bool {
    return isOtherUser && !isBot && !paysForMessages && voiceMessagesAvailable
}

/// A way out of such a recording: the stop (or pause) button, or the send arrow.
enum ChatInputDictationForbiddenVoiceExit {
    case stop
    case send
}

enum ChatInputDictationForbiddenVoiceAction: Equatable {
    /// The card's text goes down into the field; the audio is thrown away.
    case takeIntoField
    /// The text is sent (never the voice).
    case sendText
    /// Nothing was heard: the recording goes, and the card with it.
    case discard
    /// Nothing written yet, the recognizer still on it: the recording goes, and the card waits for its last word (text
    /// into the field, or none: dismissed, `chatInputDictationLiveFinalAction`).
    case awaitText
}

/// What a way out of a recording in a chat that doesn't accept voice does (the user, 2026-11-26: "The text drops into
/// the message field and the audio is thrown away"). `isHearing`: the card's recognizer is still on it, so speech it
/// hasn't written yet (its latency, its model still downloading) is waited for (the review of 38914d642c): its text goes
/// into the field, or with none the recording is simply dismissed (the user, 2026-11-26); the send arrow can't send words
/// not written yet, so they wait too. Nothing heard and nothing coming: discarded.
func chatInputDictationForbiddenVoiceAction(_ exit: ChatInputDictationForbiddenVoiceExit, hasText: Bool, isHearing: Bool) -> ChatInputDictationForbiddenVoiceAction {
    guard hasText else {
        return isHearing ? .awaitText : .discard
    }
    switch exit {
    case .stop:
        return .takeIntoField
    case .send:
        return .sendText
    }
}

enum ChatInputDictationLiveFinalAction: Equatable {
    /// No text: no recognized-text UI (over a voice draft, the draft keeps its own controls).
    case endCard
    /// A card waiting to go into the field (a chat that doesn't accept voice): its text goes there.
    case takeIntoField
    case keepCard
}

/// The card's recognizer has said its last word (the user, 2026-11-26: "if we recognized no text or only whitespace,
/// then there should be no recognized-text UI"). `hasText`: anything but whitespace, held text included.
func chatInputDictationLiveFinalAction(hasText: Bool, awaitsText: Bool) -> ChatInputDictationLiveFinalAction {
    guard hasText else {
        return .endCard
    }
    return awaitsText ? .takeIntoField : .keepCard
}

/// What a failed dictation says.
func chatInputDictationFailureText(_ failure: ChatInputDictationSession.Failure, speechDenied: String, unavailable: String, generic: String) -> String {
    switch failure {
    case .speechDenied:
        return speechDenied
    case .unavailable:
        return unavailable
    case .generic:
        return generic
    }
}

/// How many words `text` has: runs between whitespace.
func chatInputDictationWordCount(_ text: String) -> Int {
    return text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
}
