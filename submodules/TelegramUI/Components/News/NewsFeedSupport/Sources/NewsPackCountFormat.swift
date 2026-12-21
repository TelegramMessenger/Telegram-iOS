import Foundation

/// The plural keys the generated string accessors read for a count string (`build-system/GenerateStrings`).
private let newsPluralKeySuffixes = ["_0", "_1", "_2", "_3_10", "_many", "_any"]

/// A language pack's own text for a count string the app reads as a plural, when the pack has the key only as a plain
/// string: translated before the app made it plural. The generated accessor reads only the plural keys (`key_1` …
/// `key_any`), so it showed the bundled English for every count there. Added's pill read "↑ 40 new" in Russian, beside
/// "↑ Новые публикации" (2026-12-07): the Russian pack has `News.NewPostsCount` as "Новых: %@", the key the translation
/// platform still has from before the app pluralized it (2026-11-10).
///
/// nil, leaving it to the accessor, when any pack has the key's plural forms, when none has a plain text for it, or when
/// the plain text has no argument for the count: then it is another string under the same name (`Passport.Scans` in the
/// same packs is an old "SCANS" header), which is why this is not the accessors' own fallback. `packs`: the strings'
/// primary component, then its secondary, the order the accessor reads them in.
public func newsPackPlainCountFormat(key: String, packs: [[String: String]]) -> String? {
    for pack in packs {
        if newsPluralKeySuffixes.contains(where: { pack[key + $0] != nil }) {
            return nil
        }
    }
    for pack in packs {
        if let format = pack[key] {
            return format.contains("%@") || format.contains("%1$@") ? format : nil
        }
    }
    return nil
}

/// `format` with `count` in place of its argument, as the generated accessors put a count in (no other `%` is read).
public func newsFormatCount(_ format: String, count: String) -> String {
    return format.replacingOccurrences(of: "%1$@", with: count).replacingOccurrences(of: "%@", with: count)
}
