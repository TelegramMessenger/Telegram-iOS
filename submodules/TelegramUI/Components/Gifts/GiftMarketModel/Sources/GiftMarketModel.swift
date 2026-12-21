import Foundation

/// The Gift Market's collection filter. Empty means every collection ("all"), which is also the default: every row
/// shows as checked. Tapping a row while "all" selects only that row; deselecting the last row returns to "all".
/// At most `limit` collections can be picked (app config `stargifts_merged_resale_collections_limit`).
public struct GiftMarketCollectionSelection: Equatable {
    public enum ToggleResult: Equatable {
        case applied
        case limitReached
    }

    public let limit: Int
    public private(set) var giftIds: [Int64]

    public init(limit: Int, giftIds: [Int64] = []) {
        self.limit = limit
        self.giftIds = giftIds
    }

    public var isAll: Bool {
        return self.giftIds.isEmpty
    }

    public func isSelected(_ id: Int64) -> Bool {
        return self.isAll || self.giftIds.contains(id)
    }

    public mutating func toggle(_ id: Int64) -> ToggleResult {
        if let index = self.giftIds.firstIndex(of: id) {
            self.giftIds.remove(at: index)
            return .applied
        }
        if self.giftIds.count >= self.limit {
            return .limitReached
        }
        self.giftIds.append(id)
        return .applied
    }

    public mutating func reset() {
        self.giftIds = []
    }
}

/// An attribute filter (models, backdrops or symbols). Empty means no filter, the same as all.
public struct GiftMarketAttributeSelection<Id: Hashable>: Equatable {
    public private(set) var selected: [Id]

    public init(_ selected: [Id] = []) {
        self.selected = selected
    }

    public var isEmpty: Bool {
        return self.selected.isEmpty
    }

    public func isSelected(_ id: Id) -> Bool {
        return self.selected.contains(id)
    }

    public mutating func toggle(_ id: Id) {
        if let index = self.selected.firstIndex(of: id) {
            self.selected.remove(at: index)
        } else {
            self.selected.append(id)
        }
    }

    public mutating func reset() {
        self.selected = []
    }
}

/// The filters of `kept` that the server still offers, in their order.
public func giftMarketReconciledFilters<Id: Hashable>(_ kept: [Id], available: Set<Id>) -> [Id] {
    return kept.filter { available.contains($0) }
}

/// The market's recent searches: newest first, at most `limit`, text trimmed and deduplicated ignoring case.
public struct GiftMarketRecentSearches: Equatable, Codable {
    /// Coded flat (one optional scalar per case): Postbox's adapted encoder has no nested keyed containers, which
    /// synthesized enum Codable would use.
    public enum Entry: Equatable, Codable {
        case collection(Int64)
        case text(String)

        private enum CodingKeys: String, CodingKey {
            case collection = "c"
            case text = "t"
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            if let id = try container.decodeIfPresent(Int64.self, forKey: .collection) {
                self = .collection(id)
            } else {
                self = .text(try container.decode(String.self, forKey: .text))
            }
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case let .collection(id):
                try container.encode(id, forKey: .collection)
            case let .text(text):
                try container.encode(text, forKey: .text)
            }
        }
    }

    public static let limit = 10

    public private(set) var entries: [Entry]

    public init(entries: [Entry] = []) {
        self.entries = entries
    }

    public mutating func record(_ entry: Entry) {
        let normalized: Entry
        switch entry {
        case .collection:
            normalized = entry
        case let .text(text):
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return
            }
            normalized = .text(trimmed)
        }
        self.entries.removeAll(where: { Self.isSame($0, normalized) })
        self.entries.insert(normalized, at: 0)
        if self.entries.count > Self.limit {
            self.entries.removeLast(self.entries.count - Self.limit)
        }
    }

    /// The entries whose title (a collection's, via `collectionTitle`) or text has a word starting with `prefix`,
    /// ignoring case; every entry for an empty prefix.
    public func matching(prefix: String, collectionTitle: (Int64) -> String?) -> [Entry] {
        let prefix = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        if prefix.isEmpty {
            return self.entries
        }
        return self.entries.filter { entry in
            let title: String?
            switch entry {
            case let .collection(id):
                title = collectionTitle(id)
            case let .text(text):
                title = text
            }
            guard let title else {
                return false
            }
            if title.range(of: prefix, options: [.caseInsensitive, .anchored]) != nil {
                return true
            }
            return title.split(whereSeparator: { $0.isWhitespace }).contains(where: {
                $0.range(of: prefix, options: [.caseInsensitive, .anchored]) != nil
            })
        }
    }

    private static func isSame(_ lhs: Entry, _ rhs: Entry) -> Bool {
        switch (lhs, rhs) {
        case let (.collection(l), .collection(r)):
            return l == r
        case let (.text(l), .text(r)):
            return l.caseInsensitiveCompare(r) == .orderedSame
        default:
            return false
        }
    }
}
