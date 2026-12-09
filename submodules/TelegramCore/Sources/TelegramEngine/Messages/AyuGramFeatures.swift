import Foundation

/// Persistent AyuGram feature switches.
///
/// These are stored locally on the device and are intentionally independent
/// from Telegram account settings. Feature behavior is wired into the relevant
/// Telegram pipelines; a switch must not be exposed until its behavior is wired.
public enum AyuGramFeature: String, CaseIterable {
    case ghostMode
    case antiRead
    case antiTyping
    case antiRecording
    case antiDelete
    case antiEdit
    case stealthStories
    case hideOnline
    case autoOffline
    case readOnAction
    case scheduledSending
    case saveAttachments
    case saveReadDates
    case saveLastOnline
}

public enum AyuGramFeatures {
    private static let keyPrefix = "ayugram.feature."
    public static let settingsChanged = Notification.Name("AyuGramFeatures.settingsChanged")
    public static let ghostMembers: [AyuGramFeature] = [.antiRead, .stealthStories, .hideOnline, .antiTyping, .autoOffline]

    private static func notifySettingsChanged() {
        AyuGramReadActionPermissions.clear()
        NotificationCenter.default.post(name: settingsChanged, object: nil)
    }

    /// Change an individual option without leaving a hidden value behind the master.
    public static func setGhostOption(_ feature: AyuGramFeature, enabled: Bool) {
        guard ghostMembers.contains(feature) else { return }
        if !isEnabled(.ghostMode) || isLocked(feature) {
            UserDefaults.standard.set(enabled, forKey: keyPrefix + feature.rawValue)
            if feature == .antiTyping {
                UserDefaults.standard.set(enabled, forKey: keyPrefix + AyuGramFeature.antiRecording.rawValue)
            }
        }
        UserDefaults.standard.set(enabled, forKey: keyPrefix + "member." + feature.rawValue)
        notifySettingsChanged()
    }

    public static func isGhostMember(_ feature: AyuGramFeature) -> Bool {
        return UserDefaults.standard.object(forKey: keyPrefix + "member." + feature.rawValue) as? Bool ?? true
    }

    public static func setGhostMember(_ feature: AyuGramFeature, enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: keyPrefix + "member." + feature.rawValue)
        notifySettingsChanged()
    }

    public static func isLocked(_ feature: AyuGramFeature) -> Bool {
        return UserDefaults.standard.bool(forKey: keyPrefix + "locked." + feature.rawValue)
    }

    public static func setLocked(_ feature: AyuGramFeature, locked: Bool) {
        // Preserve the displayed value when it becomes independent of the master switch.
        if locked && !isLocked(feature) {
            UserDefaults.standard.set(isEffective(feature), forKey: keyPrefix + feature.rawValue)
        }
        UserDefaults.standard.set(locked, forKey: keyPrefix + "locked." + feature.rawValue)
        notifySettingsChanged()
    }

    public static func isEnabled(_ feature: AyuGramFeature) -> Bool {
        return UserDefaults.standard.bool(forKey: keyPrefix + feature.rawValue)
    }

    public static func setEnabled(_ enabled: Bool, for feature: AyuGramFeature) {
        UserDefaults.standard.set(enabled, forKey: keyPrefix + feature.rawValue)
        notifySettingsChanged()
    }

    /// Ghost Mode composes the network privacy switches without overwriting the
    /// user's individual choices. Archiving is always a separate opt-in.
    public static func isEffective(_ feature: AyuGramFeature) -> Bool {
        if feature == .antiRecording {
            if isLocked(.antiTyping) { return isEnabled(.antiTyping) }
            return isEnabled(.ghostMode) ? isGhostMember(.antiTyping) : isEnabled(feature)
        }
        if ghostMembers.contains(feature), !isLocked(feature) {
            return isEnabled(.ghostMode) ? isGhostMember(feature) : isEnabled(feature)
        }
        return isEnabled(feature)
    }

    /// 0: never, 1: always, 2: only while Ghost Mode is enabled.
    public static var silentPosting: Int {
        get { UserDefaults.standard.integer(forKey: keyPrefix + "silentPosting") }
        set {
            UserDefaults.standard.set(min(2, max(0, newValue)), forKey: keyPrefix + "silentPosting")
            notifySettingsChanged()
        }
    }

    public static var shouldSendSilently: Bool {
        return silentPosting == 1 || (silentPosting == 2 && isEnabled(.ghostMode))
    }

    public static let attachmentLimits: [Int64] = [300 * 1024 * 1024, 1 << 30, 2 << 30, 5 << 30, 16 << 30, 0]
    public static var attachmentLimit: Int64 {
        get {
            let value = (UserDefaults.standard.object(forKey: keyPrefix + "attachmentLimit") as? NSNumber)?.int64Value ?? (1 << 30)
            return attachmentLimits.contains(value) ? value : (1 << 30)
        }
        set {
            guard attachmentLimits.contains(newValue) else { return }
            UserDefaults.standard.set(NSNumber(value: newValue), forKey: keyPrefix + "attachmentLimit")
            notifySettingsChanged()
        }
    }

    public static func excludedChats(attachments: Bool = false) -> [String: String] {
        return UserDefaults.standard.dictionary(forKey: keyPrefix + (attachments ? "attachmentExceptions" : "archiveExceptions")) as? [String: String] ?? [:]
    }

    public static func setExcludedChat(_ peerId: Int64, title: String, excluded: Bool, attachments: Bool = false) {
        var chats = excludedChats(attachments: attachments)
        chats[String(peerId)] = excluded ? title : nil
        UserDefaults.standard.set(chats, forKey: keyPrefix + (attachments ? "attachmentExceptions" : "archiveExceptions"))
        notifySettingsChanged()
    }

    public static func savesChat(_ peerId: Int64, attachments: Bool = false) -> Bool {
        return excludedChats(attachments: attachments)[String(peerId)] == nil
    }
}

/// Explicit actions authorize only the read maximum captured by that action, in one
/// account's store. Opening a chat never grants permission. Setting changes revoke it.
enum AyuGramReadActionPermissions {
    private static let lock = NSLock()
    private static var maxima: [String: [Int64: Int32]] = [:]

    static func clear() {
        lock.lock()
        maxima.removeAll()
        lock.unlock()
    }

    static func authorize(scope: String, peerId: Int64, maxId: Int32) {
        lock.lock()
        maxima[scope, default: [:]][peerId] = max(maxima[scope]?[peerId] ?? 0, maxId)
        lock.unlock()
        NotificationCenter.default.post(name: AyuGramFeatures.settingsChanged, object: nil)
    }

    static func allows(scope: String, peerId: Int64, maxId: Int32) -> Bool {
        guard AyuGramFeatures.isEnabled(.readOnAction), maxId > 0 else { return false }
        lock.lock()
        defer { lock.unlock() }
        return maxId <= (maxima[scope]?[peerId] ?? 0)
    }
}
