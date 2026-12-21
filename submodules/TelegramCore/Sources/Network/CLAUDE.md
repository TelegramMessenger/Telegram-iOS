# TelegramCore/Sources/Network — agent notes

The Rust MTProto engine (engine selection, `RustEngineActions`, and the gates a logout must pass) is
`submodules/MTProtoRustEngine/CLAUDE.md`: read it before touching the engine, permanent-key or logout paths here.

## A removed account's network (`NetworkRequestGate`)

- **Every request goes through the network's gate** (`Network.request`, `requestWithAdditionalInfo`, and `Download`'s
  for every worker). Once the account's record is removed (`Network.closeWhenAccountRecordIsRemoved`, started by
  `Account.init`; logged out here or remotely), `closeForRemovedAccount` fails each pending request once with
  `400 ACCOUNT_REMOVED` (cancelled in its engine first) and refuses every later one, which never completes and keeps
  nothing: work that retries on every error (`retryRequest`, 106 uses) lets go instead of looping. Without it a request
  that could no longer be answered (the account's connection paused, a worker waiting for an authorization export) kept
  detached work alive, and with it the network it captures and the account's Postbox, until the process ended (a history
  fill's follow-up, `historyFillStore`). It only follows a removal the account manager made: it never decides a
  logout, and must not be wired to anything that does (`submodules/MTProtoRustEngine/CLAUDE.md`). A refused request
  never reaches the engine, so telemetry does not record it. Tests: `NetworkRequestGateTests`.
- **New request paths go through the gate too** (`requestGate.add(request, to: service)`), never straight to a
  `NetworkEngineRequestService`.
- **Nothing above an engine keeps its disposable once the request is answered.** An engine's disposable may hold the
  request (MtProtoKit's does, through its pending request), and the request's completion holds whoever waits for it:
  kept after the answer, the two hold each other for good. The gate's entry did until #296, and every answered request
  stayed in memory with its payload, so an upload over 1 GB had the app killed for memory. The entry hands the
  disposable over when it is claimed (`Entry.claim`). Tests: `NetworkRequestGateReleaseTests`.

## A frozen session (SIM binding): the hold

India's SIM binding (design: `docs/superpowers/specs/2026-12-07-sim-binding-design.md`) lets the server freeze a
session until the account's SIM binding is renewed: it then answers every call but twenty-one with
`401 SIM_BIND_REQUIRED`. **That 401 is not a lost authorization**: both engines deliver it as an ordinary error (MtProtoKit's
`MTRequestMessageService`, the Rust engine's `rpc::is_sim_bind_required` and `rustEngineAuthorizationRequiredAction`),
never a logout, a token transfer or a temporary key reset. Keep it so whenever a 401 path changes.

- **The gate holds** (`NetworkRequestGate`, in every process). A request answered `SIM_BIND_REQUIRED` is not
  completed: it waits at the gate, which turns held, and while held every later call but the allowed ones waits before
  the engine. Main-session and worker (`Download`) requests alike. Callers and state sync see nothing but a slow request,
  so none of them gives up and nothing in `Sources/State` knows about it.
- **The allowed calls** are `simBindAllowedFunctions`, by constructor id (the SIM-binding calls,
  `account.getAuthorizations`, `account.resetAuthorization`, `auth.resetAuthorizations`, `help.getConfig`,
  `help.getAppConfig`, `auth.logOut`, and since the spec of 2026-12-19 `account.registerDevice`,
  `account.unregisterDevice`, `langpack.getLangPack`, `langpack.getDifference`, `langpack.getStrings`). An allowed call
  answered `SIM_BIND_REQUIRED` fails as usual. `testAllowedFunctionIdsMatchTheSchema` pins the ids against the
  generated functions: update both together.
- **Only the main app releases.** `SimBindStateContext` (made by a non-supplementary `Account`) reads
  `account.simBindState` through its own update sink and its own `account.getSimBindState` probes, outside state sync,
  whose queue may be stopped behind a held request. A fresh state without `restricted` calls `releaseSimBindHold`,
  which sends every waiting request again in the order they were first added. A state never starts a hold. Probes:
  when a hold starts, and while held or last reported restricted on the foreground, a session reset and the connection
  coming online; a failed one again after 1 s doubling to 60 s. An extension's network has no context: its requests
  wait until it is killed.
- **A late refusal is sent again, not held** (the server's note of 2026-12-20: a 401 is judged against the latest
  state, not by when it arrives; design `docs/superpowers/specs/2026-12-20-sim-binding-part3-followups-design.md`). The
  context calls `releaseSimBindHold` on every fresh state without `restricted` and `releaseSimBindLimited` on every one
  with neither `restricted` nor `limited`, waiting or not; the gate counts them, and each send keeps the counts it went
  out under. A `SIM_BIND_REQUIRED` (or `SIM_BIND_LIMITED`) to a send older than the latest such state goes again at
  once while the gate is not held: no hold, no park, no probe. Its resend is newer than the state, so a refusal of it
  holds or parks as before (one extra send at most). The context's release bookkeeping (the timestamps the next
  probe backs off from) still runs only for a real release.
- **The state is saved per account** (`PreferencesKeys.simBindState`, `SavedSimBindState`, Part 2: design
  `docs/superpowers/specs/2026-12-18-sim-binding-part2-design.md`): every fresh one, as the server said it (the debug
  simulation is laid over it on reading, never saved). A launch whose saved state is restricted probes at once, hold or
  not, so a freeze lifted while the app was not running lifts within one answer. `TelegramEngine.AccountData.simBindState()`
  is the saved state (with the simulation in DEBUG builds); the context holds the Postbox weakly. A saved state never
  releases or starts a hold: only a fresh one releases.
- **The server revised layer 239 in place on 2026-12-19** (`account.simBindState#61636c5`: `limited`, `prompt`,
  `next_check`, `last_seq`; `account.confirmSimBind#5a552844`). A build on the earlier definition cannot parse a state:
  the answer becomes a `TL_PARSING_ERROR` that MtProtoKit sends again for good, and a pushed state is dropped, so a
  frozen session is never released. A change to these constructors must be in the schema before the server sends it.
  The new fields are read and saved (`SimBindState`, `SavedSimBindState`, whose fields of the revision are optional so
  that a state saved before it still reads).
- **The frozen screen follows `restricted` only** (`AuthorizedApplicationContext`, `SimBindingScreen`,
  `SimBindingModel`): shown from the saved state before the root is first shown (the context's readiness waits for that
  read, made beside the root's own loading, never before the context is: the launch path has no hop for it), slid up
  when a state turns restricted (playback, a system Picture in Picture closed without bringing the gallery back, this
  account's call and every UIKit modal, a share sheet and Apple Pay too, go first), lifted by a fresh state without
  `restricted`. It is a navigation controller in the window's top layer at `PresentationSurfaceLevel.simBinding`, below
  the passcode lock, so its own alerts show inside it (`windowPresentationRoute`) while the hidden app's go under it.
  Its Devices opens Active Sessions in a reduced mode (`recentSessionsController(simBindRestricted: true)`), whose calls
  are allowed ones (no QR linking, no bot); the session the server marks `sim_bind_primary`
  (`AccountSessionFlags.simBindPrimary`) reads "Main device for SIM checks". Its Hindi is a draft in `SimBindingModel`
  (`simBindingHindiText`) until a native speaker reviews it. With the server's SIM binding UI on and a device that can
  confirm, it also offers Verify or Make Main Device (`simBindingFrozenButton`), which open SIM Verification inside it.
- **`limited` parks requests one by one** (Part 3: design `docs/superpowers/specs/2026-12-20-sim-binding-part3-design.md`,
  G). A non-allowed request answered `403 SIM_BIND_LIMITED` (never with `restricted`) waits at the gate in a second set,
  apart from the hold's, in every process; parking does not make the gate held, so later requests still go out and
  each refused one parks after its own 403. An allowed call answered 403 fails as usual. `releaseSimBindLimited()`
  resends the set in first-added order when a fresh state says neither `limited` nor `restricted`; the hold's release
  and this one never touch each other's set. Past `simBindLimitedCap` (500) the oldest fails with its 403. A request
  refused again soon after a release waits for the next probe, on the same backoff as a hold started again. A park
  runs a listener outside the lock: the context probes if its last state did not say `limited`, and emits
  `limitedEvents` (the app's toast). `close()` fails both sets once.
- **The lineage** (`PreferencesKeys.simBindLineage`, `SavedSimBindLineage`, apart from the saved state): every report
  and native confirmation takes its `seq` in one Postbox transaction (`simBindNextSeq`: the largest of the stored one + 1,
  the last fresh state's `last_seq` + 1 and the clock in milliseconds), built only after it commits; a retry sends the same bytes, a new
  snapshot takes a new seq. Logout or a reinstall loses it, which starts a new lineage. One report in flight per
  account and no outbox. Only the main app allocates.
- **Routine reports** (`SimBindReporter`, spec D): the main app, this device the main one (whatever `sim_bind_enabled`
  says, since the server's note of 2026-12-20: the role from the last fresh or saved state, never the debug overlay), the iOS
  check available (iOS 27, `SimStatusChecking`, set by the app: `setSimStatusChecker`; TelegramCore never imports
  CoreTelephony), the number known, neither `restricted` nor `limited` (except for a push), no flow running and no
  report in flight. Triggers: `launch` (once per process), `resume` (both at most once an hour from the persisted
  `lastRoutineReportAt`), a due `next_check` (`daily`, before launch/resume; handled once, answered or not: a check iOS
  threw or a refused report handles it too, or the diagnostics answer to that check's event, a state with the same
  token, starts it again, a loop for as long as iOS throws) and the silent push (`push`, unless a report was answered
  in the last 60 s). A cached check, never iOS's prompt: only a tap calls
  `requestAuthorization`, and a tap's check always calls it, whatever iOS cached (it matches the number against the
  device's plan, which is what `fresh` reports: `simCheckRequestsAuthorization`). Sent without the network's automatic
  flood wait; `FLOOD_WAIT_X` stops routine reports for X s, `NOT_IN_SCOPE` and `MOBILE_REQUIRED` for the process. With
  the UI on, probes are added: once when the switch is first seen on, on the foreground past an hour since the last
  fresh state, and while `limited` as while restricted.
- **Binding and verifying** (`SimBindFlows`, `TelegramEngine.AccountData`'s `startSimBind*`, `simBindProgress()`):
  Verify Now / Allow SIM Check (an interactive report), Flow C (native: `requestSimBindNative`'s nonce, an interactive
  check, `confirmSimBindNative`), Flow B (SMS: the challenge, the app's composer, `confirmSimBindOutbound` polled
  until the challenge expires; a token is never sent after its expiry) and Flow A (a code). One flow at a time; while
  one runs, routine triggers are dropped. A state read apart from a binding call's own answer (a push or probe while
  the SMS is awaited, the probe after `STORE_FAILED` or `TOKEN_INVALID`) proves the binding only if this device is the
  main one and, when it already was as the flow began (the last fresh state, else the saved one), the server asks
  nothing more of it (`simBindStateProvesBinding`): a frozen main device is `bound && primary` before it binds.
  `SimBind`'s lines never carry the number, the token, the nonce or the code (the network's full log, off unless
  turned on, prints the calls' arguments as it does a login code's).
- **What the app shows** (`SimBindingCore`, `SimBindingScreen`, the rules in `SimBindRules`, host-tested): SIM
  Verification (`makeSimVerificationScreen`); the server's `prompt` as a sheet over a free chat list at most once per
  `sim_bind_prompt_interval`, then a chat-list notice (`ChatListNotice.simBinding`) closable for one interval; `limited`
  as a notice that cannot be closed and a toast at most every five minutes; a Privacy and Security row while
  `required`; right after a sign-up the server marked `sim_check_required`, the sheet before the forced password setup
  (`AuthorizedApplicationContext`, `ApplicationContextSimBinding.swift`). The silent push (`loc_key`/`loc-key`
  `VERIFICATION`, `custom.sim_bind` 1, `simBindIsVerificationPush`) makes that account report in the main app
  (`reportSimStatusForPush`, holding background time through its important task for at most 25 s) and is dropped with
  no content by the notification extension. With `sim_bind_enabled` off nothing of this runs or shows except the
  hold, the frozen screen, `limited`'s parking with its passive notice and toast, and the main device's routine and
  push reports (not the probes the UI adds).
- **Diagnostics** (Part 4: design `docs/superpowers/specs/2026-12-20-sim-binding-part4-diagnostics-design.md`, the
  server's §12). While the account is in the server's cohort (`sim_bind_diagnostics`, `simBindDiagnosticsSwitch`:
  unknown while the app config has no data, then off or on), the main app records what SIM binding did on this iPhone
  and sends it with `account.reportSimBindDiagnostics`. Every decision is a pure function in `SimBindRules`
  (`simDiagnosticsRecord`, `simDiagnosticsBatch`, `simDiagnosticsRemoving`, `simDiagnosticsSendFailure`); the queue
  (at most 20 events, none older than 30 days, with the episode, the last server outcome, the last fresh state's time,
  `floodUntil` and the login marker) is saved at `PreferencesKeys.simBindDiagnostics` (60) as JSON in a one-field
  entry, since Postbox's encoder has no single-value container for its string enums. The recorder
  (`SimBindDiagnostics`, owned by `SimBindStateContext`, on its queue) takes each observation's snapshot (time,
  network, seconds in the background), applies it in one transaction and sends: the reporter's and the flows' checks
  (snapshot when the check starts, saved once its outcome is known), a Flow A/B ending, every state (episodes:
  `restricted` and `limited` open from the state, a prompt when the app shows it through `simBindPromptShown()`, the
  sheet or the chat-list notice; `verify_shown` once per episode, `cleared_tap`/`cleared_auto` when it closes), a
  SIM-binding call's error (the outcome only), the sign-in (`pendingLogin`, set in `initializedAppSettingsAfterLogin`,
  recorded at the first start whose switch is known on). What is observed before the switch is known (right after a
  sign-in, until `help.getAppConfig` answers) waits in memory and is applied with its value. The app's state comes from
  `AccountApplicationInForeground.reported`, nil until the app first sets it (`get()` still reads the old placeholder
  false): a check saved before then waits for it, a check active at its end is a foreground one, `background_seconds`
  counts only from a real foreground→background edge, and a prompt shown while the app is not active is recorded when
  it next is, if the state still has one. A check's and a Flow B/A attempt's event keeps the episode open at its start
  (`SimDiagnosticSnapshot.episodeId`), though its answer closes the episode first. With the switch off the recorder's
  state stays current but nothing is recorded or sent; the queue ages out. One call in flight, the oldest 20 in order,
  `automaticFloodWait: false`: the answer's state goes to the context like any fresh one and the sent ids leave the
  queue; `FLOOD_WAIT_X` saves
  `floodUntil` and arms a timer (the reporter's flood wait is apart); `SIM_BIND_DIAGNOSTICS_INVALID` drops the batch;
  any other error keeps it for the next save, start, foreground or switch-on. Every event carries `subscriptions: []`
  and `active_subscription_count: 0` and never the number, a code, a token, a nonce or an error text outside the
  server's list (`simDiagnosticOutcome`: §15 and six general codes, a flood wait with its seconds, else `other`;
  `makeInputSimBindDiagnosticEvent` sets only flags 0-5, 9, 10, 14). **Before `auth.logOut`**:
  `simBindLogOut` runs `simBindDiagnosticsBeforeLogout` (a `logout` event and one batch, the whole step under a 5 s
  timeout, never an error) and then the same `auth.logOut`, in every case; only when `managedCleanupAccounts` is
  called with `runsSimBindDiagnostics: true`, which only the main app passes. It decides no logout and changes none.
  Logs: `diagnostics: recorded …`, `sent N`, `flood X s`, `invalid batch dropped (N)`, `logout attempt
  <sent|skipped|timed out>`.
- **Open**: the notification and share extensions and incoming calls (CallKit) of a frozen or limited account show
  nothing of it; their requests wait at the gate. The silent push must never come on a VoIP token:
  `AppDelegate.pushRegistryImpl` would report an "Unknown" CallKit call for it (iOS ends an app that reports none) and
  make no SIM report. The server's sender skips VoIP tokens from iOS 14.4 on and is to drop the type for this push
  altogether (its answer of 2026-12-21). Under `#simbfast` a bound main device keeps `prompt` bind: the prompt lead is
  clamped to the 30-minute validity, so it is always due; the server is to shorten the lead there (180 s proposed), and
  only then can "bound, no prompt" be tested with that tag. To be measured on a device: `requestAuthorization` when
  already authorized, the status after a decline or with the SIM removed, `canSendText()` without a SIM. Production
  refuses no method with `SIM_BIND_LIMITED` yet; `#simblimit` refuses `messages.getDialogs` only, and only for an
  account outside the server's gate and new-registration cohorts, which freeze the session (401) instead.
- **Close drains it**: `close()` (the account's removal) fails every waiting request once with `ACCOUNT_REMOVED`.
- **Debug**: Debug Settings ▸ SIM BINDING ▸ "Simulate SIM Freeze" (`SimBindDebug.simulatesFreeze`, DEBUG builds)
  answers non-allowed calls `SIM_BIND_REQUIRED` at the gate without sending them and reads every state as
  `restricted`; "Simulated SIM Role" (`SimBindDebug.simulatedRole`) sets `bound` and `primary` in the simulated state,
  for each text of the frozen screen. Both are kept across launches. A simulated freeze covers Debug Settings too, so
  the frozen screen has "Stop Simulating (Debug)"; turning the simulation off probes at once while held, and the
  server's state releases the hold. Part 3 adds "SIM Binding UI" (`SimBindDebug.uiOverride`: Server, On, On + Native),
  "Simulated SIM Check" (`SimBindingCoreDebug.simulatedCheck`: Real or one of iOS's answers; from Not Authorized a tap
  asks a stand-in alert), "Simulated Prompt" (laid over the state, never saved), "Simulate Limited" (the gate answers
  sending calls `403 SIM_BIND_LIMITED` without sending them) and "Simulate SMS Capability" (the composer becomes an
  alert). Part 4 adds "SIM Diagnostics" (`SimBindDebug.diagnosticsOverride`: Server, On; On records and sends whatever
  the server says, and the server keeps nothing for an account outside its cohort) and "Diagnostics Queue" (the queue's
  length, `simBindDiagnosticsQueueLength()`). All are kept across launches; reports and flows still go to the real
  server, so success needs a test-DC account in the SIM scope. Logs: tag `SimBind`; each report's status line carries
  its status, trigger, seq, `fresh` and iOS's fields (`simStatusReportLogDescription`).
- **A resend's caller holds the request's disposable already**, so it can cancel while the engine takes the resend: the
  gate then disposes the engine's disposable itself (`Entry.setCancel`'s `.claimed`), or the request is sent anyway.
- Tests: `Tests/SimBind/NetworkRequestGateSimBindTests`, `NetworkRequestGateResendTests`,
  `NetworkRequestGateSimBindLimitedTests`, `SimBindStateContextTests`, `SimBindLineageTests`, `SimBindReporterTests`,
  `SimBindFlowTests`, `SimBindSignUpTests`, `RecentAccountSessionSimBindTests`, `SimBindDiagnosticsStoreTests`,
  `SimBindDiagnosticsTests`, `SimBindDiagnosticsCheckTests`, `SimBindDiagnosticsLogoutTests`,
  `AccountApplicationInForegroundTests`; the rules: host
  `swift_test`s `//submodules/SimBindRules:SimBindRulesTests` and
  `//submodules/TelegramUI/Components/Settings/SimBindingModel:SimBindingModelTests`; the push:
  `NotificationSimBindPushTests` (`//Telegram/NotificationService:NotificationServiceTests`); the window route, an early
  dismissal and a root installed under the block (hidden from VoiceOver): `DisplayTests`
  (`WindowPresentationRouteTests`, `PresentationContextEarlyDismissTests`, `WindowRootAccessibilityTests`).

## Network telemetry (`NetworkTelemetry`)

TelegramCore records every request of an account's network above the engine (`RecordingNetworkEngine.swift`), so
MtProtoKit and the Rust engine are measured by the same code: per-method counts, retries, failures and latency buckets
for a server-driven A/B, and a `NetworkFailureRecord` for every failed, abandoned, dropped, slow or stalled request with
the context to reproduce it (connection timeline, latency p50/p90, estimated requests in flight, retries). Records
persist in `<account>/network-telemetry/` and are reported through `help.saveAppLog` (`network_telemetry_summary` /
`network_telemetry_failures`) while the app config sets `network_telemetry_enabled`; `network_telemetry_variant`
labels the arm. A period ends when it is reported and when the variant, app or system version, or layer changes, so a
report can carry several summaries, each with its own labels. Debug builds always record and never report on their
own. `mtproto-bench replay` (engine repo README) turns records back into bench runs against the test server.

None of this shows up as a build error:

- **Recording off must cost nothing.** The wrapper is installed only when recording, so with it off the request path
  carries no telemetry code. A/B every request-path change three ways (baseline, off, on) with
  `mtproto-bench tc --suite torture --only million-clean`. Recording on costs ~0.4 µs per request (~13% at the 250k
  req/s ceiling).
- **Keep per-request work off the engines' serial queues.** A success appends one sample under an `os_unfair_lock`;
  counting happens in batches on a utility queue. Aggregating inline, a shared list written by the issuing thread, or
  any extra per-request object that outlives `add` and crosses threads cost 33%, 13% and ~10%. So the state
  lives inline in `NetworkEngineRequest`, the engine's own disposable is returned unchanged, abandonment is noticed in
  the request's `deinit` (engines must release a request once it is cancelled), and only one request in eight is
  watched for stalls.
- **Only active waiting counts.** The main session's pauses mark the app suspended. Time spent suspended and server
  flood waits never count toward slow, stalled or abandoned; a stall is counted only from when the connection last
  came up; requests that waited through a suspension or a flood wait stay out of the latency histogram. The clock is
  `CLOCK_UPTIME_RAW`, so device sleep does not count either. `dropped` (an engine returning `EmptyDisposable`) exists
  only where an engine refuses requests (Rust and the switching wrapper), so leave it out of engine comparisons.
- **Anonymization is enforced by tests.** `testReportedFieldsAreAllowlisted` pins every key that leaves the device.
  Method names come from `FunctionDescription.name` only, never from `shortMetadata.description`: `upload.getWebFile`
  passes its full description, URL included, as short metadata, and a request's metadata keeps every argument (upload
  parts too), so nothing kept for counting may hold it. Error texts must be upper-case server constants (anything else
  becomes `OTHER`) and lose numbers and tokens; request sizes are rounded up to a power of two.

## Request ids and session resets

- **Every request has an id** (`NetworkRequestId`, on its `WrappedRequestMetadata`, given when the metadata is made:
  one lock and an increment, unique in the process); `Network.request(…, started:)` tells the caller its id as the
  request is handed to the gate. Engines pass the metadata through unchanged, so an id names the same request in
  every engine.
- **A session reset says which requests stay valid** (`NetworkEngineUpdateSink.networkSessionDidReset(valid:)`,
  `NetworkSessionResetValidRequests`, then `UpdateGroup.reset(valid)`). A reset is reported for every server
  `new_session_created`, every client-side session change (MtProtoKit `mtProtoDidChangeSession`, Rust
  `LocalSessionReset`), `updatesTooLong` and Rust's lost updates; only the first two list ids. An id is listed only for
  a request still pending in the engine when it reads the change (no answer received; sent or not): the new session
  answers it, since it accepted it, the engine sends it again, or it has not gone out yet. A request whose answer the
  engine received is never listed; one the caller made but the engine does not hold yet is not either (one extra poll,
  never a missed one). MtProtoKit reads `MTRequestMessageService.pendingRequestMetadata` from its update sink service,
  which `MTProto` calls before the request service; the Rust engine names its pending requests in `UpdatesReset`'s
  payload (`submodules/MTProtoRustEngine/CLAUDE.md`). The state manager's use (a reset its running getDifference will
  answer starts no second poll): `docs/state-sync.md`, "The core path". The ids cost ~4 ns per request at `-O`.

## The launch lead (launch sync time, Part 3)

- **An authorized main-app account's network sends its first sync request alone.** `initializedNetwork(…,
  awaitsLaunchLead:)` (true only for the authorized, non-supplementary account network, never in an extension) tells
  the main session `awaitLaunchLead()` right after making it, and the network's `launchLeadAvailable` is taken exactly
  once: the request that swaps it at its start (`request(…, asLaunchLead: true)`; `requestDifference` on both paths, the old
  path's fresh-login `getState`, a first launch's batch for all four of its requests) carries
  `NetworkEngineRequestOptions.isLaunchLead`. The Rust engine holds everything else on that connection until the
  lead's first answer (its gate and proof: `submodules/MTProtoRustEngine/CLAUDE.md`); MtProtoKit ignores both.
- **Every `NetworkEngineSession` implements `awaitLaunchLead`** (a requirement with no default): wrappers forward it.
  The switching wrapper (macOS) also calls it on a replacement session while a lead it carried is outstanding (added,
  neither completed nor cancelled: `NetworkEngineRequest.launchLeadEnded`), so a switch mid-launch keeps the lead
  first, and one after its answer holds nothing back (`NetworkEngineDrainTests`).

## The launch request counter

`LaunchRequestCountingNetworkEngine` wraps an account network's engine, outermost, only when the environment has
`TG_LAUNCH_SYNC_REQUESTS=1` (a measurement launch, `tools/launch_sync_timeline.py`): it counts the requests sent before
the chat list's title first clears into the account's `LaunchSyncTimeline`, by the method name telemetry uses. Without
the flag nothing of it is on the request path, so it needs none of the three-way A/B above.

## Media downloads (`FetchV2`)

- **A file's parts come from its highest priority first** (`fetchV2PriorityRanges`, `fetchV2TakeNextPart`,
  `FetchV2PrioritySelectionTests`). A range asked for at two priorities is only in the higher bucket, and a taken part
  leaves every bucket, so no byte is fetched twice. A lower bucket of a file waits until the higher ones are empty: the
  chat preload of a quality file (`.default`) waits behind the player streaming it (`.elevated`), for as long as the
  player's buffer takes to fill. Parts in flight are never preempted. Across files the order is
  `MultiplexedRequestManager`'s: `pushPriorityDownload`, then FIFO.
- **`DownloadThroughputMeter`** (one per `Network`) takes every media part's bytes and engine send-to-receive time
  (`requestWithAdditionalInfo`; a part without a duration is not recorded) and reports bits over the union of the
  parts' intervals in the last 120 s, nil below 512 KB. It feeds no telemetry; `TelegramEngine.resources` exposes it
  for the HLS player's first estimate. In debug builds with `-debugNetworkProfile`, `DebugNetworkShaper` reports a held
  response's network time as the shaped link's, so the meter measures the simulated network.
- **A refreshed file reference is not kept across fetches:** each fetch of a file starts from its caller's reference.
  The refresh log line says "again in this process" when one resource is refreshed twice, the evidence for whether a
  cache is worth building.

## Premium speed limit toasts (`NetworkSpeedLimitedEventState`)

- **The server throttles a media part of an account without Premium with `420 FLOOD_PREMIUM_WAIT_<seconds>`**, which
  both engines read into the error context; the request's error policy reports it to its `onFloodWaitError` whatever the
  seconds, `_0` too (`networkRequestErrorPolicy`). Uploads (`MultipartUpload`) and downloads of a message's media
  (`FetchV2`, `MultipartFetch`) turn it into `networkSpeedLimitedEvents`.
- **One period per direction**, an hour unless the app config's `upload_premium_speedup_notify_period` says otherwise,
  kept in memory: a download toast leaves the upload one free. **A period starts only when a screen claims an event to
  show it** (`claimNetworkSpeedLimitToast`), so a toast nobody saw spends nothing, and of two screens that receive one
  event only one shows it. The chat shows it only while the app is active and the chat is the one the user is on with nothing
  over it (`isInFocus`, `canReadHistoryValue`, `traceVisibility`; a chat embedded in another screen never shows it); a
  throttled transfer reports again with its next part. Tests: `NetworkSpeedLimitedEventTests`.
- **Debug**: Debug Settings ▸ PREMIUM SPEED LIMIT ▸ "Simulate Speed Limit" (`NetworkSpeedLimitDebug`, DEBUG builds)
  answers every media part once with `FLOOD_PREMIUM_WAIT_0` at the gate, before sending it, and turning it on lets both
  toasts show again.
