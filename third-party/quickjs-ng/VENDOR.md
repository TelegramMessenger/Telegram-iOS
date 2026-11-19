# quickjs-ng (our fork)

**This is our fork of quickjs-ng (the user, 2026-10-16), not a pristine vendor copy.** Engine-level features
the message-widget runtime needs go here directly, each recorded below as a numbered change with what it does, why,
and the test that pins it. Plus a 40-line C shim (`shim/qjs_shim.c`, `include/qjs_shim.h`), copied from
widget-sandbox `packages/ios/Sources/CQuickJS` at commit 862eec8.

**Upstream is [TelegramMessenger/quickjs](https://github.com/TelegramMessenger/quickjs)**, itself a quickjs-ng fork:
`quickjs/` and `include/quickjs.h` are its `master` at `b526a817` (quickjs-ng `9b06171`, v0.17.0 and 21 commits, with
TelegramMessenger's 43 on top) merged with the changes below. To see them, diff against that commit's files:
`git -C <clone> show b526a817:quickjs.c | diff - third-party/quickjs-ng/quickjs/quickjs.c` (likewise `quickjs.h`;
every other engine file is upstream's unchanged). To take a newer upstream, three-way merge each file with the
previous upstream commit as the base (`git merge-file`), then run the suites named below. Since M1d
the app ships no precompiled bytecode (the widget-sandbox `.qbc` bundles were deleted with the old runtime), so the
bytecode format is free to change; the `.qbc` notes in the changes below are history.

`tests/upstream/` holds upstream's regression programs for the memory-safety fixes it pins, verbatim from its `tests/`
(with its `assert.js`): `:QuickJSHostTests` runs each as upstream does, as a module, and fails on a thrown or rejected
one (`test_upstream_regressions`). Each aborts under AddressSanitizer on the engine before its fix
(`--copt=-fsanitize=address --linkopt=-fsanitize=address`); on `b02310a` the suite stops at the first, in
`js_finrec_unregister`. They are `b526a817`'s five: `FinalizationRegistry.prototype.unregister()` freeing an entry
under its own walk, `Map`/`Set.prototype.clear()` reading a record an iterator value's finalizer freed, a `WeakRef`
that is a `WeakMap` value of its own target, and two 16-bit counts that a direct `eval` and a mapped `arguments` wrapped
(now a `SyntaxError`). `test_await_using_outside_async` is upstream's `api-test.c` case for `ca3594d`: `await using` in a
for-in/of head is a `SyntaxError` outside an async function (in a class static block or a module's plain function its
disposal suspended a normal frame, which left without closing its closures' references).

Built `-O2` in every configuration, debug included: message widgets run QuickJS with a 2 MB stack
limit, and a debug quickjs-ng spends ~10 KB of C stack per JS call (the old runtime's validator,
css-tree, recursed deeply; a widget's own script can too).

## What upstream decides that a widget sees

- **An `InternalError` cannot be caught** (quickjs-ng #1814), out of memory included (#1810), and TelegramMessenger's
  `9ddb1b8` makes such an exception a runtime state (`JSRuntime.uncatchable_pending`, read by
  `js_uncatchable_pending`): until the host takes it with `JS_GetException` outside any JS frame, no catch,
  finally, Promise executor or reaction, thenable, async function or generator, disposer, iterator `return()` or
  `Error.prepareStackTrace` sees it or turns it into a value, and every poll throws it again. The interrupt's and the
  out-of-memory error are built with the memory limit lifted, so the host gets the error, not bare `null`.
  The native runtime's `classifyFatal` reads an uncatchable error with no latch of its own as an Internal stop, so a
  script's `new InternalError()` or a string past 2^30 - 1 characters (`InternalError: string too long`, which a rope
  reaches without allocating it) stops the widget. A stack overflow is a `RangeError` and stays catchable.
- **`JSInterruptHandler` takes the context** (quickjs-ng #1802): `int (*)(JSContext *, void *)`.
- **Small allocations come from per-runtime slabs** of `mmap`ed pages (`arena_slab_take`, tagged
  `JS_ARENA_SLAB_TAG`), not from the runtime's `JSMallocFunctions`; the memory limit still counts every block
  (`js_malloc_rt`, `js_calloc_rt`, `js_realloc_rt`).

## Changes

Re-apply these after taking a newer upstream; the diff above shows them (change 13 until upstream takes a fix).

1. **The interrupt poll every 100 operations** (2026-10-14, the message-widgets final review's R1). **Reverted
   2026-10-30** (the CPU-clock limits plan, Task 2): the widget's limits are widget-sandbox's, on the thread CPU clock,
   read in the interrupt handler at QuickJS's stock 10,000 polls, as upstream's clients read it; `BUILD` no longer
   sets the define. The `#ifndef` guard stays (harmless). The record below is history; `:QuickJSSmokeTests` now pins
   the stock rate (a 100,000-iteration loop asks the handler 5 to 99 times).
   - What changed:
     - `quickjs/quickjs.c:556` (upstream's line) now sits inside `#ifndef JS_INTERRUPT_COUNTER_INIT … #endif`.
       That guard is the whole source change.
     - `BUILD`'s `quickjs_copts` sets `-DJS_INTERRUPT_COUNTER_INIT=100`. Upstream's value is 10,000.
     - The counter is runtime state, not part of the bytecode format, so the `.qbc` files are unaffected.
   - Why: QuickJS calls the interrupt handler only when a per-context counter, decremented per call entry
     and per backward jump, runs out. A message widget's 500 ms per-task deadline is read there (and before
     every host call, the old runtime's `QuickJSContext.admitsHostCall`). A loop of costly native builtins makes no host call
     and spends megabytes per operation:

     | loop | at upstream's 10,000 | at 100 |
     |---|---|---|
     | `for(;;) x = 'a'.repeat(1 << 22)` | stopped at 38.8 s | 0.62 s |
     | `for(;;) x = JSON.stringify(a)`, 200,000 numbers | stopped at 21.9 s | 0.58 s |

     (`LimitsTests`, the whole pipeline, a fresh iOS 26.5 simulator in a standalone process. The review's C
     driver measured 40.9 and 41.6 s at 10,000.)
   - Cost, through the real engine and its Swift interrupt closure (`ProcessInfo.systemUptime` per poll),
     medians of 7 runs, 10,000 vs 100, two rounds each:
     - pure-JS arithmetic, 10^7 iterations: 184-186 vs 189 ms (+2-3%);
     - 3×10^6 function calls: 75-79 vs 80 ms;
     - 10^6 string concatenations: 44 vs 45-46 ms;
     - boots of fixtures `01`-`05`: 26-31 ms either way, within noise; `09-chartjs-budget` 33-37 vs 31-35 ms.
   - Pinned by:
     - `tests/quickjs_smoke_test.c` (`:QuickJSSmokeTests`): a 100,000-iteration loop polls the handler at
       least 1,000 times (20 at 10,000, the RED run);
     - `MessageWidgetTests`' `LimitsTests.testRepeatLoopIsStoppedAtTheBudget` and
       `testStringifyLoopIsStoppedAtTheBudget`, in both executor modes.

2. **The work counter** (2026-10-15). **Removed 2026-10-30** (the CPU-clock limits plan, Task 7; the user: "exact
   upstream parity here"). The widget's limits are widget-sandbox's, on the thread CPU clock, read in the interrupt
   handler at QuickJS's stock 10,000 polls (`wr::Runtime`), as upstream's clients read them. The counter
   (`JS_GetWorkUnits`, `JS_ChargeWork`, the `JS_WORK_*` rates, the charges in the interpreter, the allocator and the
   builtins, libregexp's `lre_charge_steps` and `lre_charge_work`) is gone with its suites (`:QuickJSWorkTests`,
   `:QuickJSWorkCostTests`, `:QuickJSNativeSweep`); `quickjs.c`, `libregexp.c` and `libregexp.h` are upstream's but
   for the changes below. What it took away: a builtin that does not poll (a `trim` of 4 MB, BigInt division, a
   generic `join` of `{length: 2**40}`) runs to its end, as in upstream, and the slice's stop lands at the next poll
   after it. `git show 2eb055b3ba:third-party/quickjs-ng/VENDOR.md` has the record, its calibration and the
   native-path sweep's findings.
3. **Host auto-init properties** (2026-10-16, the native runtime's interface objects, `docs/message-widgets-native-runtime.md`).
   - What: `JS_DefineHostAutoInitProperty` defines a property in QuickJS's own auto-init state with a fifth kind,
     `JS_AUTOINIT_ID_HOST`, whose value the runtime's `JSHostAutoInitFunc` makes on first read.
     Contract: the function must not define or remove any property of `obj` and must not read the property being
     made (that re-enters the build and corrupts memory; no runtime guard, to leave upstream's path alone for the four
     existing kinds). Reading other properties of `obj` is safe. The auto-init tag
     in `JSProperty.u.init.realm_and_id` grew from two bits to three (the four upstream kinds used all of two).
   - Why: a widget gets ~80 DOM interface objects on its global without building any until used; scripts see
     ordinary data properties (`getOwnPropertyDescriptor`, `in`, enumeration), unlike an accessor. Used by the
     widget runtime's QuickJS backend, `submodules/TelegramUI/Components/MessageWidget/WidgetRuntime/Sources/Engine/QuickJS/QuickJSEngine.cpp` and `QuickJSInterfaces.cpp`.
   - Pinned by `tests/quickjs_host_test.c` (`:QuickJSHostTests`), `test_host_autoinit`.

4. **Class prototypes on first use** (2026-10-16, spec section 6.2).
   - What: `JS_SetClassProtoInitFunc`. `JS_NewObjectClass` and `JS_GetClassProto` (through `js_class_proto`) ask the
     runtime's function for a host class's prototype the first time the context's slot is still null; the result
     is kept in `ctx->class_proto[id]`. Built-in classes (`< JS_CLASS_INIT_COUNT`) are untouched.
     Contract: the function must not ask for the prototype of the class it is making (re-entry, no guard); the
     parent's is the intended pattern.
   - Why: a DOM wrapper of a class whose interface no script has touched yet gets its prototype (and the parent
     chain) built then, so creating a context builds no DOM prototypes at all. Used by the backend's
     `QuickJSEngine.cpp` (`QuickJSCx::classProtoInit`'s registration).
   - Pinned by `tests/quickjs_host_test.c`, `test_class_proto_on_first_use`.

5. **String access for the DOM** (2026-10-16, spec sections 4 and 6).
   - What: `JS_GetStringLength`, `JS_FlattenString`, `JS_GetStringView` (the latin1 or UTF-16 characters of a flat
     string, no copy), `JS_SubString` (UTF-16 offsets, clamped), `JS_ConcatStrings2` (non-consuming).
   - Why: the widget runtime's QuickJS backend reads a QuickJS string's latin1 or UTF-16 characters without a copy
     where it takes a string into the runtime's own storage (`wr::String`: `submodules/TelegramUI/Components/MessageWidget/WidgetRuntime/Sources/Engine/QuickJS/QuickJSValues.cpp`,
     `JS_FlattenString` and `JS_GetStringView`) and where the generated glue reads a string argument (`Glue.h`,
     `QuickJSEngine.cpp`). The DOM keeps its strings in the runtime's own storage, not as QuickJS strings, so
     `JS_GetStringLength`, `JS_SubString` and `JS_ConcatStrings2` have no caller in the runtime; the test below
     still pins them.
   - Pinned by `tests/quickjs_host_test.c`, `test_string_access`.
6. **A host-class global object** (2026-10-17, the native runtime's `Window`, M1b plan Ruling 1).
   - What: `JS_SetGlobalObjectClass(rt, class_id)`. `JS_AddIntrinsicBasicObjects` makes `ctx->global_obj` an object
     of that class (a host class registered with `JS_NewClass`) instead of `JS_CLASS_OBJECT`. Its `[[Prototype]]` is
     still `Object.prototype`. The intrinsics install on it unchanged: every installer only defines properties on
     `ctx->global_obj`, and none reads its class. 0, the default, keeps upstream's plain object. A built-in or
     unregistered class aborts.
   - Why: WebIDL's global object is a platform object (`Window`). `JS_SetOpaque` refuses built-in classes, so a plain
     global could not carry the Window payload, and every brand check on `window`, or on an undefined `this`, would
     fail. Used by the backend's `QuickJSEngine.cpp`, when the interface table has a `[Global]` interface.
   - Pinned by `tests/quickjs_host_test.c`, `test_global_object_class`. It checks that the global's class, opaque,
     `gc_mark` and finalizer work, that the intrinsics work on such a global, and that 0 restores a plain one.
7. **Host time and randomness** (2026-10-17, the native runtime's deterministic mode, spec section 8, M1b plan
   Ruling 2).
   - What:
     - `JS_SetWallClockFunc(rt, func, opaque)`: `date_now()` (`Date.now()`, `new Date()`, `Date()`) reads the host's
       function instead of `js__gettimeofday_us()`. The value is floored, and one that is not finite or is outside
       the time value range reads as 0. `NULL` restores the system clock.
     - `JS_SetRandomSeed(ctx, seed)`: restarts `Math.random`'s xorshift state (0 is taken as 1).
     - `ctx->hash_seed`, which is derived from the state at context creation, is left alone. Changing it would break
       every existing Map and Set, and XOR with a constant keeps every bucket collision, so nothing observable
       depends on it.
   - Why: in the native runtime's test mode a whole widget run (time, randomness) must repeat exactly. The
     runtime gives `Date` the host's clock and seeds `Math.random` from its options (`wr::Runtime::create`), through
     the backend's `QuickJSEngine.cpp` (the clock is `EngineHooks::wallClockMs`) and `QuickJSCx::setRandomSeed`.
   - Pinned by `tests/quickjs_host_test.c`, `test_wall_clock_and_random_seed`.
8. **An uncatchable error through a Promise executor** (2026-10-17, the native runtime's stop latch, M1b plan Global
   Constraints "Stops are final"; Task 5 fix round 1, ruling R2). **Upstream's since the TelegramMessenger/quickjs
   merge** (`9ddb1b8`): its `js_promise_constructor` propagates whenever `js_uncatchable_pending` says so, which
   covers the host's stop (change 10). No source change of ours is left; the test below still pins it.
   - What: `js_promise_constructor` returns the exception, still pending, when the executor ends with an uncatchable
     error, instead of rejecting the new promise with it. That is what `js_async_function_resume` and
     `promise_reaction_job` already do. A catchable exception still rejects, as the standard says.
   - Why: the host stops a widget with QuickJS's uncatchable "interrupted" (its interrupt handler). The
     constructor caught it like any exception, so `new Promise(() => { for (;;) {} }); after()` ran `after()` after
     the stop, and `JS_Eval` returned success on a stopped runtime.
   - The other places that turn an exception from user code into a rejection (the thenable job, the async generator,
     the resolve function's `then` read, `Promise.try`, the `all`/`allSettled`/`any`/`race` iteration,
     `AsyncDisposableStack` disposal) test `js_uncatchable_pending` too, upstream. The runtime also checks its latch
     after every call into JS returns (`wr::Runtime::leaveScript`, `runScript`).
   - Pinned by `tests/quickjs_host_test.c`, `test_uncatchable_executor`. A latching handler stops
     `new Promise(() => { for (;;) {} })`. The test checks that `JS_Eval` returns an uncatchable exception, that the
     statement after it never ran, and that a catchable throw from an executor still rejects.
9. **A host hook at the memory limit** (2026-10-17, the native runtime's stop latch, M1b plan Global Constraints "Stops
   are final"; inserted Task 12a).
   - What: `JS_SetMemoryLimitFunc(rt, func, opaque)`. `js_malloc_rt`, `js_calloc_rt` and `js_realloc_rt` call
     `func(rt, opaque)` each time their `malloc_limit` check refuses an allocation, just before they return NULL
     (`js_memory_limit_refused`). Those three checks are where the limit is enforced, and every allocation it counts
     goes through one of them (`js_malloc` and its kin, the arena behind them, libregexp's `lre_realloc`, a host's
     `js_malloc_rt`). A NULL for another reason does not call it: the backing allocator's own failure, `js_calloc_rt`'s
     size overflow.
     - A shrinking realloc is refused too, and calls the hook, when the usage is already past the limit: the check
       compares requests with the limit, while the usage it counts is each block's usable size plus `MALLOC_OVERHEAD`,
       so the usage can pass the limit by a block's slack. That is a refusal at the limit like any other, so it is not
       gated on `size > old_size`.
     - After the hook, every context's next interrupt poll asks the handler at once (`js_request_poll`), not up to
       `JS_INTERRUPT_COUNTER_INIT` operations later, so a stop the hook latched lands at the next poll site. Only when a
       hook is set.
     - Contract: there is no context. It runs inside the allocation, from the middle of any engine operation (a GC, a
       parse, building an error), so it must not allocate, run JS, throw or call into QuickJS.
     - Unset (the default; NULL removes it) the allocator is upstream's: the field is read only on the refusal path.
   - Why: the native runtime's hook latches its Memory stop at the refusal itself (the backend's
     `QuickJSCx::memoryLimitRefused`, set in `QuickJSEngine.cpp`, calls `EngineHooks::memoryLimitHit`, which is
     `wr::Runtime`'s), so the stop reads Memory whatever the engine throws then, and its interrupt handler says stop at
     the next poll.
     Upstream makes the out-of-memory error uncatchable and builds it with the limit lifted (above), but only until the
     host takes it; the latch makes the stop final (change 10) and says why the widget stopped.
   - Pinned by `tests/quickjs_host_test.c`, `test_memory_limit_func`: each refusal at the limit (malloc, calloc, a
     growing realloc, a script's `repeat`) calls the hook exactly once with its runtime and opaque, an allocation
     under the limit (growing and shrinking included) never does, nor calloc's overflow or a backing allocator's own
     NULL, and with the hook removed a refusal still returns NULL; either way the host gets `InternalError: out of
     memory`, which the script's catch never sees.
     `test_memory_limit_poll`: after a refusal the hook saw, the very next poll (a call's) asks the handler; with no
     hook a refusal moves no poll. The native runtime's `RuntimeHookTests` pin the stop
     (`testOutOfMemoryStopsAtEveryLimit`, `testOutOfMemoryCannotBeCaught`, `testOutOfMemoryInAPromiseStops`,
     `testAScriptsOwnThrowNullIsCatchable`).
10. **The host's stop: nothing is catchable once it is set** (2026-10-17, the native runtime's stop latch, M1b plan
    Global Constraints "Stops are final"; folded into upstream's uncatchable state at the TelegramMessenger/quickjs
    merge).
    - What: `JS_SetStopped(rt)` sets a per-runtime flag (`JSRuntime.stopped`) that nothing clears, and makes every
      context's next poll ask the handler at once (`js_request_poll`). Two lines of upstream's code read it
      (`git grep -n "fork change 10" third-party/quickjs-ng/quickjs`):
      - `js_uncatchable_pending(ctx)`, upstream's one test of whether the pending exception must reach the embedder,
        answers yes while it is set (`rt->uncatchable_pending || rt->stopped`). Every site upstream guards with it then
        treats any exception as uncatchable, whatever was thrown, bare `null` included, and whether or not the host has
        taken one since: catch and finally in the interpreter's unwinding and after an iterator's `return()`, async
        functions and generators, promise reactions and executors, `Promise.try`, `Promise.all` and its kin, thenables,
        both disposal loops (`js_dispose_resources`, `OP_using_dispose`), `Error.prepareStackTrace` and
        `Error.stackTraceLimit`'s `valueOf` (not called at all), a typed array element's conversion under
        `Reflect.defineProperty` (`git grep -n js_uncatchable_pending third-party/quickjs-ng/quickjs`).
      - `js_clear_uncatchable_pending` (the host's `JS_GetException` outside any frame, `JS_ResetUncatchableError`)
        leaves the forced polls in place on a stopped runtime, so after every stop the host absorbed the next poll
        site asks the handler at once, not `JS_INTERRUPT_COUNTER_INIT` operations later.
      It allocates nothing, runs no JS and cannot fail, so a host can call it from its interrupt handler and its
      memory-limit hook (change 9). Unset (the default, and every runtime that never calls it) both lines are upstream's.
    - Why: upstream's state ends when the host takes the exception; the host's stop is for good (its CPU limits, its
      memory, a count cap, an internal failure), and from then on nothing may run on, whatever a script throws next. A
      script's own `throw null` before any stop is unchanged: nothing reads `null` as a stop. Called by the backend's
      `QuickJSCx::setStopped` (`QuickJSCx.h`), which `wr::Runtime::stop` calls.
    - Pinned by `tests/quickjs_host_test.c`, `test_stopped`: unset, a thrown `null`, a plain object and a number are
      caught and their finally runs, a promise reaction's `null` rejects and an async function's catch runs after its
      await; set, none of the four scripts' catch or finally runs, nor around the interrupt's error, and an async
      function (before and after its await), a reaction and an executor each propagate a `null`; a stop latched in the
      `return()` of a for-of an exception is leaving skips the catch it was heading for; an async function that returns
      after the stop at the memory limit propagates the interrupt's error instead of aborting the process.
      `test_stopped_next_poll`: right after `JS_SetStopped`, and after each stop the C caller absorbed
      (`Error.stackTraceLimit = 0`, the first stop's error kept alive), the next poll site, a call that allocates
      nothing, asks the handler and throws. `test_stopped_prepare_stack_trace`: with a looping `Error.prepareStackTrace`,
      no stop's throw runs an iteration of it. `test_stopped_disposal`: a native disposer that stops the runtime on its
      1,000th (100th) call and throws, in a stack of 100,000 `defer`s disposed by `dispose()` and by
      `{ using t = s; }`, and in a scope of 1,000 `using` declarations: no disposer runs after it, at most one poll asks
      the handler, and nothing leaks (`JS_FreeRuntime`'s object-list assertion). Without the flag in
      `js_uncatchable_pending`, 7 checks of `test_stopped` fail; with the clear resetting the polls on a stopped
      runtime, `test_stopped_next_poll` fails. The native runtime's `RuntimeHookTests`
      (`testAStopIsNotCaughtWhenItsErrorCannotBeBuilt`, `testACpuStopIsNotCaught`, `testOutOfMemoryCannotBeCaught`,
      `testDisposalEndsAtTheStop`) and `TimerTests` (`testATimerThatCouldNotBeScheduledIsNotKept`) pin it end to end.
11. **The walks of a context's loaded modules are charged** (2026-10-17). **Removed 2026-10-30** with change 2, whose
    counter it charged (`JSContext.loaded_module_count`, `js_charge_loaded_modules`): `import.meta`'s walk of the
    loaded modules is upstream's again, and its time is the slice's like any other. The native runtime's module
    normalize hook still refuses every import before `js_find_loaded_module` (`wr::Runtime::refuseModule`).
12. **No dumps without an explicit opt-in** (2026-10-17, the M1b final review's I1; M1b plan Global Constraints
    "Work").
    - What: `BUILD`'s `quickjs_copts` define `QJS_DISABLE_DUMPS`, upstream's opt-out (`#if !defined(NDEBUG) &&
      !defined(QJS_DISABLE_DUMPS)` / `#define ENABLE_DUMPS`), so no configuration compiles the dumps in. No source
      change. Dropping the define in a local `quickjs_copts` turns them back on for debugging in a build without
      `NDEBUG`, with the cost below.
    - Why: `ENABLE_DUMPS` does not only compile the dump code in. It adds a list link to every string
      (`JSString.link`) and a list of them to the runtime (`JSRuntime.string_list`), so every string and atom
      allocation is larger. The memory limit and the GC thresholds count them (and so did the work counter, change 2,
      while it was there), so a build without `NDEBUG` (Bazel's default configuration, the app's debug builds) reached
      the memory limit and ran the collector at other points than `-c opt`, and took other in-place concatenation
      decisions (`JS_ConcatString2` compares the block's usable size with `sizeof(*p1)`). A widget would have been
      stopped at different points in the app's debug and release builds. Measured with the native runtime's WPT runner
      (`:WidgetRuntimeWPTTests`, which printed every page's units then): before the change, all 331 pages' units differed between the default build and `-c opt` (the default build's median page
      35,668 units, 3.8%, more); after it, all 331 are equal, and equal under `-c dbg` too (all three of Bazel's
      compilation modes, measured on the M1b final fix's tree).
    - Left alone: `assert` still follows `NDEBUG`. `-DNDEBUG` is not added to `quickjs_copts`: it would also remove
      `JS_FreeRuntime`'s `assert(list_empty(&rt->gc_obj_list))`, which the host suites rely on to catch a leak.
    - The string layout is runtime state, not part of the bytecode format: the `.qbc` files are unaffected.
    - Pinned by `tests/quickjs_host_test.c`, `test_dumps_never_follow_ndebug`: in the suite's default build (no
      `NDEBUG`) `JS_SetDumpFlags(rt, ~0)` keeps nothing and `JS_GetDumpFlags` answers 0, which is what both do with the
      dumps compiled out. Before the change it answered the 24 bits of the flags field (the RED run).
13. **A class constructor is patched only into reserved bytecode** (2026-11-09, found checking TelegramMessenger/quickjs
    `09bb809`, widget-sandbox v0.6.2; upstream's `b526a817` and quickjs-ng's master still have the bug).
    - What: `js_parse_class` reserves four bytes for the constructor's constant-pool index (`emit_u32` after
      `OP_push_const`, at `ctor_cpool_offset`) and patches them with `put_u32` once the class body is parsed. It now
      fails the parse when the function's bytecode buffer recorded an allocation failure (`fd->byte_code.error`)
      instead of patching.
    - Why: a failed `emit_u32` (the buffer could not grow under the memory limit) leaves `ctor_cpool_offset` at the
      buffer's end, so the patch wrote four bytes past it: a heap write out of bounds, in reach of a compile that
      runs out of memory, the class of bug v0.6.2's `push_scope` fix closed. ASan found it with upstream's own sweep at
      1 KB steps (its 48 KB step misses it), on pristine `09bb809` too.
    - Pinned by `tests/quickjs_host_test.c`, `test_parser_out_of_memory`: upstream's scope-heavy and label-heavy
      programs (its sweeps for `09bb809` and `b02310a`) compiled under every memory ceiling 1 KB apart, from none to
      enough, with a guard allocator that puts guard bytes on both sides of each large block (17 overwritten before
      the change, the RED run; none after), and with the default allocator, which is what ASan checks when the suite
      runs with `--copt=-fsanitize=address --copt=-fno-omit-frame-pointer --linkopt=-fsanitize=address` (clean; on
      `09bb809` it reports `b02310a`'s `label_slots[-1]` read in `js_parse_for_in_of`).
    - Left alone: under the same sweep the parser sometimes reports a wrong error for memory (a `SyntaxError`, or an
      exception with none pending) instead of "out of memory". No memory is corrupted; the runtime reports it as the
      script's error (`Runtime::runScript`) and the widget's next allocation meets the limit.
