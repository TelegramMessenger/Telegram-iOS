import Postbox

public class AudioTranscriptionMessageAttribute: MessageAttribute, Equatable {
    public enum TranscriptionError: Int32, Error {
        case generic = 0
        case tooLong = 1
    }

    /// When the text at `offset` (UTF-16) is said, as the server sends it: each word's start, then its end.
    public struct Timestamp: Equatable {
        public let offset: Int32
        public let milliseconds: Int32

        public init(offset: Int32, milliseconds: Int32) {
            self.offset = offset
            self.milliseconds = milliseconds
        }
    }
    
    public let id: Int64
    public let text: String
    public let isPending: Bool
    public let didRate: Bool
    public let error: TranscriptionError?
    /// The words' positions in a server transcription's `text`; empty when it sent none, and for an on-device one, whose
    /// word times are derived data.
    public let timestamps: [Timestamp]

    public var associatedPeerIds: [PeerId] {
        return []
    }
    
    public init(id: Int64, text: String, isPending: Bool, didRate: Bool, error: TranscriptionError?, timestamps: [Timestamp] = []) {
        self.id = id
        self.text = text
        self.isPending = isPending
        self.didRate = didRate
        self.error = error
        self.timestamps = timestamps
    }
    
    required public init(decoder: PostboxDecoder) {
        self.id = decoder.decodeInt64ForKey("id", orElse: 0)
        self.text = decoder.decodeStringForKey("text", orElse: "")
        self.isPending = decoder.decodeBoolForKey("isPending", orElse: false)
        self.didRate = decoder.decodeBoolForKey("didRate", orElse: false)
        if let errorValue = decoder.decodeOptionalInt32ForKey("error") {
            self.error = TranscriptionError(rawValue: errorValue)
        } else {
            self.error = nil
        }
        self.timestamps = zip(decoder.decodeInt32ArrayForKey("timestampOffsets"), decoder.decodeInt32ArrayForKey("timestampMilliseconds")).map(Timestamp.init(offset:milliseconds:))
    }
    
    public func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt64(self.id, forKey: "id")
        encoder.encodeString(self.text, forKey: "text")
        encoder.encodeBool(self.isPending, forKey: "isPending")
        encoder.encodeBool(self.didRate, forKey: "didRate")
        if let error = self.error {
            encoder.encodeInt32(error.rawValue, forKey: "error")
        } else {
            encoder.encodeNil(forKey: "error")
        }
        if !self.timestamps.isEmpty {
            encoder.encodeInt32Array(self.timestamps.map(\.offset), forKey: "timestampOffsets")
            encoder.encodeInt32Array(self.timestamps.map(\.milliseconds), forKey: "timestampMilliseconds")
        }
    }
    
    public static func ==(lhs: AudioTranscriptionMessageAttribute, rhs: AudioTranscriptionMessageAttribute) -> Bool {
        if lhs.id != rhs.id {
            return false
        }
        if lhs.text != rhs.text {
            return false
        }
        if lhs.isPending != rhs.isPending {
            return false
        }
        if lhs.didRate != rhs.didRate {
            return false
        }
        if lhs.error != rhs.error {
            return false
        }
        if lhs.timestamps != rhs.timestamps {
            return false
        }
        return true
    }
    
    func merge(withPrevious other: AudioTranscriptionMessageAttribute) -> AudioTranscriptionMessageAttribute {
        return AudioTranscriptionMessageAttribute(id: self.id, text: self.text, isPending: self.isPending, didRate: self.didRate || other.didRate, error: self.error, timestamps: self.timestamps)
    }
    
    func withDidRate() -> AudioTranscriptionMessageAttribute {
        return AudioTranscriptionMessageAttribute(id: self.id, text: self.text, isPending: self.isPending, didRate: true, error: self.error, timestamps: self.timestamps)
    }
}
