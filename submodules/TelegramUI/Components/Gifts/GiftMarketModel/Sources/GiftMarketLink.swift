import Foundation

/// `tg://gifts?…`: what a link preselects in the Gift Market. Every value is in the query; a value the market cannot
/// use is dropped, never an error.
///
/// - `collection`: comma-separated collection names, written with `_` for spaces (`Plush_Pepe`, `Durovs_Cap`); matched
///   to the catalog's titles ignoring case and anything that is not a letter or digit, so `PlushPepe` and
///   `Plush%20Pepe` match too.
/// - `model`, `backdrop`, `symbol`: comma-separated names (`_` for spaces, matched as collections are: `Black`,
///   `Green_Light`) or ids; `model` applies only with exactly one collection. Names resolve against the attributes the
///   market offers for the chosen collections (`resolveAttributes`), which drops what it does not offer.
/// - `sort`: `date`, `price_asc`, `price_desc`, `number`.
/// - `currency`: `stars` (Stars only) or `all`.
/// - `q`: the search text.
public struct GiftMarketLink: Equatable {
    public enum Sorting: Equatable {
        case date
        case priceAscending
        case priceDescending
        case number
    }

    public let collectionNames: [String]
    public let modelIds: [Int64]
    public let backdropIds: [Int32]
    public let symbolIds: [Int64]
    /// The values of `model`, `backdrop`, `symbol` that are not ids.
    public let modelNames: [String]
    public let backdropNames: [String]
    public let symbolNames: [String]
    private let modelValues: [String]
    private let backdropValues: [String]
    private let symbolValues: [String]
    public let sorting: Sorting?
    public let starsOnly: Bool?
    public let query: String?

    public init(parameters: [String: String]) {
        func list(_ key: String) -> [String] {
            guard let value = parameters[key] else {
                return []
            }
            return value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }

        self.collectionNames = list("collection")
        self.modelValues = list("model")
        self.backdropValues = list("backdrop")
        self.symbolValues = list("symbol")
        self.modelIds = self.modelValues.compactMap { Int64($0) }
        self.backdropIds = self.backdropValues.compactMap { Int32($0) }
        self.symbolIds = self.symbolValues.compactMap { Int64($0) }
        self.modelNames = self.modelValues.filter { Int64($0) == nil }
        self.backdropNames = self.backdropValues.filter { Int32($0) == nil }
        self.symbolNames = self.symbolValues.filter { Int64($0) == nil }

        switch parameters["sort"] {
        case "date":
            self.sorting = .date
        case "price_asc":
            self.sorting = .priceAscending
        case "price_desc":
            self.sorting = .priceDescending
        case "number":
            self.sorting = .number
        default:
            self.sorting = nil
        }

        switch parameters["currency"] {
        case "stars":
            self.starsOnly = true
        case "all":
            self.starsOnly = false
        default:
            self.starsOnly = nil
        }

        let query = parameters["q"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.query = query.isEmpty ? nil : query
    }

    /// The named collections found in `catalog`, in the link's order, without repeats, at most `limit`.
    public func collectionIds(catalog: [(id: Int64, title: String)], limit: Int) -> [Int64] {
        var result: [Int64] = []
        for name in self.collectionNames {
            guard result.count < limit else {
                break
            }
            let key = GiftMarketLink.normalized(name)
            guard !key.isEmpty, let match = catalog.first(where: { GiftMarketLink.normalized($0.title) == key }) else {
                continue
            }
            if !result.contains(match.id) {
                result.append(match.id)
            }
        }
        return result
    }

    public var hasAttributeNames: Bool {
        return !self.modelNames.isEmpty || !self.backdropNames.isEmpty || !self.symbolNames.isEmpty
    }

    /// The link's attributes, names and ids alike, among those offered, in the link's order without repeats; models
    /// only with exactly one collection.
    public func resolveAttributes(
        collectionCount: Int,
        models: [(id: Int64, name: String)],
        backdrops: [(id: Int32, name: String)],
        symbols: [(id: Int64, name: String)]
    ) -> (modelIds: [Int64], backdropIds: [Int32], symbolIds: [Int64]) {
        func resolve<Id: Equatable>(_ values: [String], _ offered: [(id: Id, name: String)], parse: (String) -> Id?) -> [Id] {
            var result: [Id] = []
            for value in values {
                let match: Id?
                if let id = parse(value) {
                    match = offered.contains(where: { $0.id == id }) ? id : nil
                } else {
                    let key = GiftMarketLink.normalized(value)
                    match = key.isEmpty ? nil : offered.first(where: { GiftMarketLink.normalized($0.name) == key })?.id
                }
                if let match, !result.contains(match) {
                    result.append(match)
                }
            }
            return result
        }
        return (
            modelIds: collectionCount == 1 ? resolve(self.modelValues, models, parse: { Int64($0) }) : [],
            backdropIds: resolve(self.backdropValues, backdrops, parse: { Int32($0) }),
            symbolIds: resolve(self.symbolValues, symbols, parse: { Int64($0) })
        )
    }

    /// Models belong to one collection, so they apply only when the link resolved exactly one.
    public func effectiveModelIds(collectionCount: Int) -> [Int64] {
        return collectionCount == 1 ? self.modelIds : []
    }

    /// The `tg://gifts` link for a market state. Names are written with `_` for spaces and without other characters
    /// that are not letters or digits (`Durov's Cap` → `Durovs_Cap`), which still match; the default sort (`date`) and
    /// all currencies are left out.
    public static func makeUrl(collections: [String], models: [String], backdrops: [String], symbols: [String], sorting: Sorting, starsOnly: Bool, query: String?) -> String {
        func names(_ values: [String]) -> String? {
            let encoded = values.map { value -> String in
                let scalars = value.unicodeScalars.compactMap { scalar -> Character? in
                    if scalar == " " {
                        return "_"
                    }
                    return CharacterSet.alphanumerics.contains(scalar) ? Character(scalar) : nil
                }
                return String(scalars)
            }.filter { !$0.isEmpty }
            return encoded.isEmpty ? nil : encoded.joined(separator: ",")
        }
        var items: [URLQueryItem] = []
        for (key, values) in [("collection", collections), ("model", models), ("backdrop", backdrops), ("symbol", symbols)] {
            if let value = names(values) {
                items.append(URLQueryItem(name: key, value: value))
            }
        }
        switch sorting {
        case .date:
            break
        case .priceAscending:
            items.append(URLQueryItem(name: "sort", value: "price_asc"))
        case .priceDescending:
            items.append(URLQueryItem(name: "sort", value: "price_desc"))
        case .number:
            items.append(URLQueryItem(name: "sort", value: "number"))
        }
        if starsOnly {
            items.append(URLQueryItem(name: "currency", value: "stars"))
        }
        if let query = query?.trimmingCharacters(in: .whitespacesAndNewlines), !query.isEmpty {
            items.append(URLQueryItem(name: "q", value: query))
        }
        var components = URLComponents()
        components.scheme = "tg"
        components.host = "gifts"
        components.queryItems = items.isEmpty ? nil : items
        return components.string ?? "tg://gifts"
    }

    private static func normalized(_ string: String) -> String {
        return String(string.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }
}
