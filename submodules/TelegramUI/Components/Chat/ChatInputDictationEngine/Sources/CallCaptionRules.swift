import Foundation

/// When a group call's speaker counts as speaking (the speech guide's §8.4): a session opens on a chunk whose RMS reaches
/// about −38 dBFS, starts with the half second before it, and closes after 6 s of silence; at most 4 run at once.
public enum CallCaptionGate {
    /// 400 in PCM16.
    public static let openRMS: Float = 400.0 / 32768.0
    public static let preRollSeconds = 0.5
    public static let closeAfterSilenceSeconds = 6.0
    public static let maximumSessions = 4

    public static func isSpeech(_ chunk: [Float]) -> Bool {
        if chunk.isEmpty {
            return false
        }
        var sum: Float = 0.0
        for sample in chunk {
            sum += sample * sample
        }
        return (sum / Float(chunk.count)).squareRoot() >= CallCaptionGate.openRMS
    }
}

/// Where a caption ends (§8.4): tinyasr's end of turn above 0.5, a 1.6 s pause the end-of-turn head let through, or a
/// caption past 180 characters.
public enum CallCaptionSentence {
    public static let endOfTurnProbability = 0.5
    public static let pauseSeconds = 1.6
    public static let maximumCharacters = 180
}

/// When one speaker's sentence ends, as Android's captions decide it (`DictationAsr.Stream.handle` and
/// `LiveCaptions.Speaker`): only once none of its words is open. An end of turn that comes while words are open waits
/// for them (the words heard meanwhile join the sentence); a pause past 1.6 s, or a sentence past 180 characters, ends
/// it once its words are all settled, whole.
public struct CallCaptionSentenceEnd {
    /// tinyasr's end of turn came while words were open.
    public private(set) var isEndOfTurnPending = false
    /// The sentence's last text had no open words.
    public private(set) var isSettled = true
    /// The sentence reads something.
    public private(set) var hasText = false

    public init() {
    }

    /// A push's text (the sentence's words so far), and whether the push's events had an end of turn above 0.5: whether
    /// the sentence ends with it. Only a push with events counts (one with none changes nothing, as Android's).
    public mutating func noteText(_ transcript: DictationTranscript, endOfTurn: Bool) -> Bool {
        let endOfTurn = self.isEndOfTurnPending || endOfTurn
        self.isSettled = transcript.volatile.isEmpty
        self.hasText = !transcript.text.isEmpty
        self.isEndOfTurnPending = endOfTurn && !self.isSettled
        guard self.isSettled, self.hasText else {
            return false
        }
        // Android counts Java's characters (UTF-16 units) of the trimmed text.
        return endOfTurn || transcript.finalized.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count > CallCaptionSentence.maximumCharacters
    }

    /// Whether `quiet` seconds since the speaker's last voiced chunk end the sentence.
    public func pauseEnds(quiet: Double) -> Bool {
        return quiet > CallCaptionSentence.pauseSeconds && self.isSettled && self.hasText
    }
}

/// When tinylid hears one speaker's session (§8.4): at 1, 2, 5, 10 and 20 s of speech (what `SpeechTrim` keeps of the
/// session, as Android's `speechMs`), and after an unsure verdict again after each 0.5 s more audio that brought more
/// speech (in a pause it would hear what it heard); never after 60 s of
/// the session's audio (Android keeps no more of a speech for tinylid), nor after a sure verdict at the 20 s check. Done,
/// the session's audio for tinylid is let go.
public struct CallCaptionIdentificationSchedule {
    public static let checkpoints: [Double] = [1.0, 2.0, 5.0, 10.0, 20.0]
    public static let recheckSeconds = 0.5
    public static let giveUpAudioSeconds = 60.0

    private var nextCheckpoint = 0
    /// After an unsure verdict: the audio at which to check again.
    private var recheckAtAudio: Double?
    private var lastAudio: Double = 0.0
    /// The speech the last check heard.
    private var lastSpeech: Double = 0.0
    public private(set) var isDone = false

    public init() {
    }

    public mutating func shouldIdentify(speechSeconds: Double, audioSeconds: Double) -> Bool {
        if self.isDone {
            return false
        }
        if audioSeconds >= CallCaptionIdentificationSchedule.giveUpAudioSeconds {
            self.isDone = true
            return false
        }
        if let recheckAtAudio = self.recheckAtAudio {
            if audioSeconds >= recheckAtAudio && speechSeconds > self.lastSpeech {
                self.lastAudio = audioSeconds
                self.lastSpeech = speechSeconds
                return true
            }
        }
        guard self.nextCheckpoint < CallCaptionIdentificationSchedule.checkpoints.count else {
            return false
        }
        if speechSeconds >= CallCaptionIdentificationSchedule.checkpoints[self.nextCheckpoint] {
            while self.nextCheckpoint < CallCaptionIdentificationSchedule.checkpoints.count && speechSeconds >= CallCaptionIdentificationSchedule.checkpoints[self.nextCheckpoint] {
                self.nextCheckpoint += 1
            }
            self.lastAudio = audioSeconds
            self.lastSpeech = speechSeconds
            return true
        }
        return false
    }

    public mutating func noteVerdict(isSure: Bool) {
        if isSure {
            self.recheckAtAudio = nil
        } else {
            self.recheckAtAudio = self.lastAudio + CallCaptionIdentificationSchedule.recheckSeconds
        }
        if self.nextCheckpoint >= CallCaptionIdentificationSchedule.checkpoints.count && isSure {
            self.isDone = true
        }
    }
}

/// A speaker's language rating (§8.4): the milliseconds of their speech tinylid was sure are in their language, up to
/// 30 s. Another language takes over once it was heard for a quarter of that, with no sure verdict for the current one
/// in between (which resets it), and starts with its own count.
public struct CallCaptionLanguageRating {
    public static let capMilliseconds = 30000
    /// What a language from before (an earlier session or call) counts for: a rival needs 1.5 s of sure speech, so one
    /// misheard first second (ru-talk's reads uk 0.92 sure) doesn't move the speaker, and a second sure verdict does.
    public static let rememberedMilliseconds = 6000

    public private(set) var language: String?
    private var rating = 0
    private var rival: String?
    private var rivalMilliseconds = 0

    public init(language: String?, milliseconds: Int = 0) {
        self.language = language
        self.rating = min(milliseconds, CallCaptionLanguageRating.capMilliseconds)
    }

    /// A sure verdict for `language` over `speechMilliseconds` of speech; the language to switch to, or nil.
    public mutating func noteSure(_ language: String, speechMilliseconds: Int) -> String? {
        guard let current = self.language else {
            self.language = language
            self.rating = min(speechMilliseconds, CallCaptionLanguageRating.capMilliseconds)
            return language
        }
        if language == current {
            self.rating = min(self.rating + speechMilliseconds, CallCaptionLanguageRating.capMilliseconds)
            self.rival = nil
            self.rivalMilliseconds = 0
            return nil
        }
        if self.rival != language {
            self.rival = language
            self.rivalMilliseconds = 0
        }
        self.rivalMilliseconds += speechMilliseconds
        if self.rivalMilliseconds * 4 >= self.rating {
            self.language = language
            self.rating = min(self.rivalMilliseconds, CallCaptionLanguageRating.capMilliseconds)
            self.rival = nil
            self.rivalMilliseconds = 0
            return language
        }
        return nil
    }
}
