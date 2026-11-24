import Foundation

/// One record of `messages.getTranscriptionModels`: a document, the languages of its line, and the speech library
/// version it was made for (`docs/superpowers/specs/2026-11-16-tinyasr-server-models-design.md`). Values only.
public struct SpeechModelRecord: Codable, Hashable {
    public let documentId: Int64
    /// A pack's own languages (English is listed only by en-ru-uk), or one of the catalog's markers.
    public let languages: [String]
    public let version: Int32
    /// The document's size: the gzipped file.
    public let size: Int64
    /// "en-ru-uk.tzf.gz".
    public let fileName: String

    public init(documentId: Int64, languages: [String], version: Int32, size: Int64, fileName: String) {
        self.documentId = documentId
        self.languages = languages
        self.version = version
        self.size = size
        self.fileName = fileName
    }

    /// The record's line: one record per set of languages, the newest the client can take. A pack's is its labels' (the
    /// review of the tinyasr 3 update, I1): a version-3 record listing the Uzbek scripts is the line of version 2's
    /// en-ru-uz ("uz"), so a downloaded en-ru-uz serves until the new file is in rather than being pruned. tinylid's and
    /// the VAD's markers stay as listed ("silero-vad" is no language).
    public var line: String {
        if self.isLanguageIdentifier || self.isVoiceActivity {
            return self.languages.joined(separator: ",")
        }
        return self.labels.joined(separator: ",")
    }

    /// The file as the libraries read it: the name without its ".gz".
    public var unzippedFileName: String {
        return self.fileName.hasSuffix(".gz") ? String(self.fileName.dropLast(3)) : self.fileName
    }

    var isLanguageIdentifier: Bool {
        return self.languages == [SpeechModelCatalog.languageIdentifierMarker]
    }

    var isVoiceActivity: Bool {
        return self.languages == [SpeechModelCatalog.voiceActivityMarker]
    }

    /// The pack's languages as the dictation's labels, each once, in order: a listed code reads as its label
    /// ("uz-Latn" → "uz"; tinyasr 3's packs name their scripts, and a record might list them).
    public var labels: [String] {
        var seen = Set<String>()
        return self.languages.map { TinyASRLanguageCodes.label(of: $0) }.filter { seen.insert($0).inserted }
    }

    /// The tinyasr pack this record is; nil for tinylid and the VAD.
    public var pack: TinyASRPack? {
        if self.isLanguageIdentifier || self.isVoiceActivity || self.languages.isEmpty {
            return nil
        }
        let name = self.unzippedFileName.hasSuffix(".tzf") ? String(self.unzippedFileName.dropLast(4)) : self.unzippedFileName
        return TinyASRPack(name: name, languages: self.labels)
    }
}

/// What the server's records are: tinylid, Silero VAD, or a tinyasr pack writing the languages it lists. A pack in a
/// language this build's tinyasr doesn't know is ignored (it couldn't read it). Values only.
public struct SpeechModelCatalog: Equatable {
    public static let languageIdentifierMarker = "tinylid"
    public static let voiceActivityMarker = "silero-vad"

    /// Every record, as the server listed them.
    public let records: [SpeechModelRecord]
    public let knownPackLanguages: Set<String>

    public init(records: [SpeechModelRecord], knownPackLanguages: Set<String> = TinyASRLibrary.languages) {
        self.records = records
        self.knownPackLanguages = knownPackLanguages
    }

    private var usable: [SpeechModelRecord] {
        return self.records
    }

    public var languageIdentifier: SpeechModelRecord? {
        return self.usable.first(where: { $0.isLanguageIdentifier })
    }

    public var voiceActivity: SpeechModelRecord? {
        return self.usable.first(where: { $0.isVoiceActivity })
    }

    /// The packs this build can use: every language known, one record a line, its newest version, in the server's
    /// order. The server lists version 2's Uzbek record ("uz") beside version 3's ("uz-cyrl", "uz-latin-russian",
    /// "uz-latn"; seen 2026-11-24), which is one line (`SpeechModelRecord.line`). An older file of the line still serves
    /// until the newest is in (`SpeechModelLibrary.localURL(for:)`).
    public var packs: [SpeechModelRecord] {
        let known = self.usable.filter { record in
            record.pack != nil && record.labels.allSatisfy { self.knownPackLanguages.contains($0) }
        }
        var newest: [String: SpeechModelRecord] = [:]
        for record in known {
            if let current = newest[record.line], current.version >= record.version {
                continue
            }
            newest[record.line] = record
        }
        return known.filter { newest[$0.line]?.documentId == $0.documentId }
    }

    /// The languages tinyasr writes with these packs.
    public var packLanguages: Set<String> {
        return Set(self.packs.flatMap(\.labels))
    }

    /// The languages of every pack this build knows: Apple's recognizers write none of them.
    public var listedPackLanguages: Set<String> {
        let known = self.records.filter { record in
            record.pack != nil && record.labels.allSatisfy { self.knownPackLanguages.contains($0) }
        }
        return Set(known.flatMap(\.labels))
    }

    /// The record that lists `language`.
    public func pack(for language: String) -> SpeechModelRecord? {
        return self.packs.first(where: { $0.labels.contains(language) })
    }

    /// tinylid and the VAD are listed: every dictation and every local transcription needs both.
    public var offersLanguageChoice: Bool {
        return self.languageIdentifier != nil && self.voiceActivity != nil
    }
}
