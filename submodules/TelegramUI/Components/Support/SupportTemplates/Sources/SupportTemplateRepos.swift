import Foundation

public struct SupportTemplateRepoSaved: Equatable {
    public let url: String
    public let version: String
    public let fileUrls: [String]

    init(url: String, version: String, fileUrls: [String]) {
        self.url = url
        self.version = version
        self.fileUrls = fileUrls
    }

    init(_ repo: SupportTemplateRepo) {
        self.init(url: repo.url, version: repo.version, fileUrls: repo.entries.map(\.url))
    }
}

final class SupportTemplateRepos {
    static let fileName = "repos.json"

    private static let maximumFileBytes = 4 * 1024 * 1024

    private let folderPath: String
    private let fileManager = FileManager()
    private var repos: [SupportTemplateRepoSaved]?

    init(folderPath: String) {
        self.folderPath = folderPath
    }

    private var filePath: String {
        return self.folderPath + "/" + SupportTemplateRepos.fileName
    }

    func list() -> [SupportTemplateRepoSaved] {
        if let repos = self.repos {
            return repos
        }
        let repos = self.read()
        self.repos = repos
        return repos
    }

    func contains(_ url: String) -> Bool {
        return self.list().contains(where: { $0.url == url })
    }

    func save(_ repo: SupportTemplateRepoSaved) throws {
        let repos = SupportTemplateRepos.added(self.list(), repo)
        self.repos = repos
        try self.write(repos)
    }

    func remove(_ url: String) throws {
        let repos = SupportTemplateRepos.removed(self.list(), url)
        self.repos = repos
        try self.write(repos)
    }

    static func added(_ repos: [SupportTemplateRepoSaved], _ repo: SupportTemplateRepoSaved) -> [SupportTemplateRepoSaved] {
        var result = repos
        if let index = result.firstIndex(where: { $0.url == repo.url }) {
            result[index] = repo
        } else {
            result.append(repo)
        }
        return result
    }

    static func removed(_ repos: [SupportTemplateRepoSaved], _ url: String) -> [SupportTemplateRepoSaved] {
        return repos.filter { $0.url != url }
    }

    static func encode(_ repos: [SupportTemplateRepoSaved]) throws -> Data {
        let root: [[String: Any]] = repos.map { repo in
            return ["url": repo.url, "version": repo.version, "files": repo.fileUrls]
        }
        return try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
    }

    static func decode(_ data: Data) -> [SupportTemplateRepoSaved] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else {
            return []
        }
        return root.compactMap { item in
            guard let object = item as? [String: Any], let url = object["url"] as? String, !url.isEmpty else {
                return nil
            }
            let files = (object["files"] as? [Any] ?? []).compactMap { $0 as? String }.filter { !$0.isEmpty }
            return SupportTemplateRepoSaved(url: url, version: object["version"] as? String ?? "", fileUrls: files)
        }
    }

    private func read() -> [SupportTemplateRepoSaved] {
        guard let attributes = try? self.fileManager.attributesOfItem(atPath: self.filePath), let size = attributes[.size] as? Int, size <= SupportTemplateRepos.maximumFileBytes, let data = self.fileManager.contents(atPath: self.filePath) else {
            return []
        }
        return SupportTemplateRepos.decode(data)
    }

    private func write(_ repos: [SupportTemplateRepoSaved]) throws {
        if repos.isEmpty {
            if self.fileManager.fileExists(atPath: self.filePath) {
                try self.fileManager.removeItem(atPath: self.filePath)
            }
            return
        }
        try self.fileManager.createDirectory(atPath: self.folderPath, withIntermediateDirectories: true)
        try SupportTemplateRepos.encode(repos).write(to: URL(fileURLWithPath: self.filePath), options: .atomic)
    }
}
