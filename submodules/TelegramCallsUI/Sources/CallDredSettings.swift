import Foundation

/// Opus DRED in 1:1 calls (`InstanceV2ReferenceImpl`, call versions 10.0.0 and 11.0.0; tgcalls
/// `group/GroupOpusDred.h`; design `docs/superpowers/specs/2026-11-26-opus-dred-p2p-calls-design.md`), in libopus's
/// adaptive mode: the engine reads `audio_dred` from the call's JSON parameters (absent or `true`: on) and needs the
/// weights (`OpusDredWeightsLoader`). Debug Settings ▸ "Calls: DRED" (`ExperimentalUISettings.callDredOverride`)
/// overrides the server's value by writing the key into the parameters the engine gets. Test: `CallDredSettingsTests`.
enum CallDredSettings {
    static let customParametersKey = "audio_dred"

    /// The server's `audio_dred`: a JSON boolean only, as tgcalls reads it (json11's `is_bool()`); nil when absent,
    /// another type, or the parameters are not a JSON object.
    static func serverValue(customParameters: String?) -> Bool? {
        guard let object = self.object(customParameters), let value = object[self.customParametersKey] as? NSNumber else {
            return nil
        }
        // JSONSerialization gives numbers as NSNumber too, which `as? Bool` would accept.
        guard CFGetTypeID(value) == CFBooleanGetTypeID() else {
            return nil
        }
        return value.boolValue
    }

    /// Whether the call asks for DRED: the override, else the server's value, else on.
    static func requested(customParameters: String?, debugOverride: Bool?) -> Bool {
        return debugOverride ?? self.serverValue(customParameters: customParameters) ?? true
    }

    /// The parameters the engine gets: the server's untouched without an override; with one, the key set to it, the
    /// other keys kept (parameters that are not a JSON object become one with the key alone).
    static func customParameters(_ customParameters: String?, debugOverride: Bool?) -> String? {
        guard let debugOverride else {
            return customParameters
        }
        var object = self.object(customParameters) ?? [:]
        object[self.customParametersKey] = debugOverride
        guard let data = try? JSONSerialization.data(withJSONObject: object), let string = String(data: data, encoding: .utf8) else {
            return customParameters
        }
        return string
    }

    /// The call log's line: what the server said, the override, the weights the call starts with.
    static func logLine(customParameters: String?, debugOverride: Bool?, weightsSize: Int?) -> String {
        let server = self.serverValue(customParameters: customParameters).map { $0 ? "true" : "false" } ?? "absent"
        let override = debugOverride.map { $0 ? "on" : "off" } ?? "none"
        let weights = weightsSize.map { "\($0) bytes" } ?? "none"
        return "Opus DRED (1:1): server audio_dred \(server), override \(override), weights \(weights)"
    }

    private static func object(_ customParameters: String?) -> [String: Any]? {
        guard let customParameters, let data = customParameters.data(using: .utf8) else {
            return nil
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}
