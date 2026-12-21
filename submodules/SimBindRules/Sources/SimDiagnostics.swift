import Foundation

// SIM binding Part 4: the diagnostics report (`account.reportSimBindDiagnostics`, the server's doc §12; design
// `docs/superpowers/specs/2026-12-20-sim-binding-part4-diagnostics-design.md`). Every decision is here: what an
// observation records, the episodes of the screens that ask for verification, the queue's limits, what a batch holds
// and what a failed send does. TelegramCore keeps the queue and sends it.

public enum SimDiagnosticTrigger: String, Codable, Equatable {
    case foreground
    case resume
    case background
    case bind
    case recovery
    case login
    case logout
}

/// The network at the snapshot; `other` only before the process knows its network type.
public enum SimDiagnosticNetwork: String, Codable, Equatable {
    case wifi
    case cellular
    case offline
    case other
}

/// iOS never knows `different_subscription` or `no_subscription`.
public enum SimDiagnosticReason: String, Codable, Equatable {
    case boundReady = "bound_ready"
    case boundMissing = "bound_missing"
    case permissionMissing = "permission_missing"
    case cachedServerState = "cached_server_state"
    case apiError = "api_error"
    case other
}

/// `main_shown` and `stuck` have no iOS meaning apart from these.
public enum SimDiagnosticUIEvent: String, Codable, Equatable {
    case verifyShown = "verify_shown"
    case clearedAuto = "cleared_auto"
    case clearedTap = "cleared_tap"
}

/// One event as it is saved and sent: a full snapshot of when it happened. `subscriptions: []` and
/// `active_subscription_count: 0` go with every event and are not stored.
public struct SimDiagnosticEvent: Codable, Equatable {
    public var eventId: String
    public var correlationId: String?
    public var trigger: SimDiagnosticTrigger
    public var network: SimDiagnosticNetwork
    public var clientDate: Int32
    public var backgroundSeconds: Int32?
    public var checkDurationMs: Int32?
    public var reason: SimDiagnosticReason?
    public var uiEvent: SimDiagnosticUIEvent?
    public var cachedStateAgeSeconds: Int32?
    public var lastServerOutcome: String?

    public init(eventId: String, correlationId: String? = nil, trigger: SimDiagnosticTrigger, network: SimDiagnosticNetwork, clientDate: Int32, backgroundSeconds: Int32? = nil, checkDurationMs: Int32? = nil, reason: SimDiagnosticReason? = nil, uiEvent: SimDiagnosticUIEvent? = nil, cachedStateAgeSeconds: Int32? = nil, lastServerOutcome: String? = nil) {
        self.eventId = eventId
        self.correlationId = correlationId
        self.trigger = trigger
        self.network = network
        self.clientDate = clientDate
        self.backgroundSeconds = backgroundSeconds
        self.checkDurationMs = checkDurationMs
        self.reason = reason
        self.uiEvent = uiEvent
        self.cachedStateAgeSeconds = cachedStateAgeSeconds
        self.lastServerOutcome = lastServerOutcome
    }
}

public enum SimDiagnosticEpisodeKind: String, Codable, Equatable {
    case prompt
    case restricted
    case limited
}

/// A stretch during which the app shows a screen asking this device to verify; its id is the events' `correlation_id`.
public struct SimDiagnosticEpisode: Codable, Equatable {
    public var id: String
    public var kind: SimDiagnosticEpisodeKind

    public init(id: String, kind: SimDiagnosticEpisodeKind) {
        self.id = id
        self.kind = kind
    }
}

/// The account's queue and what the recorder keeps beside it, saved whole.
public struct SimDiagnosticsQueue: Codable, Equatable {
    public var events: [SimDiagnosticEvent]
    /// `ok`, `restricted` or `error:<CODE>`, copied into every event.
    public var lastServerOutcome: String?
    /// When the last fresh state came (Unix time).
    public var lastFreshStateAt: Int32?
    /// No send before this (a `FLOOD_WAIT_X` of the diagnostics call).
    public var floodUntil: Int32?
    /// A sign-in on this device not yet recorded.
    public var pendingLogin: Bool
    public var episode: SimDiagnosticEpisode?

    public init(events: [SimDiagnosticEvent] = [], lastServerOutcome: String? = nil, lastFreshStateAt: Int32? = nil, floodUntil: Int32? = nil, pendingLogin: Bool = false, episode: SimDiagnosticEpisode? = nil) {
        self.events = events
        self.lastServerOutcome = lastServerOutcome
        self.lastFreshStateAt = lastFreshStateAt
        self.floodUntil = floodUntil
        self.pendingLogin = pendingLogin
        self.episode = episode
    }
}

/// What the recorder knows at the moment an event happens (a check's: when it started).
public struct SimDiagnosticSnapshot: Equatable {
    public var clientDate: Int32
    public var network: SimDiagnosticNetwork
    public var appActive: Bool
    /// Since this process last saw the app go to the background; nil when it has not.
    public var backgroundSeconds: Int32?
    /// Since the last fresh state, before the event's own state is applied; nil before the first.
    public var cachedStateAgeSeconds: Int32?
    /// The episode open when the snapshot was taken (a check's or a Flow B/A attempt's start), as far as the recorder
    /// knew: the answer that ends the episode is applied before the check's event is saved.
    public var episodeId: String?

    public init(clientDate: Int32, network: SimDiagnosticNetwork, appActive: Bool, backgroundSeconds: Int32?, cachedStateAgeSeconds: Int32?, episodeId: String? = nil) {
        self.clientDate = clientDate
        self.network = network
        self.appActive = appActive
        self.backgroundSeconds = backgroundSeconds
        self.cachedStateAgeSeconds = cachedStateAgeSeconds
        self.episodeId = episodeId
    }
}

/// One iOS check whose outcome is final.
public struct SimDiagnosticCheck: Equatable {
    public var trigger: SimReportTrigger
    public var observation: SimCheckObservation
    public var durationMs: Int32

    public init(trigger: SimReportTrigger, observation: SimCheckObservation, durationMs: Int32) {
        self.trigger = trigger
        self.observation = observation
        self.durationMs = durationMs
    }
}

/// A state the recorder read.
public struct SimDiagnosticStateRead: Equatable {
    public var restricted: Bool
    public var limited: Bool
    public var hasPrompt: Bool
    /// False for the state an earlier launch saved, read at the start.
    public var fresh: Bool
    /// A flow or Verify the user started is running or just got this answer.
    public var userStarted: Bool
    /// It answered a report, a flow's call or a probe (not a push, the saved state or diagnostics' own call).
    public var call: Bool

    public init(restricted: Bool, limited: Bool, hasPrompt: Bool, fresh: Bool, userStarted: Bool, call: Bool) {
        self.restricted = restricted
        self.limited = limited
        self.hasPrompt = hasPrompt
        self.fresh = fresh
        self.userStarted = userStarted
        self.call = call
    }
}

public enum SimDiagnosticObservation: Equatable {
    case check(SimDiagnosticCheck)
    /// Flow B or Flow A ended (they have no check of their own).
    case flowEnded
    /// The first known switch after a sign-in: an event if the marker is set; the marker goes either way.
    case login
    case logout
    case state(SimDiagnosticStateRead)
    /// The app showed the prompt's sheet or notice.
    case promptShown(hasPrompt: Bool)
    /// A report, a flow's call or a probe failed.
    case callFailed(error: String)
}

public let simDiagnosticsMaxEvents = 20
public let simDiagnosticsMaxAge: Int32 = 2_592_000
private let simDiagnosticsMaxSeconds: Int32 = 31_536_000
private let simDiagnosticsMaxDurationMs: Int32 = 3_600_000

private func simDiagnosticsClamp(_ value: Int32, _ limit: Int32) -> Int32 {
    return max(0, min(value, limit))
}

/// 16 lowercase hex digits.
public func simDiagnosticId(_ value: UInt64) -> String {
    let hex = String(value, radix: 16)
    return String(repeating: "0", count: 16 - hex.count) + hex
}

/// A new `event_id` or `correlation_id`, from the system's cryptographic generator.
public func simDiagnosticNewId() -> String {
    return simDiagnosticId(UInt64.random(in: UInt64.min ... UInt64.max))
}

/// A check's trigger: `launch`, `daily` and `push` say whether the app was active.
public func simDiagnosticTrigger(_ trigger: SimReportTrigger, appActive: Bool) -> SimDiagnosticTrigger {
    switch trigger {
    case .launch, .daily, .push:
        return appActive ? .foreground : .background
    case .resume:
        return .resume
    case .recovery, .permissionResult:
        return .recovery
    case .bind:
        return .bind
    }
}

public func simDiagnosticReason(_ observation: SimCheckObservation) -> SimDiagnosticReason {
    guard let authorization = observation.authorization else {
        return .apiError
    }
    switch authorization {
    case .authorized:
        switch observation.hint {
        case .availableHigh?, .availableLow?:
            return .boundReady
        case .unavailableHigh?, .unavailableLow?:
            return .boundMissing
        case nil:
            return .other
        }
    case .notAuthorized:
        return .permissionMissing
    case .restricted, .notSupported:
        return .other
    }
}

/// The codes `last_server_outcome` takes after `error:`: the doc's error table (§15) and six general ones (the server's
/// answers of 2026-12-21).
private let simDiagnosticOutcomeCodes: Set<String> = [
    "SIM_BIND_NOT_IN_SCOPE", "SIM_BIND_MOBILE_REQUIRED", "SIM_BIND_UNAVAILABLE", "SIM_BIND_NATIVE_REJECTED",
    "SIM_BIND_STRONG_PRIMARY_EXISTS", "SIM_BIND_STATUS_INVALID", "SIM_BIND_DIAGNOSTICS_INVALID", "SIM_BIND_TOKEN_INVALID",
    "SIM_BIND_SENDER_MISMATCH", "SIM_BIND_STORE_FAILED", "SIM_BIND_LIMITED", "SIM_BIND_REQUIRED", "PHONE_CODE_EMPTY",
    "PHONE_CODE_INVALID", "PHONE_CODE_EXPIRED", "AUTH_KEY_UNREGISTERED", "SESSION_REVOKED", "USER_DEACTIVATED",
    "BAD_REQUEST", "UNAUTHORIZED", "INTERNAL"
]

private func simDiagnosticFloodSeconds(_ error: String) -> Int32? {
    guard error.hasPrefix("FLOOD_WAIT_") else {
        return nil
    }
    return Int32(error.dropFirst("FLOOD_WAIT_".count))
}

/// `last_server_outcome` for a failed call: the code when the server takes it, a flood wait with its seconds, `other` for
/// anything else. Nil for `ACCOUNT_REMOVED`, which the network's gate makes and no server said (the last value stays).
public func simDiagnosticOutcome(error: String) -> String? {
    if error == "ACCOUNT_REMOVED" {
        return nil
    }
    if let seconds = simDiagnosticFloodSeconds(error) {
        return "error:FLOOD_WAIT_\(seconds)"
    }
    if simDiagnosticOutcomeCodes.contains(error) {
        return "error:" + error
    }
    return "other"
}

private func simDiagnosticsPruned(_ events: [SimDiagnosticEvent], now: Int32) -> [SimDiagnosticEvent] {
    return events.filter { event in
        return Int64(now) - Int64(event.clientDate) <= Int64(simDiagnosticsMaxAge)
    }
}

/// Applies one observation: the last outcome, the episode, the last fresh time, the login marker, and the events it
/// records (only with `recording`), in one step over the saved queue. The queue keeps the newest 20 events, none older
/// than 30 days.
public func simDiagnosticsRecord(_ queue: SimDiagnosticsQueue, _ observation: SimDiagnosticObservation, snapshot: SimDiagnosticSnapshot, recording: Bool, newId: () -> String) -> SimDiagnosticsQueue {
    var queue = queue
    queue.events = simDiagnosticsPruned(queue.events, now: snapshot.clientDate)

    func append(_ trigger: SimDiagnosticTrigger, correlationId: String?, checkDurationMs: Int32? = nil, reason: SimDiagnosticReason? = nil, uiEvent: SimDiagnosticUIEvent? = nil) {
        guard recording else {
            return
        }
        let backgroundSeconds: Int32?
        switch trigger {
        case .foreground, .resume:
            backgroundSeconds = snapshot.backgroundSeconds.map { simDiagnosticsClamp($0, simDiagnosticsMaxSeconds) }
        default:
            backgroundSeconds = nil
        }
        queue.events.append(SimDiagnosticEvent(
            eventId: newId(),
            correlationId: correlationId,
            trigger: trigger,
            network: snapshot.network,
            clientDate: snapshot.clientDate,
            backgroundSeconds: backgroundSeconds,
            checkDurationMs: checkDurationMs.map { simDiagnosticsClamp($0, simDiagnosticsMaxDurationMs) },
            reason: reason,
            uiEvent: uiEvent,
            cachedStateAgeSeconds: snapshot.cachedStateAgeSeconds.map { simDiagnosticsClamp($0, simDiagnosticsMaxSeconds) },
            lastServerOutcome: queue.lastServerOutcome
        ))
        if queue.events.count > simDiagnosticsMaxEvents {
            queue.events.removeFirst(queue.events.count - simDiagnosticsMaxEvents)
        }
    }

    switch observation {
    case let .callFailed(error):
        if let outcome = simDiagnosticOutcome(error: error) {
            queue.lastServerOutcome = outcome
        }
    case let .state(read):
        if read.call {
            queue.lastServerOutcome = read.restricted ? "restricted" : "ok"
        }
        if read.restricted || read.limited {
            let kind: SimDiagnosticEpisodeKind = read.restricted ? .restricted : .limited
            if var episode = queue.episode {
                episode.kind = kind
                queue.episode = episode
            } else {
                let episode = SimDiagnosticEpisode(id: newId(), kind: kind)
                queue.episode = episode
                append(.recovery, correlationId: episode.id, reason: read.fresh ? nil : .cachedServerState, uiEvent: .verifyShown)
            }
        } else if read.fresh, let episode = queue.episode {
            let closes: Bool
            let trigger: SimDiagnosticTrigger
            switch episode.kind {
            case .restricted, .limited:
                closes = true
                trigger = .recovery
            case .prompt:
                closes = !read.hasPrompt
                trigger = .bind
            }
            if closes {
                queue.episode = nil
                append(trigger, correlationId: episode.id, uiEvent: read.userStarted ? .clearedTap : .clearedAuto)
            }
        }
        if read.fresh {
            queue.lastFreshStateAt = snapshot.clientDate
        }
    case let .promptShown(hasPrompt):
        if hasPrompt && queue.episode == nil {
            let episode = SimDiagnosticEpisode(id: newId(), kind: .prompt)
            queue.episode = episode
            append(.bind, correlationId: episode.id, uiEvent: .verifyShown)
        }
    case let .check(check):
        append(simDiagnosticTrigger(check.trigger, appActive: snapshot.appActive), correlationId: snapshot.episodeId ?? queue.episode?.id, checkDurationMs: check.durationMs, reason: simDiagnosticReason(check.observation))
    case .flowEnded:
        append(.bind, correlationId: snapshot.episodeId ?? queue.episode?.id)
    case .logout:
        append(.logout, correlationId: queue.episode?.id)
    case .login:
        if queue.pendingLogin {
            queue.pendingLogin = false
            append(.login, correlationId: queue.episode?.id)
        }
    }
    return queue
}

/// The next batch: the oldest 20 events not older than 30 days, in order; none while a flood wait lasts.
public func simDiagnosticsBatch(_ queue: SimDiagnosticsQueue, now: Int32) -> [SimDiagnosticEvent] {
    if let floodUntil = queue.floodUntil, floodUntil > now {
        return []
    }
    return Array(simDiagnosticsPruned(queue.events, now: now).prefix(simDiagnosticsMaxEvents))
}

/// The queue without the events a send took (others may have been added meanwhile).
public func simDiagnosticsRemoving(_ queue: SimDiagnosticsQueue, ids: Set<String>) -> SimDiagnosticsQueue {
    var queue = queue
    queue.events = queue.events.filter { !ids.contains($0.eventId) }
    return queue
}

public enum SimDiagnosticsSendFailure: Equatable {
    /// No send for this long; reports are not touched.
    case floodWait(seconds: Int32)
    /// `SIM_BIND_DIAGNOSTICS_INVALID`: the batch can never succeed.
    case dropBatch
    /// Tried again at the next chance.
    case keep
}

public func simDiagnosticsSendFailure(error: String) -> SimDiagnosticsSendFailure {
    if let seconds = simDiagnosticFloodSeconds(error) {
        return .floodWait(seconds: seconds)
    }
    if error == "SIM_BIND_DIAGNOSTICS_INVALID" {
        return .dropBatch
    }
    return .keep
}
