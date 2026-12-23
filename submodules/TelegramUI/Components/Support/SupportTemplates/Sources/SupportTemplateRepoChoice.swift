import Foundation

public enum SupportTemplateRepoEntryStatus: Equatable {
    case available
    case imported
    case nameInUse
}

public func supportTemplateRepoEntryStatus(_ entry: SupportTemplateRepoEntry, files: [SupportTemplatesFileInfo]) -> SupportTemplateRepoEntryStatus {
    if files.contains(where: { $0.url == entry.url }) {
        return .imported
    }
    let name = entry.fileName.lowercased()
    if files.contains(where: { $0.name.lowercased() == name }) {
        return .nameInUse
    }
    return .available
}

public func supportTemplateRepoPreselectedUrl(_ repo: SupportTemplateRepo, appLanguage: String, files: [SupportTemplatesFileInfo]) -> String? {
    guard let entry = matchingEntry(repo.languages, tag: appLanguage) ?? matchingEntry(repo.languages, tag: repo.defaultLocale), supportTemplateRepoEntryStatus(entry, files: files) == .available else {
        return nil
    }
    return entry.url
}

public func supportTemplateRepoImportedCount(_ urls: [String], files: [SupportTemplatesFileInfo]) -> Int {
    let imported = Set(files.map(\.url))
    return urls.filter { imported.contains($0) }.count
}

private func matchingEntry(_ entries: [SupportTemplateRepoEntry], tag: String) -> SupportTemplateRepoEntry? {
    let wanted = normalizedTag(tag)
    if wanted.isEmpty {
        return nil
    }
    if let exact = entries.first(where: { normalizedTag($0.code) == wanted }) {
        return exact
    }
    let language = primaryTag(wanted)
    return entries.first(where: { primaryTag(normalizedTag($0.code)) == language })
}

private func normalizedTag(_ tag: String) -> String {
    return trimmedString(tag).lowercased().replacingOccurrences(of: "_", with: "-")
}

private func primaryTag(_ tag: String) -> String {
    return tag.components(separatedBy: "-").first ?? tag
}
