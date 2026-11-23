import Foundation

/// DEBUG-only switches for measuring the list and its header (launch with `SIMCTL_CHILD_<name>=…`). Release builds see
/// every switch off.
public enum ChatListV2DebugSwitches {
    #if DEBUG
    /// `TG_CHATLIST_STALL_MS`: the stall proof. Blocks the main thread that many milliseconds on every 4th tick of a
    /// flight, so a recording must hold the header on the content without the main thread.
    public static let stallMilliseconds: Double? = ProcessInfo.processInfo.environment["TG_CHATLIST_STALL_MS"].flatMap(Double.init)
    /// `TG_CHATLIST_BAKE_LOG=1`: each header recording's vertices, passes and main-thread time, through NSLog
    /// (`CHATLIST-BAKE …`).
    public static let logsBakes: Bool = ProcessInfo.processInfo.environment["TG_CHATLIST_BAKE_LOG"] == "1"
    /// `TG_CHATLIST_NO_BAKE=1`: the header follows each flight tick instead of being recorded (it lags; the
    /// instrument's control).
    public static let disablesBake: Bool = ProcessInfo.processInfo.environment["TG_CHATLIST_NO_BAKE"] == "1"
    /// `TG_CHATLIST_BAKE_PROBE=1`: one synthetic recording over the stories strip at first appearance, for its cost.
    public static let bakeProbe: Bool = ProcessInfo.processInfo.environment["TG_CHATLIST_BAKE_PROBE"] == "1"
    /// `TG_CHATLIST_FAKE_FOLDERS=1`: three local folders (Channels, Bots, an empty one) after the account's own, never written to the
    /// server, for checking the tabs and the pager on an account without folders. Their menus' server actions do
    /// nothing useful.
    public static let fakeFolders: Bool = ProcessInfo.processInfo.environment["TG_CHATLIST_FAKE_FOLDERS"] == "1"
    /// `TG_CHATLIST_SCROLL_TRACE=1`: flights, long main-thread turns, window loads and a synthetic flick
    /// (`ChatListV2ScrollTraceProbe`).
    public static let scrollTrace: Bool = ProcessInfo.processInfo.environment["TG_CHATLIST_SCROLL_TRACE"] == "1"
    #else
    public static let stallMilliseconds: Double? = nil
    public static let logsBakes: Bool = false
    public static let disablesBake: Bool = false
    public static let bakeProbe: Bool = false
    public static let fakeFolders: Bool = false
    public static let scrollTrace: Bool = false
    #endif
}
