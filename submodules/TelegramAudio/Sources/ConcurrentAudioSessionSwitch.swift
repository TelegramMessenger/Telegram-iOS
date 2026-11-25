import Foundation

/// Which `ManagedAudioSession` the app runs: `ConcurrentManagedAudioSession` by default, the stack
/// (`ManagedAudioSessionImpl`) when Debug Settings ▸ "Concurrent Audio Session [Restart App]" is off or the server's
/// killswitch is on. The killswitch is any value under `appConfigurationKey`, `false` too, as with the app's other
/// killswitches.
///
/// The session is created at launch, before account settings or any app configuration load, so both inputs come from
/// `UserDefaults` and a change takes effect at the next launch: the Debug Settings switch is mirrored there by the app,
/// and the killswitch is remembered as the last production server configuration stated it. Foundation only, so the
/// policy host test compiles it.
public enum ConcurrentAudioSessionSwitch {
    public static let appConfigurationKey = "ios_killswitch_disable_concurrent_audio_session"
    /// The last killswitch value a server configuration stated (`Bool`); absent until one has.
    public static let rememberedKillswitchUserDefaultsKey = "ConcurrentAudioSessionSwitch.killswitchPresent"

    /// The killswitch as a configuration states it: nil when the configuration is not the server's (the default one a
    /// fresh store has after a login or Clear Database), else whether the key has any value. `appConfigurationValue`
    /// looks a key up in the configuration.
    public static func serverKillswitch(hasServerConfiguration: Bool, appConfigurationValue: (String) -> Any?) -> Bool? {
        if !hasServerConfiguration {
            return nil
        }
        return appConfigurationValue(ConcurrentAudioSessionSwitch.appConfigurationKey) != nil
    }

    /// Whether the concurrent session runs. `debugFlag` is the Debug Settings switch, nil when it was never set (on);
    /// `rememberedKillswitch` is nil when no server has stated one yet (off).
    public static func usesConcurrentSession(debugFlag: Bool?, rememberedKillswitch: Bool?) -> Bool {
        return (debugFlag ?? true) && !(rememberedKillswitch ?? false)
    }

    public static func rememberedKillswitch(defaults: UserDefaults = .standard) -> Bool? {
        return defaults.object(forKey: ConcurrentAudioSessionSwitch.rememberedKillswitchUserDefaultsKey) as? Bool
    }

    public static func rememberKillswitch(_ killswitchPresent: Bool, defaults: UserDefaults = .standard) {
        if ConcurrentAudioSessionSwitch.rememberedKillswitch(defaults: defaults) != killswitchPresent {
            defaults.set(killswitchPresent, forKey: ConcurrentAudioSessionSwitch.rememberedKillswitchUserDefaultsKey)
        }
    }
}
