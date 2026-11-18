# Message widgets: a replaceable JavaScript engine (design)

Date: 2026-11-16. Branch: `widgets/replaceable-js-engine` (from origin/master 439b04477b). Status: draft, written from
the conversation of 2026-11-16, with the user's answers to the first review round (D3, D7, D8).

## 1. Why

QuickJS keeps getting memory-safety CVEs, and every widget message runs it inside Telegram (the user's concern since
2026-11-11). The system JavaScriptCore (JSC) is patched by Apple. The user wants the widget runtime's engine to be
replaceable: JSC first, probably a Rust-based engine after it, with the server choosing which engine runs.

Today the runtime is QuickJS all the way through. A DOM node *is* its QuickJS object; DOM text and attribute values are
QuickJS strings; DOM payloads are allocated in QuickJS's heap and count toward its memory limit; stops, time, random,
the global object and lazy interfaces are changes in our QuickJS fork (`third-party/quickjs-ng/VENDOR.md`).

Counted on origin/master 439b04477b (`WidgetRuntime/Sources` unless named; sites are `JS_*(` calls):

| Directory | Files calling QuickJS | Call sites | Dup/Free | Files naming its types or header |
|---|---|---|---|---|
| Runtime | 4 | 196 | 41 | 6 |
| Support | 11 | 126 | 23 | 13 |
| Host | 33 | 545 | 51 | 62 |
| DOM | 31 | 177 | 61 | 55 |
| Events | 7 | 71 | 17 | 16 |
| Animation | 7 | 77 | 3 | 21 |
| Canvas | 7 | 49 | 5 | 16 |
| Render | 3 | 13 | 1 | 7 |
| WidgetRuntimeIOS | 2 | 7 | 0 | 3 |
| WidgetRuntime/Tests | 40 | 289 | 39 | 48 |

`JSAtom` appears 184 times in the sources. The WebIDL emitter (`build-system/WidgetIDL/Sources/WidgetIDLCore/CppEmitter.swift`)
has 23 lines naming QuickJS; its front end and the IDL files are engine-free. The app (`MessageWidget/`) and the
extension's sources name no QuickJS.

Earlier research this design rests on (widgets-squash worktree, `.superpowers/research/`):
`2026-11-11-quickjs-to-javascriptcore.md` (requirements, what a migration touches), `jsc-prototype/README.md` (one C++
mini-DOM bound to both engines on the iOS 27 simulator, JIT off), and the cost estimate
`miniapp-widget-share-preview/.superpowers/research/2026-11-13-quickjs-to-jsc-cost.md`.

## 2. Decisions (the user, 2026-11-16)

- **D1 Replaceable engine.** The widget runtime talks to one engine-neutral layer. QuickJS and JSC both ship behind it.
  More engines come later; the next is likely Rust-based, so the layer must not be shaped to QuickJS and JSC alone.
- **D2 Server-selectable**, with a Debug Settings override, like `ios_widgets_isolation` and "Widgets in the runtime
  extension". Flipping it re-boots running widgets in the new engine.
- **D3 JSC runs in the main app only**, on every supported iOS (15 and up). The iOS 26 runtime extension always runs
  QuickJS (the user, answering the review round: "We won't use it in the extension. Only main app.").
- **D4 The DOM stays in C++.** A JS DOM (upstream widget-sandbox's shape: linkedom, parse5 and its shim inside
  QuickJS, which this app ran until 2026-10-19) was considered and set aside: it was left for boot time (native runtime
  spec §1: 43-64 ms per widget, 95-98% of it evaluating 500 KB of shim and parsing in JS). It must stay cheap to
  evaluate later (G4).
- **D5 JSC's built-ins win, as in a browser.** On JSC a widget gets JSC's Intl, `Date`, RegExp, `Math.random`, error
  messages and stack format, and each iOS version's language level, with no polyfills.
- **D6 QuickJS may get somewhat slower** once the DOM stops being QuickJS objects. Acceptable.
- **D7 Accepted hazards of in-app JSC:**
  - no cap on the JS heap: one native call allocated 1-2 GiB on the Mac before anything could stop it (`'x'.repeat(2**30)`,
    a rope flattened by `indexOf`); on a phone this probably gets Telegram killed. The server key is the remedy;
  - the CPU stop needs a private function, `JSContextGroupSetExecutionTimeLimit` (accepted 2026-11-11 and
    2026-11-16), and does not fire inside some long native calls (`JSON.stringify` ran 2.9 s with one check);
  - promise rejection tracking needs a second private function, `JSGlobalContextSetUnhandledRejectionCallback` (the
    user, answering the review round), §7.
  Further private functions are allowed where M0 shows they are needed (D9).
  **Amended 2026-11-18 (the user): public API only.** The backend no longer calls either function. The CPU stop is
  cooperative (the runtime's check at binding calls, native jobs and entry returns), a runaway that calls no binding is
  never stopped and holds its pool thread for good, and rejections are not tracked on JSC. §7 below describes the
  design as it was; the runtime record's "The JSC backend" and `Tests/JSC/Expectations.md` describe what runs.
- **D8 Done** when:
  1. QuickJS runs behind the layer with its behaviour unchanged; tests may be adjusted where they reach QuickJS
     directly (the user: "OK to adjust"), never what they establish about the widget (§10, M1);
  2. no code outside QuickJS's backend includes QuickJS headers, enforced by a build check (§8);
  3. JSC passes the same suite, with per-engine expectations where built-ins produce the output or JSC's API cannot
     express our behaviour (D10), the JS-heap memory stops on QuickJS only, and tests given a fixed clock and seeded
     randomness on JSC through test-only overrides (§10);
  4. JSC is checked on iOS 18.6 through 27 (iOS 15-17 not checked, D16);
  5. the server key and Debug Settings override exist, and a flip re-boots running widgets (§9).

The user's answers to the design review (2026-11-16):
- **D9 Private functions: whatever M0 needs.** Beyond D7's two, any of these may go into shipped or test code if M0
  shows it is needed:
  - `JSSynchronousGarbageCollectForDebugging`, for collections on demand in tests;
  - `JSContextGroupAddMarkingConstraint`, if neither public edge mechanism passes §5's checks;
  - `JSReportExtraMemoryCost`, if dead DOM nodes would otherwise trigger false Memory stops (§5, check 7).
  Each one used is declared, weak-imported and called openly, as D7's are.
- **D10 Beyond built-ins, JSC may differ where its public API cannot express our behaviour**: exotic objects' own
  properties, when garbage is collected, HTML's microtask checkpoints. Every difference is listed with its cause;
  none is left unexplained. No redesign (Proxies) for parity.
- **D11 Uploaded builds leave JSC out until M3.** The JSC backend is behind a compile-time switch that the builds CI
  uploads to TestFlight and the App Store do not set until M3. M3's upload is the first to carry the private imports.
  If Apple refuses them, JSC stays compiled out and the layer stays, for the next engine.
  **Decided (the user, 2026-11-17): JSC ships.** Every configuration compiles it in, the uploaded ones included;
  release builds carry four private imports (the synchronous collection is debug-only), and widgets run JSC only where
  the server's `ios_widgets_engine` says so.
- **D12 Performance on JSC is recorded, and decided at M3.** Production limits are the same on both engines. The corpus
  test's budgets do not gate JSC: JSC's numbers, and every widget past a budget, are recorded and listed. The user
  decides on shipping JSC with those numbers.

The user's answers to M0's verdict (2026-11-16, `.superpowers/research/jsc-m0/README.md` in the widgets-squash
worktree):
- **D13 JSC's edges are the ephemeron table (`weakmap`).** It passed every check of §5 on public API. It costs about
  2× the private marking constraint on edge-heavy DOM work, and 973 against 514 bytes per node. `Held` takes its
  owner and payloads keep `trace` (QuickJS's `gc_mark`), so M2 could still switch behind the same API.
- **D14 Two handle types.**
  - **`Local`** is stack-only: the value API's parameters, returns and temporaries. It is unrooted on JSC, which scans
    the native stack conservatively.
  - **`Value`, `Held` and `Root`** are storable and rooted.
  - Rooting costs 55-275 ns per value on JSC, against 1.4 ns for QuickJS's dup and free.
  - JSC never scans the heap. A new object referenced only from a C++ field was collected in M0, so a new platform
    object comes back as a rooted `Value` until it is reachable.
  - A span of `Local` arguments is backed by stack storage, or by rooted `Value`s.
- **D15 The memory account tells the engine about DOM bytes** (`MemoryAccount::reportExternalBytes`, a no-op on
  QuickJS). Without it JSC lets dead nodes of 32 KiB or more pile up to 20-50 MiB against the 8 MiB cap, and stops
  widgets falsely. Either a no-copy `ArrayBuffer` over payload memory (public) or `JSReportExtraMemoryCost` (D9) keeps
  the peak near 1 MiB. M2 chooses between them. **Settled (the user, 2026-11-17: public API wherever it exists):**
  the no-copy `ArrayBuffer`, a view of reserved address space nothing touches, made for each 256 KiB the account
  allocates; `JSReportExtraMemoryCost` is not used. Likewise the time limit is lifted by an infinite one, not
  `JSContextGroupClearExecutionTimeLimit`. The private functions left are the time limit and unhandled rejections,
  neither of which public API can do (a watchdog thread cannot run script or release the context while the widget's
  thread holds JSC's lock; the user: "Use the private function").
- **D16 iOS 15-17 are not checked** (D8.4). The client's floor for JSC (§10, M3) is the oldest version the matrix checks.
  **Superseded (the user, 2026-11-17): no floor.** JSC runs on iOS 15.0 and later, wherever its private functions
  resolve.
  M0 checked iOS 18.6, 26.0, 26.5, 27.0 and 27.1.

## 3. Goals, non-goals, anti-goals

Goals:
- **G1** One runtime: DOM, events, animation, canvas, render, host APIs, the event loop and the limits, written once,
  free of any engine's API.
- **G2** Each engine confined to its own backend, which is the only code that includes its headers.
- **G3** QuickJS behaviour unchanged for widgets: the same layer trees, the same stops, the same WPT record.
- **G4** The engine layer works without the DOM: a context, scripts, host functions, the event loop, timers, stops.
  A JS DOM can then be measured headless on any engine without touching rendering.
- **G5** JSC in the app, selectable by the server, passing the redefined suite.

Non-goals:
- A JS DOM (D4), and the change stream from it to litehtml that switching to one would need.
- The Rust engine itself, and any engine beyond QuickJS and JSC.
- JSC in the iOS 26 runtime extension (D3).
- A JIT, a vendored JSC, WKWebView.
- Equal output across engines where built-ins produce it (D5).
- A JS-heap cap on JSC (D7).
- Android, web, the widget profile.

Anti-goals (a failure even if it technically works):
- A QuickJS widget that renders, stops or reports differently than it does today.
- A widget on JSC whose loop cannot be stopped in the process it runs in.
- A JSC widget that leaks: node churn or listener cycles whose memory grows without bound (nothing caps JSC's heap,
  so a leak ends in a jetsam kill).
- Hiding the private functions from review (a lookup by a built string, `dlsym` tricks): each is declared and imported
  openly.
- The runtime compiled twice, once per engine.
- Test gates that no longer finish in minutes.

## 4. Layers

1. **The runtime** (today's `WidgetRuntime/Sources` minus the engine code): the DOM, events, animation, canvas, render,
   host APIs, event loop, limits. Its code takes and returns C++ types: the runtime's string and name types (§6), numbers,
   enums, `Ref<T>` to platform objects, dictionaries and sequences as C++ structs and vectors. Where a JS value is
   inherent, it uses the engine-neutral value API (layer 3).
2. **Generated glue, one per engine.** The WebIDL emitter gains one back end per engine and emits each engine's
   bindings: argument conversion, brand checks, exceptions, interface objects and prototypes, `[Global]`,
   `[LegacyUnforgeable]`, `[Replaceable]`, callbacks, lazy materialization. The front end and the IDL files are unchanged.
   Both glues are compiled into the one runtime binary.
3. **The value API** (engine-neutral, small): values and handles (§5), functions and callbacks, objects with a native
   payload, exotic objects (named and indexed property hooks, used by 9 interfaces today), promises and jobs, errors,
   script evaluation, the stop and check hooks (§7), memory accounting (§6). Used directly by the runtime only where JS
   values are inherent: listener, observer, timer and animation-frame callbacks, `any`, promises and native jobs,
   `structuredClone`, `WalletArguments`, the exotic objects.
4. **Backends**: QuickJS (our fork) and JSC (the system framework). Each implements the value API and is the only code
   that includes its engine's headers. Everything QuickJS-specific the fork provides lives in its backend (§8).

G4 means layers 3 and 4 plus the event loop, timers and host APIs can be created without the DOM's interfaces.

Prior art: React Native's JSI (one C++ interface over Hermes, JSC and V8; host objects own C++ state) and Node-API.
Neither solves C++-to-JS edges without leaking cycles, which §5 must.

## 5. Ownership and the garbage collector

The model stays as it is: **a platform object is an engine object that owns its C++ payload**, so wrapper identity and
expandos come for free, with no wrapper cache and no weak references. What changes is how a payload's references to
other JS values are kept alive.

- **Edges.** A payload holds other JS values (its parent and children, listeners, observer callbacks, `[SameObject]`
  lists) only through one handle type that registers the edge with the engine, owned by the payload's object.
  - QuickJS: a counted reference reported by the payload's trace (`gc_mark`), as today.
  - JSC (D13): an **ephemeron table**, a `WeakMap` that the runtime creates and roots and never exposes to
    script, mapping each owning object to the values its payload holds. JSC's own collector then keeps them alive
    exactly while the owner lives and collects cycles through them. The public alternative, if the table fails M0, is
    the Objective-C bridge's `JSManagedValue` with `-[JSVirtualMachine addManagedReference:withOwner:]` (an `NSObject`
    per owner). If both fail, the private marking constraint the prototype proved (D9).
- **Roots.** What the runtime itself holds (the timers' callbacks, the task queue, the document, the global) is rooted
  (`JSValueProtect` on JSC, a counted reference on QuickJS). A root must never be held on behalf of a payload, or
  listener cycles leak.
- **Locals.** Values held for one C++ call. JSC scans the native stack conservatively, but not heap containers, so a
  value in a `std::vector` is rooted. The value API's handle types make the safe choice by construction: a stack-only
  `Local` and a rooted, storable `Value` (D14).
- **Finalizers only release.** JSC may finalize an object on any thread (`JSObjectRef.h`: "An object may be finalized
  on any thread"), so a finalizer queues its payload for release on the widget's thread. As today, release never
  touches other objects: in a garbage cycle they may already be gone.
- **M0's pass/fail checks on JSC** (the prototype passed equivalents with the private marking constraint, which this
  design does not use):
  1. an expando on a node survives a collection while the node is in the tree;
  2. 2,000 detached `div > span` pairs, each with a listener closing over both, are collected (live nodes fall to the
     document's own);
  3. 100,000 rounds of create, insert, remove leave memory flat;
  4. a 1,000-deep chain held only by C++ edges keeps identity and expandos through collections;
  5. no script can reach, enumerate or change the edge table;
  6. the cost of an edge change and of a tree mutation, against QuickJS;
  7. garbage DOM bytes are reclaimed before they trip the DOM-byte limit (§6): JSC does not know a payload's size, so
     a widget that churns nodes must not get a false Memory stop that QuickJS would not give it;
  8. the own-property behaviour of exotic objects through `JSClassDefinition`'s callbacks, which have no hook for
     reading or defining an own property: `HTMLCollection-own-props.html`, `domstringmap-supported-property-names.html`
     and `HTMLCollection-detached-root-gc.html` pass on QuickJS today.
- **The handles assume no particular engine** (my call, for the Rust-based engine after JSC):
  - the value API's handles are precisely rooted by contract, and a backend may make them cheap where its collector
    allows (JSC's conservative stack scan);
  - a payload reaches its own object through a handle the backend defines, never a raw pointer assumed to stay put,
    since a moving collector would forbid that;
  - the API is C++, and a Rust engine gets a C++ backend over its own embedding API.
  Checking the API on paper against a named Rust engine is not part of done.

## 6. Memory, strings and names

- **The runtime counts DOM bytes itself**: payloads, DOM strings and the other runtime allocations that go through
  QuickJS's allocator today (`Support/Allocator.h`), through one runtime allocator with the widget's memory limit.
  - QuickJS: the allocator keeps charging QuickJS's heap through the backend, so one limit still covers JS and DOM,
    and the Memory stop is unchanged (G3).
  - JSC: the runtime enforces the limit on DOM bytes alone; a DOM allocation past it is a Memory stop. The JS heap has
    no cap (D7).
- **DOM strings** become the runtime's own type (latin1 or UTF-16, as QuickJS strings are today, so UTF-16 offsets
  stay cheap), allocated through that allocator and converted at the glue. Fork change 5 is then the QuickJS backend's
  business (fast conversion), not the DOM's.
  - A text that script and the DOM share is then counted twice on QuickJS, where today it is one QuickJS string.
  - The profile's text budgets bound the extra: 48 K of document text, 32 K per text value, 8 K per attribute and 1 MiB
    of render bytes, against an 8 MiB heap.
  - My call: copying is accepted. M1 shows that no corpus or conformance widget stops differently, and records every
    test whose memory stop moved.
- **Names** (`JSAtom` today, 184 mentions): a runtime-interned name table. Each backend caches its own property key per
  name.

## 7. Stops, checks, jobs, scripts

**The stop contract, engine-neutral.** The runtime latches a stop (`StopReason`). From then on no script entry is made,
no host request is honoured, nothing more is published, and the context is discarded, as today.
- QuickJS: as today (fork changes 8-10): nothing is catchable once the stop is latched.
- JSC (superseded 2026-11-18, D7's amendment: there is no time limit to re-arm; a stop refuses every binding and
  entry, and the script ends when it returns): a host callback can only throw a catchable exception. When the runtime latches a stop inside one, the backend
  throws, re-arms the time limit to fire at once so that JSC terminates at its next check (termination is
  uncatchable), and refuses every later entry. A script's `catch` may run briefly, but nothing it does has an effect.
  Tests assert that per engine.

**The check hook.** The value API calls the runtime at least every 5 ms of the widget thread's CPU while script runs.
`CpuLimits` (the 500 ms slice, the quotas) is evaluated there.
- QuickJS: the interrupt handler, as today.
- JSC: `JSContextGroupSetExecutionTimeLimit`, re-armed every 5 ms, which is what the prototype did. Its watchdog reads
  the thread's CPU time.
- Tests that use the fake CPU clock advance it per QuickJS poll, so they stay QuickJS-only; JSC gets real-clock stop
  tests (a loop in `try`/`finally`, an endless microtask chain, a runaway listener dispatched by the host).

**Jobs.** QuickJS: the host pumps the job queue, as today. JSC drains microtasks itself when the outermost API call
returns. The value API's "microtask checkpoint" is therefore a no-op there, and native jobs are queued through a
resolved promise. The builder checks that HTML's checkpoint points (after each callback the event loop runs) hold
on JSC.

**Promise rejection tracking** (`Host/PromiseRejections`: `unhandledrejection`, `rejectionhandled`, the reports): JSC's
public API has no hook for it, so the JSC backend uses `JSGlobalContextSetUnhandledRejectionCallback` (D7), declared and
weak-imported like the time limit. It reports a rejection still unhandled when JSC drains its microtasks; it never says
that one was handled later. On JSC therefore `unhandledrejection` and the reports work, and `rejectionhandled` never
fires (a listed per-engine expectation). The tracker's bounds (`kMaxPending`, the diagnostic when one is dropped) apply
on both engines.

**Scripts.**
- Classic scripts: `JS_Eval` / `JSEvaluateScript`.
- Module scripts: the iOS SDK's JSC has no public module API (no `JSScript.h` in iPhoneOS27.1.sdk). Today there is
  no module loader, every import fails, and module scripts occur only in tests and two attack documents
  (`api-dynamic-import.html`, `markup-script-src.html`). My call: on JSC a module script runs as a strict classic
  script in a function scope of its own, `import`/`export` declarations are a `SyntaxError`, and the attack gates must
  still load nothing.

**Errors.** `ErrorEvent` locations are parsed from each engine's stack format. Error text is the engine's (D5).

## 8. Built-ins, the fork's changes, JSC specifics, the build check

**Built-ins.** ECMAScript built-ins are the engine's. Our Intl (`Host/Intl*`, about 2.4K lines of QuickJS classes)
moves into the QuickJS backend and is installed only there. Web APIs stay ours on every engine: `structuredClone`
(rewritten over the value API; today it uses QuickJS's serializer), URL, encoding, base64, crypto, console, timers,
performance, storage, `TelegramWidget`. On JSC, `Date.now` and `Math.random` are JSC's own in production; tests install
overrides before any widget script.

**Where each fork change goes.** The fork stays (its security merges continue); its changes become the QuickJS
backend's.

| Change | QuickJS backend | JSC backend |
|---|---|---|
| 3 lazy interface properties, 4 prototypes on first use | as today | the global's class property callbacks if they keep boot cheap, else eager; M2 measures |
| 5 string access | fast conversion | copies |
| 6 host-class global | as today | `JSGlobalContextCreate` with a global class (public) |
| 7 host time and randomness | as today | none in production (D5); test overrides |
| 8, 10 the final stop; 9 the memory-limit hook | as today | §7's path; DOM bytes only (§6) |
| 12 no dumps, 13 the constructor patch | as today | n/a |

**JSC specifics.**
- `JavaScriptCore.framework` (system) is linked where the runtime is. The extension links the host's
  `TelegramUIFramework`, so it loads JSC too but never creates a JSC context; the extension's launch and release check
  must still pass with it loaded. The release build is checked once, since the framework export lists are involved
  (`Telegram/CLAUDE.md`).
- The private functions (D7, D9) are declared by us, weak-imported and called directly. If any the backend uses is
  missing at run time, JSC is unavailable (my call: all or none, so JSC never runs without its stop or its rejection
  tracking). **Superseded (the user, 2026-11-17): no fallback.** A widget whose engine is JSC where JSC is unavailable,
  or whose JSC context cannot be made, fails to start; only the server's key or Debug Settings put a widget on QuickJS.
- The backend is behind a compile-time switch (D11). Local and test builds set it; the builds CI uploads do not until
  M3. With it unset, no JSC code or import is in the binary, the key's `jsc` means QuickJS, and Debug Settings shows
  no JSC choice.
- One context group per widget, for isolation and a GC of its own. Groups run on the pool's threads under JSC's API
  lock.
- API clients get no JIT on iOS (LLInt only).
- The prototype's costs:
  - binding calls 3-8× QuickJS's;
  - pure JS 0.3-2.1×;
  - per VM 1.30 MB and 1.2 ms, against 0.31 MB and 0.28 ms.

**The build check.** A check in `build-system/Make/`, run by every `Make.py build` and `test` as
`PostboxImportCheck.py` is:
- it fails when a file outside QuickJS's backend (and the fork's own tests) includes a QuickJS header or names its API;
- it does the same for JavaScriptCore outside JSC's backend.

## 9. Selection

- **Changed (the user, 2026-11-17): JSC is the default**, subject to the server's override: `ios_widgets_engine` =
  `quickjs` for any live account selects QuickJS; `jsc`, absent or unknown is JSC. The rest of this section's rules
  (Debug Settings, the flip, isolation winning, telemetry) stand.
- **The key** (as first designed): app configuration `ios_widgets_engine`, `quickjs` or `jsc`. Absent or unknown means QuickJS. It is
  process-wide, like `ios_widgets_isolation`. My call for several accounts: JSC only when every live non-temporary
  account says `jsc`. That is the conservative mirror of isolation's strictest-wins rule, so a server rollback always
  takes effect.
- **Debug Settings**: "Widget engine": Server, QuickJS or JSC (`ExperimentalUISettings`, all builds, as "Widgets in the
  runtime extension" is), forcing the engine wherever it is available.
- **A flip** re-boots each running widget once in the new engine, as an isolation flip does
  (`WidgetHarnessIsolationTests`' shape).
- **The extension always runs QuickJS** (D3). `WidgetExtensionProtocol` does not change, and the extension never
  reads the key. Isolation wins over the engine (my call: it is the emergency switch). When `ios_widgets_isolation`
  sends widgets to the extension, they run QuickJS there whatever `ios_widgets_engine` says, and JSC runs only for
  widgets the isolation rules leave in the app. A flip of either key re-boots each affected widget once in its new
  place and engine.
  (Background: inside the extension the CPU clocks read 0, and JSC's watchdog reads the thread's CPU time, so its time
  limit would likely never fire there.)
- **Telemetry**: stop reports and the isolation log name the engine (my call).

## 10. Milestones and gates

Each milestone from M1 on lands on master by itself. Test gates finish in minutes, as `CLAUDE.md` requires.

- **M0, a JSC spike (throwaway, not landed).** §5's checks and §7's stop path on a minimal JSC backend of the value API
  under a slice of the DOM. Its result decides the edge mechanism before M1 fixes the value API.
- **M1, the layer with QuickJS behind it; no JSC code.**
  - Layers 1-4 with the QuickJS backend only; the build check (for QuickJS).
  - It may land in green steps (my call): the build check then carries an allowlist of the files still on QuickJS,
    which only shrinks, as `PostboxImportCheck.py`'s does. M1 is done when the list is empty.
  - Gate: every existing suite green with assertions unchanged (the WidgetRuntime host tests, WPT's 6,328-record
    ratchet, the corpus and attack gates, MessageWidget's iOS tests, the widget harness, conformance).
  - The 40 test files that call QuickJS directly (289 sites; about 20 of them `JS_SetMemoryLimit`) are ported to the
    layer or move to the QuickJS backend's own tests, without changing what they assert.
  - QuickJS before/after (corpus boot median and p95, per-frame CPU, bindings' code size) is recorded, not gated (D6).
- **M2, the JSC backend, headless.**
  - The runtime's tests run on both engines.
  - Per-engine expectations only where built-ins produce the output (Intl strings, error text, stack format) or JSC's
    public API cannot express our behaviour (D10), each listed with its cause.
  - WPT keeps a second expectations file for JSC, which also only ratchets.
  - Corpus layer trees are compared across engines, and every difference is listed and explained.
  - On QuickJS only: the JS-heap memory-stop tests, the `mem-*` attacks and the fake-CPU-clock tests.
  - JSC's real-clock stop tests (§7).
  - The build check extended to JavaScriptCore.
  - JSC's numbers recorded (D12): corpus boot and step times, JS per second, throttles and demotions, against
    QuickJS's, with every widget past a corpus budget listed.
  - Lands with the compile-time switch unset in uploaded builds (D11).
- **M3, JSC in the app.**
  - The user decides on shipping JSC with M2's and M3's numbers (D12). Then the uploaded builds set the switch (D11).
  - §9's key, Debug Settings and flip, in-app only.
  - The iOS matrix (my call on what "checked" means):
    - the full JSC suite on the macOS host's JSC (the host suites: WPT, corpus goldens) and on the newest iOS
      simulator;
    - a smoke set on every other installable iOS simulator, 15 through 27: the stop tests, rejection tracking, §5's
      lifetime checks and the corpus boot;
    - one JSC expectations file, recorded on the macOS host;
    - the client runs JSC only on iOS versions the matrix checked, and QuickJS below that floor, whatever the key says.
      The 18.6 simulator's JSC exports the time limit; 15-17 were not installed on 2026-11-13.
  - On a device: the CPU stop fires in the app, and the effect of a 1-2 GiB single call on Telegram is measured once
    and recorded (D7, information, not a gate).
  - With isolation on, widgets in the extension run QuickJS while the key says `jsc`, and flips of either key re-boot
    each affected widget once (§9).

## 11. Risks

1. **In-app JS heap.** A widget's single call may get Telegram killed (D7). The server key is the remedy.
2. **App Review.** The private functions are the same class as the libicucore imports rejected on 2026-10-23
   (exported, declared in no SDK header), and the outcome is unknown until M3's upload (D11). If Apple refuses them,
   JSC stays compiled out.
3. **The edge table is unproven on JSC** (M0). The fallback is `JSManagedValue`, which costs an `NSObject` per owner.
4. **JSC's binding costs** (3-8× per call) mean more widgets stopped under the strict limits on JSC.
5. **iOS 15-17's JSC** is unchecked: its exports, behaviour and language level.
6. **JSC's CPU stop leaks inside long native calls** (D7).

## 12. Left to the builder

The names of the layer's types and files; the value API's exact shape; how the generated glue is organized per engine;
the edge table's mechanics; how tests are parameterized by engine; the build check's name; whether JSC's lazy global
is worth it (measured in M2).

## 13. Calls I made (for the user to check)

- The platform object keeps owning its payload (§5); JSC's edges through a script-unreachable ephemeron table, with
  `JSManagedValue` as the fallback; M0 first.
- DOM code takes C++ types, with per-engine generated glue over it and a small value API for the inherent cases (§4).
- The runtime counts DOM bytes itself, so DOM memory stays capped on JSC too (§6).
- DOM strings and names become the runtime's own types (§6).
- JSC's stop: throw, re-arm the time limit to fire at once, refuse later entries; tests assert "no effect after the
  stop" there (§7).
- Module scripts on JSC run as strict classic scripts in a function scope (§7).
- Several accounts: JSC only when every live account says `jsc` (§9); telemetry names the engine.
- Isolation wins over the engine: widgets isolation sends to the extension run QuickJS there (§9).
- §5's handles assume no particular engine (precise rooting by contract, no stable raw back-pointer, a C++ API).
- DOM strings copied on QuickJS too, with the double count bounded by the text budgets (§6).
- M1 may land in green steps behind a shrinking allowlist (§10).
- "Checked" per iOS version: the full suite on the macOS host and the newest simulator, a smoke set elsewhere, and a
  client-side floor below which JSC never runs (§10).
- JSC needs every private function its backend uses; if any is missing at run time, QuickJS runs (§8).
