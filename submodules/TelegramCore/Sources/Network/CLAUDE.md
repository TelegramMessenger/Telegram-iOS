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
