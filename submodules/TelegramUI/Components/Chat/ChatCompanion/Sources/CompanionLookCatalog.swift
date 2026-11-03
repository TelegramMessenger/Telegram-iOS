import Foundation

public enum CompanionGender: String {
    case boy
    case girl
}

/// What Utyan looks like: a figure and a hairstyle, by their ids in `utyan_looks.json`.
public struct CompanionLook: Equatable {
    public let figure: String
    public let hair: String

    public init(figure: String, hair: String) {
        self.figure = figure
        self.hair = hair
    }

    /// The look a character handed back from the look screen should wear: what the screen asked for last (its load
    /// may not have finished when it closed), else what the owner asked for, else what it is wearing.
    public static func toKeep(borrowerRequested: CompanionLook?, ownerRequested: CompanionLook?, wearing: CompanionLook?) -> CompanionLook? {
        return borrowerRequested ?? ownerRequested ?? wearing
    }
}

/// The figures and hairstyles the bundle has, read from `utyan_looks.json` (written by the exporter).
///
/// Foundation-only, so it runs in host tests; `ChatCompanionView` finds the bundled manifest.
public final class CompanionLookCatalog {
    public struct Option: Equatable {
        public let id: String
        public let gender: CompanionGender
        public let name: String
        public let thumbnailPath: String
    }

    public enum Error: Swift.Error {
        case invalid
    }

    public let figures: [Option]
    public let hairs: [Option]
    public let defaultLook: CompanionLook

    public init(manifest: Data, resourceDirectory: String) throws {
        guard let root = try JSONSerialization.jsonObject(with: manifest) as? [String: Any] else {
            throw Error.invalid
        }
        func options(_ key: String) throws -> [Option] {
            guard let list = root[key] as? [[String: Any]] else {
                throw Error.invalid
            }
            return try list.map { item in
                guard let id = item["id"] as? String, let gender = (item["gender"] as? String).flatMap(CompanionGender.init(rawValue:)),
                      let name = item["name"] as? String, let thumbnail = item["thumbnail"] as? String else {
                    throw Error.invalid
                }
                return Option(id: id, gender: gender, name: name, thumbnailPath: resourceDirectory + "/" + thumbnail)
            }
        }
        self.figures = try options("figures")
        self.hairs = try options("hairs")
        let stated = root["default"] as? [String: String]
        guard let figure = self.figures.first(where: { $0.id == stated?["figure"] }) ?? self.figures.first,
              let hair = self.hairs.first(where: { $0.id == stated?["hair"] && $0.gender == figure.gender })
                ?? self.hairs.first(where: { $0.gender == figure.gender }) else {
            throw Error.invalid
        }
        self.defaultLook = CompanionLook(figure: figure.id, hair: hair.id)
    }

    public func figures(for gender: CompanionGender) -> [Option] {
        return self.figures.filter { $0.gender == gender }
    }

    public func hairs(for gender: CompanionGender) -> [Option] {
        return self.hairs.filter { $0.gender == gender }
    }

    /// A stored look as the bundle can show it: an unknown figure becomes the default look, and a hairstyle that is
    /// unknown or of the other gender becomes the figure's gender's first.
    public func resolve(figure: String?, hair: String?) -> CompanionLook {
        guard let figure = self.figures.first(where: { $0.id == figure }) else {
            return self.defaultLook
        }
        if let hair = self.hairs.first(where: { $0.id == hair && $0.gender == figure.gender }) {
            return CompanionLook(figure: figure.id, hair: hair.id)
        }
        return CompanionLook(figure: figure.id, hair: self.hairs(for: figure.gender).first?.id ?? self.defaultLook.hair)
    }

    /// The look a switch to `gender` starts from: its first figure and first hairstyle.
    public func look(selectingGender gender: CompanionGender) -> CompanionLook {
        return self.resolve(figure: self.figures(for: gender).first?.id, hair: nil)
    }

    public func gender(of look: CompanionLook) -> CompanionGender {
        return self.figures.first(where: { $0.id == look.figure })?.gender ?? .boy
    }
}
