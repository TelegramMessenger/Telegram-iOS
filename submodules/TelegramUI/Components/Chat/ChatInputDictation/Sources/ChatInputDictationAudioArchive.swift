import Foundation
import SwiftSignalKit

/// What one dictation session heard and did, for Debug Settings ▸ "Record Dictation Audio" (the user, 2026-11-26): every
/// sample the recognizer was handed, as the tap keeps it (16 kHz mono 16-bit; the tap hands over Int16 / 32768, so this
/// is exact), and the session's log lines, each with how much audio had been heard when it came. Samples are appended
/// on the main queue; lines may come from any queue.
public final class ChatInputDictationAudioRecording {
    static let sampleRate = 16000

    private let header: [String]
    private let lock = NSLock()
    // Under `lock`.
    private var samples: [Int16] = []
    private var replayedCount = 0
    private var lines: [String] = []

    public init(header: [String]) {
        self.header = header
    }

    public func append(_ samples: [Float], isLive: Bool) {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        for sample in samples {
            self.samples.append(Int16(clamping: Int32((sample * 32768.0).rounded())))
        }
        if !isLive {
            self.replayedCount += samples.count
        }
    }

    public func log(_ line: String) {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        self.lines.append("audio \(ChatInputDictationAudioRecording.seconds(self.samples.count)) s  \(line)")
    }

    var heard: [Int16] {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.samples
    }

    func note(outcome: String) -> String {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        var text = self.header.joined(separator: "\n")
        text += "\nAudio: \(ChatInputDictationAudioRecording.seconds(self.samples.count)) s, of it \(ChatInputDictationAudioRecording.seconds(self.replayedCount)) s replayed (recorded before the recognizer was ready)"
        text += "\nOutcome: \(outcome)"
        text += "\nLog:\n"
        text += self.lines.joined(separator: "\n")
        return text
    }

    private static func seconds(_ count: Int) -> String {
        return String(format: "%.2f", Double(count) / Double(ChatInputDictationAudioRecording.sampleRate))
    }

    /// A 16 kHz mono 16-bit PCM WAV, as `Tests/Clips` and `ChatInputDictationClipAudioSource` take.
    static func wav(_ samples: [Int16]) -> Data {
        let dataSize = UInt32(samples.count * 2)
        var data = Data(capacity: 44 + Int(dataSize))
        func append32(_ value: UInt32) {
            var value = value.littleEndian
            withUnsafeBytes(of: &value) { data.append(contentsOf: $0) }
        }
        func append16(_ value: UInt16) {
            var value = value.littleEndian
            withUnsafeBytes(of: &value) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: Array("RIFF".utf8))
        append32(36 + dataSize)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        append32(16)
        append16(1)
        append16(1)
        append32(UInt32(ChatInputDictationAudioRecording.sampleRate))
        append32(UInt32(ChatInputDictationAudioRecording.sampleRate * 2))
        append16(2)
        append16(16)
        data.append(contentsOf: Array("data".utf8))
        append32(dataSize)
        for sample in samples {
            append16(UInt16(bitPattern: sample))
        }
        return data
    }
}

/// Debug Settings ▸ "Record Dictation Audio": the last `keptTakes` dictations into the text field, rotating, each
/// session a WAV and a note beside it (`<name>.wav`, `<name>.txt`), in the app's caches; "Send Dictation Audio" sends
/// them as logs are sent. A take is one recording: the live card's sessions of it (a language change, a resume after a
/// pause: each hears what the tap still keeps, which a trim cuts) are all kept, in one slot, and rotated out together.
/// Turned off, nothing more is kept and what was kept stays (to be sent). Files are written and listed on one queue.
public final class ChatInputDictationAudioArchive {
    public struct State: Equatable {
        public let isEnabled: Bool
        public let count: Int

        public init(isEnabled: Bool, count: Int) {
            self.isEnabled = isEnabled
            self.count = count
        }
    }

    public static let keptTakes = 3
    static let defaultsKey = "debugRecordDictationAudio"

    public static let shared: ChatInputDictationAudioArchive = {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return ChatInputDictationAudioArchive(folder: caches.appendingPathComponent("dictation-audio"), defaults: .standard)
    }()

    private let folder: URL
    private let defaults: UserDefaults
    private let queue = DispatchQueue(label: "org.telegram.dictation.audioArchive")
    private let statePromise: ValuePromise<State>

    init(folder: URL, defaults: UserDefaults) {
        self.folder = folder
        self.defaults = defaults
        self.statePromise = ValuePromise(State(isEnabled: defaults.bool(forKey: ChatInputDictationAudioArchive.defaultsKey), count: 0), ignoreRepeated: true)
        self.queue.async {
            self.publish()
        }
    }

    /// Whether dictations are kept from now on (this device only).
    public var isEnabled: Bool {
        get {
            return self.defaults.bool(forKey: ChatInputDictationAudioArchive.defaultsKey)
        }
        set {
            self.defaults.set(newValue, forKey: ChatInputDictationAudioArchive.defaultsKey)
            self.queue.async {
                self.publish()
            }
        }
    }

    public var state: Signal<State, NoError> {
        return self.statePromise.get()
    }

    /// Keeps `recording` as `take`'s (a session's end: finished, failed or cancelled), unless it heard nothing or the
    /// switch is off; then only the newest `keptTakes` takes stay.
    public func store(_ recording: ChatInputDictationAudioRecording, outcome: String, take: String, date: Date = Date()) {
        guard self.isEnabled else {
            return
        }
        let samples = recording.heard
        guard !samples.isEmpty else {
            return
        }
        let note = recording.note(outcome: outcome)
        self.queue.async {
            self.write(samples: samples, note: note, take: take, date: date)
            self.publish()
        }
    }

    /// The kept files (WAVs and notes, oldest first), on the archive's queue: nothing is written while `body` runs.
    public func withRecordings(_ body: @escaping ([URL]) -> Void) {
        self.queue.async {
            body(self.names().flatMap { name in
                [self.folder.appendingPathComponent(name + ".wav"), self.folder.appendingPathComponent(name + ".txt")]
            })
        }
    }

    // MARK: - Queue

    /// The sessions' names, oldest first: `dictation-<UTC time to the millisecond>-<take>`.
    private func names() -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: self.folder.path)) ?? []
        return files.filter { $0.hasPrefix(ChatInputDictationAudioArchive.prefix) && $0.hasSuffix(".wav") }.map { String($0.dropLast(4)) }.sorted()
    }

    private static let prefix = "dictation-"
    private static let nameTimestamp = "yyyyMMdd-HHmmss-SSS"

    private static func take(of name: String) -> String {
        return String(name.dropFirst(ChatInputDictationAudioArchive.prefix.count + ChatInputDictationAudioArchive.nameTimestamp.count + 1))
    }

    /// The takes, oldest first, by their latest session.
    private func takes() -> [String] {
        var takes: [String] = []
        for name in self.names() {
            let take = ChatInputDictationAudioArchive.take(of: name)
            takes.removeAll(where: { $0 == take })
            takes.append(take)
        }
        return takes
    }

    private func write(samples: [Int16], note: String, take: String, date: Date) {
        try? FileManager.default.createDirectory(at: self.folder, withIntermediateDirectories: true)
        let session = self.names().filter { ChatInputDictationAudioArchive.take(of: $0) == take }.count + 1
        let name = ChatInputDictationAudioArchive.prefix + ChatInputDictationAudioArchive.timestamp(date, format: ChatInputDictationAudioArchive.nameTimestamp) + "-" + take
        try? ChatInputDictationAudioRecording.wav(samples).write(to: self.folder.appendingPathComponent(name + ".wav"), options: .atomic)
        let header = "Dictation at \(ChatInputDictationAudioArchive.timestamp(date, format: "yyyy-MM-dd HH:mm:ss.SSS")) UTC, take \(take), session \(session) of the take (\(name).wav)"
        try? (header + "\n\n" + note + "\n").write(to: self.folder.appendingPathComponent(name + ".txt"), atomically: true, encoding: .utf8)
        let kept = Set(self.takes().suffix(ChatInputDictationAudioArchive.keptTakes))
        for name in self.names() where !kept.contains(ChatInputDictationAudioArchive.take(of: name)) {
            self.remove(name)
        }
    }

    private func remove(_ name: String) {
        try? FileManager.default.removeItem(at: self.folder.appendingPathComponent(name + ".wav"))
        try? FileManager.default.removeItem(at: self.folder.appendingPathComponent(name + ".txt"))
    }

    private func publish() {
        self.statePromise.set(State(isEnabled: self.isEnabled, count: self.takes().count))
    }

    private static func timestamp(_ date: Date, format: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
}
