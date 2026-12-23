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

/// What the server's records are: tinylid, Silero VAD, or a tinyasr pack writing the languages it lists. The server
/// lists only files this build's tinyasr reads (it is asked with `tinyasr_version()`), and a pack names its own
/// languages, so a pack in any language is offered (the guide of 2026-11-24; a fixed list of languages kept version 6's
/// Arabic, Indonesian-Malay and French-German out). Values only.
public struct SpeechModelCatalog: Equatable {
    public static let languageIdentifierMarker = "tinylid"
    public static let voiceActivityMarker = "silero-vad"

    /// Every record, as the server listed them.
    public let records: [SpeechModelRecord]

    /// Downloaded packs the list doesn't name (the guide's §3.3): usable after the listed ones, unless superseded or an
    /// older file of a listed line (which serves that line until its newest is in).
    public let unlisted: [SpeechModelRecord]

    public init(records: [SpeechModelRecord], unlisted: [SpeechModelRecord] = []) {
        self.records = records
        self.unlisted = unlisted.filter { record in
            record.pack != nil && !records.contains(where: { $0.documentId == record.documentId })
        }
    }

    private var usable: [SpeechModelRecord] {
        return self.records
    }

    /// tinylid: its newest listed record (two listed ones replaced each other's file, as Uzbek's v2 and v3 did; the
    /// review of phase 2).
    public var languageIdentifier: SpeechModelRecord? {
        return SpeechModelCatalog.newest(self.usable.filter { $0.isLanguageIdentifier })
    }

    public var voiceActivity: SpeechModelRecord? {
        return SpeechModelCatalog.newest(self.usable.filter { $0.isVoiceActivity })
    }

    /// The highest version, the first listed among equals.
    private static func newest(_ records: [SpeechModelRecord]) -> SpeechModelRecord? {
        var result: SpeechModelRecord?
        for record in records where result == nil || record.version > result!.version {
            result = record
        }
        return result
    }

    /// The packs: one record a line, its newest version, in the server's order. The server lists version 2's Uzbek record ("uz") beside version 3's ("uz-cyrl", "uz-latin-russian",
    /// "uz-latn"; seen 2026-11-24), which is one line (`SpeechModelRecord.line`). An older file of the line still serves
    /// until the newest is in (`SpeechModelLibrary.localURL(for:)`).
    ///
    /// Unlisted downloaded models come after the listed ones and never displace them (§3.3; the review of phase 2): the
    /// listed packs are settled first, then an unlisted one is added when no listed pack has its line (a withdrawn
    /// Uzbek v3 doesn't hide a listed v2; its file serves the line until v2 is in) and the listed packs don't supersede
    /// it.
    public var packs: [SpeechModelRecord] {
        let listed = SpeechModelCatalog.settled(self.usable.filter { $0.pack != nil })
        let listedLines = Set(listed.map(\.line))
        let unlisted = SpeechModelCatalog.settled(self.unlisted.filter { $0.pack != nil && !listedLines.contains($0.line) })
        return listed + unlisted.filter { !SpeechModelCatalog.isSuperseded($0, by: listed) }
    }

    /// One record a line, its newest; then superseded models go, one at a time in the given order, until none is left
    /// (the guide's §3.3: the old `id` beside `id-ms`, an old en-ru-uz beside `uz` and en-ru-uk).
    private static func settled(_ known: [SpeechModelRecord]) -> [SpeechModelRecord] {
        var newest: [String: SpeechModelRecord] = [:]
        for record in known {
            if let current = newest[record.line], current.version >= record.version {
                continue
            }
            newest[record.line] = record
        }
        var result = known.filter { newest[$0.line]?.documentId == $0.documentId }
        while let superseded = result.first(where: { record in
            SpeechModelCatalog.isSuperseded(record, by: result.filter { $0.documentId != record.documentId })
        }) {
            result.removeAll(where: { $0.documentId == superseded.documentId })
        }
        return result
    }

    /// A model's quality for a language (the guide's §3.3): twice its codes for it, and one more when any of them has
    /// subtags ("uz-Latn", "uz-Latin-Russian", "uz-Cyrl": 7; a bare "uz": 2). 0 when it doesn't write the language.
    public static func quality(of record: SpeechModelRecord, for language: String) -> Int {
        return SpeechModelCatalog.quality(codes: record.languages, for: language)
    }

    /// `quality(of:for:)` over a list of codes: a record's, or a loaded file's own (`SpeechRouting.fileLanguages`).
    public static func quality(codes allCodes: [String], for language: String) -> Int {
        let codes = allCodes.filter { TinyASRLanguageCodes.label(of: $0) == language }
        guard !codes.isEmpty else {
            return 0
        }
        let hasSubtags = codes.contains(where: { $0.contains("-") || $0.contains("_") })
        return 2 * codes.count + (hasSubtags ? 1 : 0)
    }

    /// The guide's superseded model: every one of its languages offered at least as well by the others and one better,
    /// or one other model holding all of its languages and more (`id-ms` beside `id`), each of them at least as well
    /// (the guide's second case says nothing of quality; a bigger model writing a language worse doesn't take it).
    static func isSuperseded(_ record: SpeechModelRecord, by others: [SpeechModelRecord]) -> Bool {
        let languages = record.labels
        guard !languages.isEmpty else {
            return false
        }
        let holdsAllAndMore = others.contains(where: { other in
            Set(other.labels).isStrictSuperset(of: Set(languages)) && languages.allSatisfy { SpeechModelCatalog.quality(of: other, for: $0) >= SpeechModelCatalog.quality(of: record, for: $0) }
        })
        if holdsAllAndMore {
            return true
        }
        var oneBetter = false
        for language in languages {
            let own = SpeechModelCatalog.quality(of: record, for: language)
            let best = others.map { SpeechModelCatalog.quality(of: $0, for: language) }.max() ?? 0
            if best < own {
                return false
            }
            if best > own {
                oneBetter = true
            }
        }
        return oneBetter
    }

    /// The languages tinyasr writes with these packs.
    public var packLanguages: Set<String> {
        return Set(self.packs.flatMap(\.labels))
    }

    /// The languages of every pack listed, older versions included: Apple's recognizers write none of them.
    public var listedPackLanguages: Set<String> {
        return Set(self.records.filter { $0.pack != nil }.flatMap(\.labels))
    }

    /// Each listed pack's quality for each language its record lists (`quality(of:for:)`), for routing
    /// (`SpeechRouting.qualities`).
    public var packQualities: [TinyASRPack: [String: Int]] {
        var result: [TinyASRPack: [String: Int]] = [:]
        for record in self.packs {
            guard let pack = record.pack else {
                continue
            }
            var qualities: [String: Int] = [:]
            for language in record.labels {
                qualities[language] = SpeechModelCatalog.quality(of: record, for: language)
            }
            result[pack] = qualities
        }
        return result
    }

    /// The model of `language` (the guide's §3.3): of the packs writing it, the one of the highest quality for it, the
    /// first in the server's order among equals.
    public func pack(for language: String) -> SpeechModelRecord? {
        var best: SpeechModelRecord?
        var bestQuality = 0
        for record in self.packs {
            let quality = SpeechModelCatalog.quality(of: record, for: language)
            if quality > bestQuality {
                best = record
                bestQuality = quality
            }
        }
        return best
    }

    /// tinylid and the VAD are listed: every dictation and every local transcription needs both.
    public var offersLanguageChoice: Bool {
        return self.languageIdentifier != nil && self.voiceActivity != nil
    }

    /// On-device speech is offered by the list (the guide's §2.1): tinylid, the VAD and at least one tinyasr model.
    public var offersSpeech: Bool {
        return self.offersLanguageChoice && self.records.contains(where: { $0.pack != nil })
    }
}
