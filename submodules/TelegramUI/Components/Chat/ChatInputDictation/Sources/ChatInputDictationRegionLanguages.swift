import Foundation

/// The language of the phone number's country, a dictation candidate (the integration guide, §6.1). Only the countries
/// of the pack languages: a candidate matters for routing only when a pack writes it.
public enum ChatInputDictationRegionLanguages {
    private static let table: [String: String] = [
        "RU": "ru", "BY": "ru", "KZ": "ru",
        "UA": "uk",
        "UZ": "uz",
        "IR": "fa", "AF": "fa", "TJ": "fa",
        "KH": "km",
        "ES": "es", "MX": "es", "AR": "es", "CO": "es", "CL": "es", "PE": "es", "VE": "es",
        "IT": "it",
        "PT": "pt", "BR": "pt", "AO": "pt", "MZ": "pt",
        "US": "en", "GB": "en", "CA": "en", "AU": "en", "NZ": "en", "IE": "en"
    ]

    /// The language for an ISO country code ("RU" → "ru"); nil for any other country.
    public static func language(forRegion region: String) -> String? {
        return ChatInputDictationRegionLanguages.table[region.uppercased()]
    }
}
