# Message widgets in an Enhanced Security extension, switched on by the server (iOS 26 and later)

2026-11-12. Draft for approval. Evidence: the throwaway spike in `.superpowers/research/es-extension/` (its README has
every table; runs on an iPhone19,4, iOS 27.2.1) and `.superpowers/research/widget-memory/`.

## Why

A widget arrives inside a message from anyone, and its script runs in our QuickJS fork, which has had several remote
code execution bugs recently. Today the whole widget runtime (QuickJS, the DOM, gumbo, litehtml, the Render layer)
runs inside the app, so a memory bug in any of it gives an attacker the app: the user's messages, session and keys.

On iOS 26 and later an app can run code in an **Enhanced Security helper extension**: a separate process, launched by
the app, in a tight sandbox, with Apple's memory-safety hardening (a hardened allocator, hardware memory tagging,
and pointer authentication for arm64e code). Moving the runtime there turns such a bug into a crash of a process that
holds nothing but widgets.

Isolation has costs (×1.11 time, one ~35 MB memory budget for all widgets, CPU limits on the wall clock, every widget
lost when the process dies), so it is an emergency mode: widgets run in the app as today, and the server switches
iOS 26+ to the extension while a published vulnerability is unfixed in the installed version, until users update.

## Goals

- **Normally, widgets run in the app on every iOS version, exactly as today.**
- **When the server says so** (isolation on), every widget's runtime on iOS 26 and later runs in one Enhanced Security
  extension process, and nothing of `WidgetRuntime` executes in the app. Widgets already running move there at once.
- On iOS 15 to 25 isolation is unavailable; the server decides whether widgets there keep running in the app or are
  turned off while it is on.
- Widgets look and behave the same on both paths: the same layer trees, the same main-thread wait policy, the same
  limits (but the clock, below).
- The app treats everything that comes back from the extension as untrusted and checks it.

## Non-goals

- Protecting iOS 15 to 25 (the wasm2c sandbox work is not part of this).
- A process per widget. One process for all widgets is accepted: a compromised widget can read and change the other
  widgets' script state, never the app's.
- Sandboxing the app's painter, or changing widget-sandbox's limits other than as stated below.

## Anti-goals (a failure even if it works)

- **No automatic fallback into the app while isolation is on.** If the extension cannot start or keeps dying, widgets
  show the "please update" pill, never an in-app runtime: a widget must not be able to crash the extension to get itself
  run unsandboxed. Only the server turning isolation off moves widgets back into the app.
- **No private API** (App Review rejected undeclared libicucore symbols before): no `proc_pid_rusage`, no undeclared
  SPI.
- **The main thread never waits on the extension beyond today's cap** (20 ms per run-loop turn), and never blocks on an
  extension that is starting, hung or dead.

## Decided by the user

- An Enhanced Security helper extension, iOS 26+ only (2026-11-12).
- **Widgets run in the app normally; the server switches to the extension while a published vulnerability is unfixed,
  until users update** (2026-11-12).
- **Accepted for the first version: a compromised extension acts in every widget's name** (2026-11-12). The app's
  re-checks prove a call followed a tap on that widget, not that the widget's own code made it, so a process taken over
  through one bot's widget can answer a tap on another bot's widget with that bot's wallet window (amount and
  destination still shown and confirmed), link, request or copy. Separating bots (several extension bundles, each with
  its own budget) is a later option.
- One extension process for all widgets (2026-11-12).
- iOS 15–25 run in-process like today (2026-11-12).
- Drawing (tiles) happens in the app, from the layer tree the extension publishes (2026-11-12).
- **Inside the extension the CPU limits run on the wall clock**: the 500 ms slice, the JS quota, the main-thread window,
  the demotion threshold and the boot exemption (2026-11-12). The in-app runtime keeps the widget thread's CPU clock
  (the 2026-10-30 parity decision stands there).
- litehtml's declaration cache is bounded first (done: master `051ac13dd5`, twidget edit 129).

## Measured facts the design rests on

| Fact | Value |
|---|---|
| Runtime in the extension | Runs unchanged; 420/420 corpus documents give identical layer trees (also with memory tagging enforced) |
| Speed, hardened extension vs plain in-app runtime | ×1.11 wall over the corpus; XPC's share negligible |
| XPC round trip (Codable, `sendSync`) | 22–26 µs small, 31 µs 64 KB, 112 µs 1 MB (p50) |
| Extension start | 15–27 ms to the first reply; ~180–200 ms on the simulator |
| Process lifetime | One process per extension identity: `AppExtensionProcess.invalidate()` does not end it, a new session reuses it |
| Crash | The pending call fails within 0.4 ms, `onInterruption` fires, the next launch gets a new process |
| Memory limit | The process is killed at ~35 MB (no crash report is written for it) |
| Per widget (booted, run, no drawing) | ~1.5 MB median document (22 fit), ~3.9 MB the boarding pass (8 fit), hardened build |
| Sandbox | No file writes, no network (`connect` EPERM), no keychain, no IOSurface, no Metal |
| What works inside | CoreText (fonts, CJK/Arabic/emoji fallback, identical widths), Foundation locale formatting, ImageIO, the wall clock |
| CPU clocks | All denied (thread and process clocks read 0 with EPERM; `thread_info`, `getrusage` fail), hardened or not |
| Memory tagging (A20 Pro) | Catches a use-after-free at the write. Soft mode only reports (the corruption then crashed the process); hard mode kills at the write |
| Hardened build without arm64e | Runs: an arm64-only extension with the Enhanced Security entitlements passed the corpus (×1.11) and hard-mode tagging killed the use-after-free; pointer authentication adds to it, it is not required |
| Layer tree size (text dump, a proxy) | Median 10 KB, p90 43 KB, max 252 KB per document |
| Build | Xcode writes the app's extension point as a static plist (`Extensions/<App>.appexpt`); the extension's Info.plist needs `EXAppExtensionAttributes.EXExtensionPointIdentifier` written by hand; the extension needs the Enhanced Security capability on its App ID |

## The design

### Two transports, one protocol

The app keeps one task-and-snapshot protocol between `MessageWidgetInstance` (main) and a widget's core, with two
implementations:

- **In-process**: today's `MessageWidgetCore` on `MessageWidgetPool`. The normal mode on every iOS version, and the
  tests'.
- **Extension**: the same core logic in the extension process, reached over XPC. Used on iOS 26+ while isolation is on.

Everything above the protocol (the registry, the bubble, the wait policy and handshake, visibility, demotion, the
bridge's handling, storage, the request and wallet coordinators) is shared and does not know which transport runs the
widget. The main thread's 20 ms wait per run-loop turn, the mailbox of late snapshots and the placeholder height stay as
they are; an extension that has not answered yet is a task not done.

### The split

| In the extension | In the app |
|---|---|
| `WRSession` per widget (QuickJS, DOM, gumbo, litehtml, Render, the runtime's own policy checks) | `MessageWidgetInstance`, registry, bubble, touch handling, wait policy |
| `CoreTextRenderHost`: font metrics, shaping, ImageIO decoding | `WidgetTreeRenderer` and `LayerTreePainter`: the tiles, effects, the frozen badge |
| Canvas rasterization (`CanvasBitmap`; scripts read pixels back) | The bridge (links, requests, wallet, copy, haptics), storage, state, polling |
| Intl answers (`WidgetSandboxIntl`, Foundation) | The checks on everything that comes back |
| Its own threads (the pool's shape: a serial queue per widget, two widget threads, 8 MB stacks) | |

A task goes in (boot with its HTML, context, state and storage; width, theme, safe area, reduced motion, visibility;
touches; timers, wakes, frames; state changes and request outcomes; the selection export). A snapshot comes back with
what today's `WidgetSnapshot` carries, plus the layer-tree change, the bridge calls the task made, storage commits and
diagnostics.

As built (M4): the core and its values live in UIKit-free modules both processes link (`WidgetCoreKit`,
`WidgetCoreValues`), and the extension runs the app's own `MessageWidgetCore` per widget. A task's reply is the core's
report (`WidgetCoreReport`: its state, bridge calls, press, selection, diagnostics, CPU), the publish (the layer-tree
codec's message), the storage commits and the pending wakes (`CACurrentMediaTime()` seconds, a clock both processes
read alike), which the app times on its run loop and asks for by id. The app derives the size, the tiles, what needs
drawing, the task's kind and the order from its own renderer and drawer, never from the reply. Every corpus document
gives the same snapshots, trees, tiles and wakes through both transports (`TransportEqualityTests`).

### Drawing in the app, and the decoder as the trust boundary

**The extension sends each task's latest tree whole**, or "unchanged" when it is the one it sent last, with the changed
rects and the content size (the user's decision, 2026-11-13: "whole trees is ok for now"). The painter paints the whole
flattened tree anyway, the runtime's post-boot mirror ops are read only by tests and cover only a task's last publish,
and a tree is small: over the corpus a message's structure is 3 KB at the median, 47 KB at p99 and 664 KB at most, while
XPC moves 1 MB in ~0.2 ms. Patches stay possible: the format has a version. The app keeps each widget's tree and paints
tiles from it as today. **Text crosses as strings with their font description** (litehtml's `font_description`), and the
app's painter makes the font and shapes the text as `LayerTreePainter` does today (`LHContainer::draw_text`); the glyph
runs the extension measured cross too, for the dump and `samePaint`, never for painting. Both processes see the same
system fonts, so the layout and the paint agree (my call: the painter stays as it is, and the app already shapes text
authors control in every chat message). Images and canvas snapshots cross as decoded pixels (there is no IOSurface in
the sandbox), once: the encoder and the decoder hold the same images and a tree refers to them. A canvas crosses whole
at each repaint for now; whether to send the region that changed, or XPC shared memory, is measured with the transport
(a game's canvas is ~6 MB a frame at 3x).

The app's decoder is the boundary (`LayerTreeCodec.h`, M3): a fixed binary format, read with explicit bounds, and
refused whole (the widget stopped, `render-internal`) on any violation. Its limits (`CodecLimits`, each with a test)
come from the corpus with margins and the runtime's own caps: entries, nesting depth (≤ 1,024; the corpus reaches 507),
glyphs, text and string lengths, fonts (family length, size ≤ 4,096 px, shadows), gradient colour points (≤ 16,384: a
repeating gradient unrolls into up to 8,192), path ops, image and canvas sizes and byte counts, `calc()` trees (their
size, and their largest possible value: ≤ 10⁷ px), font weights (CSS's 1…1000), Isolated layers nested (≤ 4: only an
`<svg>` makes one, and it is a leaf), and the pixels a widget's images hold across messages (≤ 112 MiB as BGRA, the most
an honest widget reaches in the app: 24 MiB of decoded images counted in ImageIO's own format, a grayscale image's byte a
pixel, plus 16 MiB of canvas); numbers finite, except that a rect may be unbounded (±infinity, never NaN: an opacity-0
group in a fixture has infinite bounds). The structure's size is checked before the layers are read. The family is
reduced by the font policy again in the app. It never parses an SVG or any other format. The decoder is fuzzed under
ASan and UBSan, and every corpus document's publishes round-trip exactly. A tree past a limit is not sent: that widget
stops on the extension path while it would run in the app (none of the corpus does).

### What the app checks again

What the runtime checks today protects the app only while the runtime is trustworthy. On the extension path the app
re-checks, independently of anything the extension says:

- **Gestures and permissions.** The app records which tasks it delivered as taps (with their activation) and grants a
  bridge call only if it came back from such a task: `openLink`, `openTelegramLink`, `request` on a tap, wallet calls,
  `copyText`. The request gate's background allowance (one on appearance, then one per 5 s while visible) is kept in the
  app.
- **Links.** `openLink` always prompts (today's behaviour, app-side already). `openTelegramLink` is accepted only for
  t.me, telegram.me and telegram.dog URLs, checked in the app.
- **Requests and wallet calls.** Sizes and shapes as widget-sandbox defines them, checked in the app; wallet calls
  are re-validated as TON Connect JSON before the window.
- **Storage and state.** The 4 KB storage limit and the area's shape are checked when a commit arrives.
- **Sizes.** Heights are clamped to 50…600 as today; the selectable text has a length cap.
- **As built (M5):** `WidgetCallGuard` in the app runs widget-sandbox's own checks (`sdk_policy.h`, through `WRPolicy`)
  on every reply and counts the presses the app delivered: one privileged call per press (a finger's at its release, a
  mouse's at its down), within 10 s, since a click the drain did not reach dispatches in a later wake. The request gate
  is the policy's, on what the app knows, with slack where the two processes time a call differently (a background
  request 4.5 s after the last, a wallet call within 11 s of the grant). Haptics keep their shape and need the widget
  visible; their rate is not checked again (a refused honest haptic would differ from the in-app path, and a forged one
  only buzzes). Every refusal drops the item with an `extension-refused` diagnostic.
- **Paint cost.** In the app the runtime's paint limit (16 heavy boxes, 2 of them backdrops) bounds the painter's filter,
  blurred-shadow and backdrop work, so the decoder applies it again, at twice the runtime's limits and each category
  against its own count (a tree has no elements to count): 32 Filter layers, 256 box shadows with a blur (16 boxes × 8
  layers), 4 backdrops. Past any, the tree draws without its effects, as a widget the runtime stopped at its paint limit
  does, and `overPaintLimit` (sticky) stops the widget. Over the corpus a document the runtime never stops reaches 4, 10
  and 1. Groups below opacity 1 are not counted (a disabled button's dimming and an SVG shape's opacity count nothing in
  the runtime either); the painter opens at most 16 transparency layers at once on both paths, deeper Groups painting
  without one (240 nested `<g opacity>` in an `<svg>` took 4.1 s a tile in the app before, 225 ms now). The painter walks
  nested layers on an explicit stack, since tiles are painted on 512 KB GCD workers and a decoded tree nests up to 1,024
  layers; a filter drawn with its effects and an Isolated layer still paint inside the container's callbacks, which the
  limits above bound. A background's tile loop stops after 10,000 rows as well as 10,000 tiles (twidget edit 206: a row
  that draws nothing never counted, and CSS reached it in the app too).

### Limits inside the extension

- **CPU, on the wall clock** (decided). Everything the in-app runtime measures on the widget thread's CPU clock is
  measured on `CLOCK_UPTIME_RAW` instead: the 500 ms slice, the quotas, the backstop, demotion and the boot exemption.
  Tests keep the fake clock. As built: the extension's cores run on the uptime clock; the app's demotion reads each
  task's round trip as it measured it, and caps the boot exemption a reply claims at that and at two slices in all.
- **Memory: one budget for all widgets.** The process dies at ~35 MB, and with it every widget. The extension tracks
  its footprint and each widget's share (engine heap, decoded images, canvas pixels, layout) and reports them in every
  snapshot. The app keeps the live set inside a budget (my call: ~28 MB, leaving headroom under 35): it stops an
  off-screen widget first (frozen on its last tiles, booted again when it returns), and refuses to boot one that would
  not fit. Today's per-session caps were sized for an in-app runtime and are too large for this budget (decoded images
  24 MiB, canvases 2048² px ≈ 16 MB); in the extension they become shares of the budget (the builder sets the values;
  a widget past its share stops as a memory stop does). `devicePixelRatio` stays the screen's (my call: widgets look the
  same; a canvas game takes a large share and the others make room). A widget on screen that the budget cannot admit
  shows its last tiles, or the placeholder if it has none, never the pill, and boots by itself when room frees (my call).
  As built (M6): the replies carry the footprint only (a per-widget share would walk the heap on every reply, and the
  rules read only the footprint); a boot is admitted while footprint + 4 MB per boot not yet reported + 4 MB fits 28 MB;
  evictions go one at a time. As built (M8): the extension's limit is 35 MiB (measured: `limit_bytes_remaining` on an
  iPhone19,4); each widget's share there is canvases of 777,600 pixels together (1080×720, a full-width 240 pt canvas
  at 3x) and 4 MiB of decoded images, the JS heap staying 8 MiB, because a canvas costs about three times its pixels
  held and five at a publish's peak (two 1024² canvases killed the extension); a boot not yet reported reserves 8 MB;
  the renderer's process-wide caches are emptied when a close leaves the footprint past 9 MB.
- **Runaways.** A script stuck in a native builtin holds one extension thread, as it holds a pool thread today. The
  XPC listener runs on its own queue, never a widget thread, so the extension always answers a request to exit; the app
  uses it to end an extension that stops answering tasks.

### When the extension dies

All of its widgets go at once, and the app cannot tell a crash from a memory kill (both are only `onInterruption`;
a memory kill writes no report). The app (my calls throughout):

- keeps every widget's last tiles on screen;
- marks the widgets that had a task in flight, or had grown since their last report, as suspects, and boots the others
  again in a new process (their storage is the app's, so it survives);
- boots the suspects again one at a time, each alone with tasks in flight until its first snapshot after the boot; a
  widget that is a suspect at a second death is stopped with the badge and not booted again in this session;
- counts only deaths while the app is active: a death while it is in the background or inactive (suspension, the
  system's memory pressure) blames no one and boots nothing until the app is active again;
- after 3 deaths in 60 s of activity, stops all widgets for the session with the pill, with no in-app fallback;
- if the extension stops answering and ignores the request to exit, leaves every widget frozen with the pill until the
  app is relaunched (there is no public API to end it).

As built (M6): a death is seen as the session ending under a request (that widget is the suspect; the host no longer
resends a widget's request to a new process) or as a reply from another process than the one the widget was opened
in, each dead pid counted once; "stops answering" is a task past 5 s, after which the app sends `.exit` and pings until
another process answers (3 s). A later death while a suspect is on probation is that suspect's alone. "Had grown since
their last report" is not used: the extension dies before it can report a growth, and the footprint has no per-widget
share.

### Hardening

- **The extension is arm64, without pointer authentication** (the user's decision, 2026-11-12). arm64e would add
  pointer authentication, and the vendored rules_apple cannot build it for iOS.
- **Its entitlements:** `hardened-process`, `hardened-heap`, `dyld-ro`, `enhanced-security-version-string 1`,
  `platform-restrictions-string 2`, and `checked-allocations` **without** `soft-mode` (my call: soft mode only reports,
  and the spike's use-after-free went on to corrupt the heap). The hardened allocator and memory tagging come from these
  entitlements, not from compiler flags: in Telegram's extension, with the runtime from `WidgetRuntimeFramework` and no
  Enhanced Security compile flags, a write through a freed 64-byte block is killed at the write
  (`EXC_BAD_ACCESS`, `EXC_ARM_MTE_TAGCHECK_FAIL`; iPhone19,4, iOS 27.2.1, a DEBUG-only probe, 2026-11-13).
- **The runtime is not compiled with Xcode's Enhanced Security flags** (typed allocators, zero-initialized stack
  variables, libc++ hardening). It is `WidgetRuntimeFramework`, built once for the app and the extension (Build and
  signing), so such flags would apply to both processes; that is a separate decision, with the in-app cost measured
  first. The spike's ×1.11 (Evidence) was measured with them; the shipped build's cost over the corpus is M8's to
  measure.
- On iOS 26.0–26.3 third-party processes get soft mode regardless (an Apple engineer's forum reply); the sandbox and
  process isolation hold there all the same.

### Build and signing

- The extension is an `ios_extension(extensionkit_extension = True)` in Bazel (the vendored rules_apple supports it),
  embedded in the app's `Extensions/`. Its bundle ID is `ph.telegra.Telegraph.WidgetRuntime` (my call).
- The app ships the extension point as a static `Extensions/<app module>.appexpt` plist
  (`EXRequiresEnhancedSecurity: true`, `EXPresentsUserInterface: false`); the extension's Info.plist names it in
  `EXAppExtensionAttributes.EXExtensionPointIdentifier`.
- **The extension is arm64** (Hardening). The vendored rules_apple cannot build arm64e for an iOS target: its arm64e
  transition is the macOS kernel extension's.
- Provisioning: the extension's App ID, `ph.telegra.Telegraph.WidgetRuntime`, with the Enhanced Security capability.
  Its development, ad hoc and App Store profiles are in the team's fastlane match repository (2026-11-13). The enterprise
  build's App ID (`org.telegram.TelegramInternal.WidgetRuntime`) is not registered yet, so that build has no
  extension.
- **The extension is optional at build time** (my call): a build without it (no profile for it, another bundle ID, an
  open-source build) behaves as iOS 15–25 does under the switch: in the app normally and under `isolate`, the pill under
  `isolate-or-disable`. So does a platform that reports iOS 26+ but has no Enhanced Security extensions (visionOS, where
  the SDK marks `EnhancedSecurity` unavailable; the iPad app on a Mac until measured), decided once at launch. A widget
  can cause neither, so neither weakens the no-fallback rule.
- **The runtime is a framework of its own, `WidgetRuntimeFramework`** (the user's decision, 2026-11-13), linked by
  `TelegramUIFramework` for the in-app widgets and by the extension, which links nothing else of Telegram. The `.ipa`
  carries one copy. Measured on an iPhone19,4 (debug build; the extension's launch with its first answer, its footprint
  at rest and its peak over four games) and in a release device build (what the extension adds to the compressed
  `.ipa`), the three ways to link it:

  | The extension… | Launch | At rest | Peak | Compressed `.ipa` |
  |---|---|---|---|---|
  | links `WidgetRuntimeFramework` (chosen) | 44–72 ms | 2.3–2.6 MB | 9.8–9.9 MB | +63 KB |
  | has its own copy | 43–65 ms | 2.3–2.5 MB | 9.7–9.8 MB | +3.2 MB |
  | links `TelegramUIFramework` | 363–383 ms | 9.1–9.2 MB | 16.2 MB | +8 KB |

  Linking `TelegramUIFramework` loads its data and initializers into a process with a ~35 MB limit; a copy of its own
  ships the runtime twice.
- **The framework exports only what its clients use** (`Telegram/CLAUDE.md`, "Framework export lists"): what
  TelegramUI calls, plus the extension's two Swift modules by pattern, because the extension's iOS 26 entry point cannot
  be a client of a list computed for iOS 15.

### Rollout

- **The isolation switch** (app config, my call: `ios_widgets_isolation`): absent or `off`, widgets run in the app;
  `isolate`, iOS 26+ runs them in the extension and older iOS keeps them in the app; `isolate-or-disable`, iOS 26+ runs
  them in the extension and older iOS shows the pill. The server targets it at the app versions a vulnerability affects.
  When it changes with widgets running, the registry ends them and boots them again under the new mode (their storage
  is the app's). `ios_killswitch_disable_message_widgets` still turns widgets off everywhere. As built (M7): a value
  this build does not know is `off`; "older iOS" is any platform without the extension (iOS 15–25, a build without its
  profile, an iPhone app on a Mac or on visionOS from 26.1); Debug Settings' switch acts only where the extension is.
- **Keeping the path alive while it is off** (my call): CI runs the equality gate through both transports, every release
  candidate runs the device checks below on the extension path, and the server can turn isolation on for beta users so
  the path sees real traffic between incidents.
- Debug Settings gets a switch between the two transports, for comparison on one device.
- The extension path counts its deaths, budget refusals and failed starts and sends them with the app's existing
  logs under an app-config flag (my call), so a problem with isolation shows up while it is on. As built (M7): the flag
  is `ios_widgets_isolation_log`, and each event is a line in the app's log (tag "MessageWidget").

### Testing

- The transport's equality gate: every corpus document through both transports gives identical snapshots and layer
  trees (host tests with an in-memory stand-in for XPC; device runs for the real one).
- The decoder: unit tests per limit, and a fuzzer over random and mutated encodings.
- Death handling: a test extension that aborts, hangs and exceeds memory on demand (the spike's probes), covering the
  culprit rules and the 3-in-60 s stop.
- The re-checks: a test extension that returns forged bridge calls (no tap, wrong link host, oversized storage).
- On a device, as a release check: the corpus under hard-mode memory tagging (any tag fault is a memory bug), and the
  live-widget budget. The simulator neither sandboxes the extension nor enforces its memory, so these runs are on
  hardware.

## Left to the builder

The encoding of the layer tree and its changes; the XPC message shapes (Codable or XPC dictionaries); the extension's
thread layout; how the app keeps and patches each widget's tree; the per-widget memory shares and how they are
measured; the order of the work (the plan starts with the riskiest parts: the Bazel build of the extension and the
decoder).

## Open risks

- **An unused path rots.** Isolation is off most of the time; the CI gate, the release checks and beta traffic are what
  keep it working for the day it is needed.
- **Users who have not updated are the point**: the switch only helps on versions that already contain the extension,
  so it must ship before it is needed.

- **Memory.** 35 MB for every widget is tight; a chat with several heavy widgets will freeze some off-screen ones.
  Whether `com.apple.developer.kernel.increased-memory-limit` applies to the extension is unknown (Xcode refused it
  for one developer).
- **App Review** of an Enhanced Security extension in a messaging app (new in iOS 26; no precedent found).
- **Wall-clock limits** can stop an honest widget on a loaded device (accepted).
- **Jetsam leaves no report**, so a memory kill's culprit is inferred from the shares the extension last reported.
