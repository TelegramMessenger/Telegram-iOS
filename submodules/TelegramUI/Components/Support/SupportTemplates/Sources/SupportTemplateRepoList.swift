import Foundation

public struct SupportTemplateRepoListItem: Equatable {
    public var code: String
    public var name: String
    public var nativeName: String
    public var rtl: Bool
    public var url: String

    public init(code: String = "", name: String = "", nativeName: String = "", rtl: Bool = false, url: String = "") {
        self.code = code
        self.name = name
        self.nativeName = nativeName
        self.rtl = rtl
        self.url = url
    }
}

public struct SupportTemplateRepoList: Equatable {
    public var version: String
    public var baseUrl: String
    public var defaultLocale: String
    public var languages: [SupportTemplateRepoListItem]
    public var extras: [SupportTemplateRepoListItem]

    public init(version: String = "", baseUrl: String = "", defaultLocale: String = "", languages: [SupportTemplateRepoListItem] = [], extras: [SupportTemplateRepoListItem] = []) {
        self.version = version
        self.baseUrl = baseUrl
        self.defaultLocale = defaultLocale
        self.languages = languages
        self.extras = extras
    }
}

let supportTemplateRepoMaximumItems = 500
let supportTemplateRepoMaximumFieldBytes = 4096

func parseSupportTemplateRepoList(_ data: Data) -> SupportTemplateRepoList? {
    guard data.count <= supportTemplatesMaxFileSize, !data.contains(0), String(data: data, encoding: .utf8) != nil, let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
        return nil
    }
    var remaining = supportTemplateRepoMaximumItems
    var languages: [SupportTemplateRepoListItem] = []
    for element in object["languages"] as? [Any] ?? [] where remaining > 0 {
        if let language = element as? [String: Any] {
            languages.append(listItem(code: stringField(language["code"]), language))
            remaining -= 1
        }
    }
    var extras: [SupportTemplateRepoListItem] = []
    let meta = object["meta"] as? [String: Any] ?? [:]
    for key in meta.keys.sorted(by: utf16Less) where remaining > 0 {
        if let extra = meta[key] as? [String: Any] {
            extras.append(listItem(code: boundedField(key), extra))
            remaining -= 1
        }
    }
    return SupportTemplateRepoList(version: stringField(object["version"]), baseUrl: stringField(object["base_url"]), defaultLocale: stringField(object["default_locale"]), languages: languages, extras: extras)
}

private func listItem(code: String, _ object: [String: Any]) -> SupportTemplateRepoListItem {
    return SupportTemplateRepoListItem(code: code, name: stringField(object["name"]), nativeName: stringField(object["native_name"]), rtl: boolField(object["rtl"]), url: stringField(object["url"]))
}

private func stringField(_ value: Any?) -> String {
    return (value as? String).map(boundedField) ?? ""
}

private func boundedField(_ string: String) -> String {
    return string.utf8.count <= supportTemplateRepoMaximumFieldBytes ? string : ""
}

private func boolField(_ value: Any?) -> Bool {
    guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
        return false
    }
    return number.boolValue
}
