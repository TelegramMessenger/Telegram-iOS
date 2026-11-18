# The JSC backend's differences from QuickJS (spec D10)

Every difference a shared test makes room for, with its cause. A test guards such an assertion with the engine
(`cx->kind() != wr::EngineKind::QuickJS || …`) and names this file; nothing else may differ.

| What | QuickJS | JSC | Cause |
|---|---|---|---|
| `Cx::isProxy`, `Cx::proxyTarget` | the proxy and its target | false, undefined | JSC's API has no way to tell a proxy (D10). structuredClone and the wallet's arguments read a proxy through its traps. |
| `Cx::heapBytes`, `Cx::heapStatistics` | the JS heap's bytes, objects, allocations | the memory account's bytes (the DOM's) and the live platform objects | JSC's heap is not counted (D15: the account is the DOM's; no cap on JSC's own heap). |
| A lazy global's descriptor before its first read | a data property (QuickJS's auto-init) | an accessor that replaces itself | JSC's API cannot make a property on first description without a class callback on every global read (Task 2 ruling). |
| `Math.random`, `Date.now` | the host's (seeded, the host clock) | JSC's own in production; `Cx::setRandomSeed` installs a seeded `Math.random` (tests, a pinned self-test) | D5. |
| A module script | a module (no loader: every import refused) | a strict function body called with `this` undefined: `import`/`export` and top-level `await` are SyntaxErrors | JSC's C API has no module scripts. |
| An indexed property's descriptor (a collection's `[i]`) | enumerable | not enumerable (Object.keys, for-in, iteration and spread still see it; Object.entries and Object.assign do not) | JSC describes a property its class callbacks answer as `ReadOnly | DontEnum`. A named one (DOMStringMap) is exact: its object is a Proxy (JSCExotic.cpp). |
| A write to a supported index | refused (a TypeError in strict code) | refused silently | JSC's set callback does not see strict mode (M0). |
| A native's `this` | as called | a primitive boxed, undefined or null the global | JSC's callback objects get `this` through sloppy ToThis. |
| A stop's reach | nothing runs after it (quickjs-ng change 10) | the script running goes on until it returns to host code: a binding it calls throws the stop's error, which it can catch, and is refused; every entry after it is refused | JSC's public API cannot terminate script (its execution time limit is private; the user, 2026-11-18: public API only). Spec §7's "no effect after the stop, and the next entry is refused" holds. |
| A runaway that calls no binding (`for (;;) {}`, a `try`/`catch` loop around a refused binding, an endless microtask chain, a catastrophic regular expression) | stopped at its slice, uncatchably | never stopped: it holds its pool thread for good, and the widget never shows its stop (its queue never drains); booted again (its bubble scrolled back), it takes the other thread too. One that ends is stopped as it returns | The runtime's check runs only where script reaches the backend (below). Accepted by the user (2026-11-18). |
| Where and how often the runtime's check runs | every QuickJS interrupt poll (10,000 operations) | at a binding call, a native job and an entry's return, at most every 5 ms of the thread's CPU (`JSCCx::checkIfDue`) | Nothing else in JSC's public API calls back while script runs. A test's fake clock (1 ms a check) runs that much slower in real time. |
| `unhandledrejection`, `rejectionhandled` and the reports of unhandled rejections | as HTML says | never: nothing is tracked (`Cx::markPromiseHandled` does nothing) | JSC's public API has no rejection tracker (JSGlobalContextSetUnhandledRejectionCallback is private; the user, 2026-11-18). |
| A native job queued from host code | in the one job queue, in order with the reactions | at the runtime's next checkpoint, before reactions it causes, which JSC runs as each of its calls returns | JSC drains its microtasks as every outermost entry returns (Task 3 ruling). |
| A native job's failure | reported as the checkpoint runs it | reported at the checkpoint after the entry whose drain ran it | A job never throws into JSC: its derived promise would be an unhandled rejection. |
| A refused module import | counted (EngineHooks::moduleRefused) and refused | a SyntaxError, not counted | No module scripts on JSC (above). |
| A platform object's own `@@toStringTag` | none (its prototype's) | JSC describes one, its interface's name (not in Reflect.ownKeys); the value seen is the same | JSC answers a callback object's @@toStringTag with its class's name, so each interface has a class named after it (JSCCx::processClass). |
| A timer set by a microtask that a timer callback queued | at nesting level 0 (the microtask is not the timer's task) | at the callback's level, so clamped once more | JSC drains a callback's microtasks before its entry returns, while the loop still holds the timer's nesting level; a task-long outer entry would break HTML's per-listener checkpoints (Task 2 ruling). |
| A proxy given to structuredClone or as a wallet transaction's `messages` | refused (DataCloneError, TypeError: QuickJS sees the proxy) | read through its traps: cloned; a proxied array is no array to the wallet | isProxy and proxyTarget (above). |
| Live objects after a collection | exact | up to 8 more (`wr_test::collectorSlack`): what a stale slot of a live native frame last pointed to | JSC scans the native stack conservatively, its collector's own frames included: a hole in one, over a call that returned, can keep what that call made, a whole parsed tree from one slot. A test that counts zeroes that stack first (`wr_test::clobberStack`); ASan's larger frames showed it. Its lifetime rules are pinned by Tests/JSC/ (edges across collections, a deep tree in one pass, the binding tests' leftover counts). |
| How deep script recurses through bindings | to QuickJS's 1 MB stack limit | to JSC's limit, near the thread's stack's end; a binding with less than 256 KB left throws a RangeError | JSC's API has no stack limit to set; the reserve keeps the binding's own calls into JS working (JSCGlue.h). |
| The realm's globals | ES's, QuickJS's InternalError, SharedArrayBuffer, DisposableStack, AsyncDisposableStack and SuppressedError | ES's without those (WebAssembly is removed at creation: the sandbox leaves it out, `testWhatTheSandboxLeavesOutIsAbsent`) | Each engine's built-ins (D5). |
| `Object.getOwnPropertyNames(globalThis)` | lists NaN, Infinity and undefined | does not (they are there, with their descriptors) | JSC's class-callback global lists no static value property of its own. |
| Intl and the locale-sensitive methods (`toLocaleString`, `localeCompare`, …) | the runtime's, over Host::intl | JSC's own, its locale data | JSC's built-ins win (D5). The corpus's goldens are QuickJS's for this reason. |
| `Math.pow` and `**` with an integer exponent up to 1000 | libm's pow | repeated squaring: the last digits differ (`1.0054166…**360`: …867253 vs …867206) | JSC's built-in (Safari's numbers, D5). |
| `Date.prototype.toString` | the offset ("GMT+0800") | the offset and the zone's name ("GMT+0800 (Central Indonesia Time)") | JSC's built-in (D5). `testTheValueAPIAnswersAlikeOnBothEngines` sets it aside. |
| A proxy of a function, as a string | `function () { [native code] }` | `function ProxyObject() { [native code] }` | Each engine's Function.prototype.toString. |
| An own property defined at a supported index of an indexed object (`Object.defineProperty(collection, '0', …)`) | accepted, and it wins over the item | accepted, and the item wins | JSC's class callbacks answer first and its API has no [[DefineOwnProperty]] callback to refuse the define (WebIDL refuses it on both; QuickJS's own exotic objects accept it too). |
| `Object.defineProperty(dataset, k, { configurable: false })` | sets the item and returns | sets the item, then a TypeError | A named exotic object is a Proxy on JSC, whose invariants refuse a non-configurable own property the target lacks. |
| `isError` on a JSC without `Error.isError` (before macOS 27's) | QuickJS's brand | `Object.prototype.toString`'s answer, which reads `@@toStringTag` | The realm falls back where `Error.isError` is missing: a plain object tagged `Error` clones as an Error there. Its one caller is `structuredClone`, which the widget calls and which reads the value's properties with Get on either engine (HTML), so the class string's read of `@@toStringTag` runs nothing a clone would not. Every system the matrix checks has `Error.isError` (iOS 18.6, 26.0, 26.5, 27.0, 27.1 and macOS 27: `testOnlyAnErrorClonesAsAnError` logs it); JSC runs from iOS 15.0 (no floor, the user's call), where older systems take the fallback, none of them checked here: Xcode 27.1 offers no simulator runtime below 18.6. |
| An uncaught error's message and position | QuickJS's wording ("d3 is not defined", its column) | JSC's ("Can't find variable: d3", its column) | Each engine words its own errors. |

| Case | Cause |
|---|---|
| testOutOfMemoryInAPromiseStops, testTheMemoryLimitStillStops, testOutOfMemoryStopsTheRuntime, testNativeOutOfMemoryCannotBeCaught, testAStopIsNotCaughtWhenItsErrorCannotBeBuilt, testOutOfMemoryStopsAtEveryLimit, testOutOfMemoryCannotBeCaught | The JS heap's memory limit: JSC's heap has no cap (spec D7, D15); on JSC these allocate until the process dies. |
| testABlobTypeIsInTheJSHeap, testATimerThatCouldNotBeScheduledIsNotKept, testARefusalInsideAHandlerChangeIsFinal | They measure or squeeze QuickJS's heap (its account is the JS heap; JSC's is the DOM's). |
| testAHugeTextStopsWithTheTextLimitNotMemory | QuickJS's String borrows an engine string; JSC's copies it at the boundary (spec §6), so a 5 MB text passes a 2 MiB headroom as Memory before the text limit sees it. The widget stops either way. |
| testAnImageKeepsNoCopyOfItsSource | The same copy: each image's `src` is a String of its own on JSC (60 images of one 1 MB data URL hold 60 copies). A conversion cache keyed by the JSC string would share them (a numbers item, D12). |
| testDateAndRandomComeFromTheHost | JSC's Date and Math.random are its own (D5). Tests get QuickJS's through HostEnv, which calls Cx::pinHostClock (a Date over the host's clock) and Cx::setRandomSeed (QuickJS's xorshift64*, the same numbers). |
| testTheCorpusMatchesItsGoldens | The goldens record QuickJS's Intl over the host's echo; JSC's Intl is its own (above). The corpus on JSC is checked against QuickJS instead (below). |
| testAHostChangesOperationsAreABatchOfTheirOwn, testAHostChangesCostIsCountedAsAStepsIs, testScriptInsideTheStyleStepStopsAtTheSlice | The fake clock advances a step at each engine check (spec §10: fake-clock tests are QuickJS's). JSC checks at most every 5 ms of the thread's CPU, and only where script reaches the backend, so where these land moves with the machine's load (they passed alone, failed in the gate). JSC's slice is pinned on the real clock by Tests/JSC/JSCStopTests.cpp. |
| testDisposalEndsAtTheStop | JSC (macOS 27) has neither DisposableStack nor `using` (its built-ins, D5). |
| scriptsTimersAndStopsWithoutTheDOM, testACpuStopIsNotCaught, testAHangingBootScriptStopsTheRuntime, testAHangingInsertedScriptStopsTheRuntime, testAReportsConversionsRunNoCheckpoint, testASliceStopsPastItsTime, testAStopInTheCheckpointReachesTheScriptsCaller, testAStopInsideAScriptRestoresCurrentScript, testAStopThatAPromiseSwallowedStillAborts, testAStopWhileCompilingStaysAStop, testAStoppedWidgetKeepsItsLastFlush, testAStringHandlerThatNeverEndsStopsTheWidget, testATaskWithLittleQuotaLeftGetsTheWholeSlice, testBootingAStoppedRuntimeDoesNothing, testBudgetStopEndsDispatch, testCallFunctionHasThreeOutcomes, testDriveReportsTheStopLatch, testEachScriptHasItsOwnBootSlice, testHangingFirstScriptLeavesTheParsedMarkup, testNothingIsCommittedAfterAStop, testQueriesPast1000msStop, testScriptInARenderScopeIsJS, testScriptInAThemeChangesFlushStopsAtTheSlice, testScriptInAWidthChangesFlushStopsAtTheSlice, testScriptOutsideAScriptScopeMeetsTheBackstop, testSetVisibleNeverThrowsToTheHost, testStoppedLoopRunsNothing, testStoppedRuntimeRunsNoFrames, testTaskThatExceedsTheLimitStops, testTheCheckRunsOncePerEnginePoll, testTheCleanupHookRunsWhenTheOutermostScriptReturns, testTheCpuLimitStopsScriptsForGood, testTheQuotaDefersTimersNotEvents, testTheReasonNamesNoQuota, testTheStopStaysUncatchable, testTheWallBackstopStops, testTryCatchCannotSwallowTheStop, testUncatchableStopSurvivesAPromiseCatch | Each stops a runaway that calls no binding (`for (;;) {}`, CpuSliceTests' `kSpin`), which JSC never stops (above): on JSC it would never return. JSC's stop is pinned by Tests/JSC/JSCStopTests.cpp: a loop that calls a binding, the stop's reach, many short entries, a microtask chain, a listener the host dispatched, a thread move. |
| testUnhandledRejectionIsReported, testRejectionListsAreCapped | HTML's rejection tracking: JSC tracks no rejection (above). |
| testAnImportOfAnEarlierModuleScriptFails, testEveryImportIsRefusedBeforeTheLoadedModuleLookup, testModuleScriptsRunWithoutAModuleLoader, testAnInlineModuleCannotImportTheDocumentURL, testAModuleThatRejectsLaterIsAnUnhandledRejection | No module scripts on JSC (above): an import is a SyntaxError, not a refused load. |

## The value API

`testTheValueAPIAnswersAlikeOnBothEngines` (`Tests/JSC/JSCValueOracleTests.cpp`) makes about 70 edge values by script
on both engines (numbers at every edge, lone surrogates, a 70,000-unit string, symbols, BigInts, wrappers, objects with
`valueOf`, `toString` or `Symbol.toPrimitive`, one that throws, built-ins, proxies, platform objects) and describes
each through every test and conversion `Cx` has: alike on both but for the rows above. It found that JSC's API converts
a BigInt to a number, itself or from an object's ToPrimitive, where ToNumber throws a TypeError (`JSCCx::toNumber`).

## The corpus

`testTheCorpusRunsAlikeOnQuickJSAndJSC` (`Tests/CorpusGoldenTests.cpp`) runs every corpus document on both engines in
one process and compares what the goldens record (the end, host calls, DOM, layout, paint), with Intl and `Math.pow`
made the same on both and an uncaught error's wording set aside (the rows above): all 279 documents run alike. The
comparison found WebAssembly, the seeded random's generator and `Math.pow`.

## WPT

`wpt-expectations-jsc.txt` ratchets apart (`:WidgetRuntimeJSCWPTTests`). Against QuickJS's file it differs in three
records:

| Record | QuickJS | JSC | Cause |
|---|---|---|---|
| dom/collections/HTMLCollection-own-props.html, "Setting array index while indexed property exists (strict)" | PASS | FAIL | A refused write to a supported index is silent in strict code (above). |
| html/webappapis/timers/timer-nesting-not-inherited-in-microtask.html | PASS | FAIL | A callback's microtasks run at its timer nesting level (above). |
| dom/collections/HTMLCollection-supported-property-names.html, "Object.getOwnPropertyNames on HTMLCollection with expando object" | FAIL | PASS | JSC lists the class callback's names before the object's own, as WebIDL orders them. |

A promise the host resolves with no script on the stack is resolved at the runtime's checkpoint on JSC
(`Cx::runsMicrotasksOnReturn`, Sources/Support/Promises.cpp): resolved at once, its reactions would run as the call
returned, inside the host's algorithm (Web Animations' "all timelines are updated before running microtasks").

