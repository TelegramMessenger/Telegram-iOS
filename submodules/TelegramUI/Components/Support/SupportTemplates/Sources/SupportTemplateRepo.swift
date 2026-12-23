import Foundation

public enum SupportTemplateRepoEntryKind: Equatable {
    case language
    case extra
}

public struct SupportTemplateRepoEntry: Equatable {
    public let kind: SupportTemplateRepoEntryKind
    public let code: String
    public let name: String
    public let nativeName: String
    public let rtl: Bool
    public let url: String
    public let fileName: String
}

public struct SupportTemplateRepo: Equatable {
    public let url: String
    public let version: String
    public let defaultLocale: String
    public let languages: [SupportTemplateRepoEntry]
    public let extras: [SupportTemplateRepoEntry]

    public var entries: [SupportTemplateRepoEntry] {
        return self.languages + self.extras
    }

    static func make(listUrl: String, list: SupportTemplateRepoList) -> SupportTemplateRepo? {
        let baseUrl = trimmedString(list.baseUrl)
        let base = supportTemplateRepoIsFetchable(baseUrl) ? baseUrl : listUrl
        var urls = Set<String>()
        var names = Set<String>()
        func entries(_ items: [SupportTemplateRepoListItem], kind: SupportTemplateRepoEntryKind) -> [SupportTemplateRepoEntry] {
            return items.compactMap { item in
                guard let entry = repoEntry(item, kind: kind, base: base), !urls.contains(entry.url), !names.contains(entry.fileName.lowercased()) else {
                    return nil
                }
                urls.insert(entry.url)
                names.insert(entry.fileName.lowercased())
                return entry
            }
        }
        let languages = entries(list.languages, kind: .language)
        if languages.isEmpty {
            return nil
        }
        let extras = entries(list.extras, kind: .extra)
        return SupportTemplateRepo(url: listUrl, version: trimmedString(list.version), defaultLocale: trimmedString(list.defaultLocale), languages: languages, extras: extras)
    }
}

func supportTemplateRepoIsFetchable(_ string: String) -> Bool {
    guard string.utf8.count <= supportTemplateRepoMaximumFieldBytes, let host = supportTemplatesFetchUrl(string)?.host else {
        return false
    }
    return !host.isEmpty
}

func supportTemplateRepoResolvedUrl(base: String, reference: String) -> String? {
    let trimmed = trimmedString(reference)
    guard !trimmed.isEmpty, let url = URL(string: trimmed) else {
        return nil
    }
    let result: String
    if url.scheme != nil {
        result = trimmed
    } else {
        guard var baseUrl = URL(string: base) else {
            return nil
        }
        if baseUrl.path.isEmpty, let withPath = URL(string: base + "/") {
            baseUrl = withPath
        }
        guard let resolved = URL(string: trimmed, relativeTo: baseUrl) else {
            return nil
        }
        result = resolved.absoluteString
    }
    return supportTemplateRepoIsFetchable(result) ? result : nil
}

public func supportTemplateRepoTitle(_ url: String) -> String {
    guard let parsed = URL(string: url), let host = parsed.host, !host.isEmpty else {
        return url
    }
    return host + parsed.path
}

private func repoFileName(url: String, code: String) -> String? {
    guard let parsed = URL(string: url) else {
        return nil
    }
    let segment = parsed.path.components(separatedBy: "/").last ?? ""
    if supportTemplatesFileNameIsValid(segment) {
        return segment
    }
    let fallback = supportTemplatesFileNameNormalized(code.replacingOccurrences(of: "/", with: "_"))
    return supportTemplatesFileNameIsValid(fallback) ? fallback : nil
}

private func repoEntry(_ item: SupportTemplateRepoListItem, kind: SupportTemplateRepoEntryKind, base: String) -> SupportTemplateRepoEntry? {
    let code = trimmedString(item.code)
    guard let url = supportTemplateRepoResolvedUrl(base: base, reference: item.url), let fileName = repoFileName(url: url, code: code) else {
        return nil
    }
    let name = firstNonEmpty([trimmedString(item.name), code, fileName])
    let nativeName = firstNonEmpty([trimmedString(item.nativeName), name])
    return SupportTemplateRepoEntry(kind: kind, code: code, name: name, nativeName: nativeName, rtl: item.rtl, url: url, fileName: fileName)
}

private func firstNonEmpty(_ values: [String]) -> String {
    return values.first(where: { !$0.isEmpty }) ?? ""
}
