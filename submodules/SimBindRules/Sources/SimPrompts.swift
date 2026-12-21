import Foundation

/// Everything that decides whether the prompt sheet shows (spec I).
public struct SimPromptSheetInput: Equatable {
    public var uiEnabled: Bool
    public var canConfirm: Bool
    public var prompt: SimBindPromptKind?
    public var restricted: Bool
    /// The app is active, the chat list is the visible root with nothing over it, and no call is on screen.
    public var surfaceFree: Bool
    public var lastShownAt: Int32?
    public var interval: Int32
    public var now: Int32
    /// Right after a sign-up the server marked `sim_check_required` (spec L).
    public var signUpRequested: Bool

    public init(uiEnabled: Bool, canConfirm: Bool, prompt: SimBindPromptKind?, restricted: Bool, surfaceFree: Bool, lastShownAt: Int32?, interval: Int32, now: Int32, signUpRequested: Bool) {
        self.uiEnabled = uiEnabled
        self.canConfirm = canConfirm
        self.prompt = prompt
        self.restricted = restricted
        self.surfaceFree = surfaceFree
        self.lastShownAt = lastShownAt
        self.interval = interval
        self.now = now
        self.signUpRequested = signUpRequested
    }
}

/// Whether `last` is at least `interval` before `now`; a time after `now` (the clock went back) counts as elapsed.
private func simElapsed(since last: Int32?, interval: Int32, now: Int32) -> Bool {
    guard let last else {
        return true
    }
    if last > now {
        return true
    }
    return Int64(now) - Int64(last) >= Int64(interval)
}

/// The sheet to show now, or nil.
public func simPromptSheet(_ input: SimPromptSheetInput) -> SimBindPromptKind? {
    guard input.uiEnabled, input.canConfirm, !input.restricted, input.surfaceFree else {
        return nil
    }
    if input.signUpRequested {
        return .bind
    }
    guard let prompt = input.prompt else {
        return nil
    }
    return simElapsed(since: input.lastShownAt, interval: input.interval, now: input.now) ? prompt : nil
}

public enum SimChatListNotice: Equatable {
    case prompt(SimBindPromptKind)
    /// `actionable`: Verify here; otherwise it points to the main device.
    case limited(actionable: Bool)
}

public struct SimChatListNoticeInput: Equatable {
    public var uiEnabled: Bool
    public var canConfirm: Bool
    /// `simLimitedIsActionable`.
    public var actionable: Bool
    public var prompt: SimBindPromptKind?
    public var restricted: Bool
    public var limited: Bool
    public var sheetLastShownAt: Int32?
    public var dismissedAt: Int32?
    public var interval: Int32
    public var now: Int32

    public init(uiEnabled: Bool, canConfirm: Bool, actionable: Bool, prompt: SimBindPromptKind?, restricted: Bool, limited: Bool, sheetLastShownAt: Int32?, dismissedAt: Int32?, interval: Int32, now: Int32) {
        self.uiEnabled = uiEnabled
        self.canConfirm = canConfirm
        self.actionable = actionable
        self.prompt = prompt
        self.restricted = restricted
        self.limited = limited
        self.sheetLastShownAt = sheetLastShownAt
        self.dismissedAt = dismissedAt
        self.interval = interval
        self.now = now
    }
}

public func simChatListNotice(_ input: SimChatListNoticeInput) -> SimChatListNotice? {
    if input.limited {
        return .limited(actionable: input.actionable)
    }
    guard input.uiEnabled, input.canConfirm, !input.restricted, let prompt = input.prompt, input.sheetLastShownAt != nil else {
        return nil
    }
    if let dismissedAt = input.dismissedAt, !simElapsed(since: dismissedAt, interval: input.interval, now: input.now) {
        return nil
    }
    return .prompt(prompt)
}

/// The `limited` toast shows at most this often (seconds).
public let simLimitedToastPeriod: Double = 300

public func simLimitedToastAllowed(lastShownAt: Double?, now: Double) -> Bool {
    guard let lastShownAt else {
        return true
    }
    if lastShownAt > now {
        return true
    }
    return now - lastShownAt >= simLimitedToastPeriod
}
