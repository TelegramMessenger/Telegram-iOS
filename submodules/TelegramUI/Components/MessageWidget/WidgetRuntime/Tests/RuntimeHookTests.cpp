// The runtime's M1b hooks (M1b plan, Task 5): extension slots, the host, the CPU stop and its latch, script depth
// and the cleanup hook, calls into JS, uncaught exceptions, out of memory, and the document through DOMState.
#include <cstdint>
#include <cstdio>
#include <memory>
#include <new>
#include <stdexcept>
#include <string>
#include <vector>

#include "Sources/DOM/DOM.h"
#include "Sources/Support/Callbacks.h"
#include "Tests/DOMHarness.h"
#include "Tests/HostHarness.h"

namespace {

/// A C++ failure on the host's side of a call into JS. (The engine's own out-of-memory error, which only a backend can
/// make, is the backend's test: Tests/QuickJS/RuntimeHookQuickJSTests.cpp.)
enum class Failure { None, BadAlloc, Other, ThrownTypeError };

void fail(wr::Cx* ctx, Failure failure) {
    switch (failure) {
    case Failure::None:
        return;
    case Failure::BadAlloc:
        throw std::bad_alloc();
    case Failure::Other:
        throw std::runtime_error("host failure");
    case Failure::ThrownTypeError:
        ctx->throwError(wr::ErrorKind::TypeError, "host failure");
    }
}

/// A Host-slot extension that records what the runtime hands it.
class RecordingExtension : public wr::RuntimeExtension {
public:
    int afterScripts = 0;
    /// The cleanup hook throws Aborted, as a checkpoint whose work stops the widget does.
    bool abortInCleanup = false;
    /// What the cleanup hook and the report throw instead of returning.
    Failure failInCleanup = Failure::None;
    Failure failInReport = Failure::None;
    std::vector<std::string> reported;
    wr::Runtime* runtime = nullptr;
    bool* sawDOMWhenDestroyed = nullptr;
    ~RecordingExtension() override {
        if (sawDOMWhenDestroyed) {
            *sawDOMWhenDestroyed = runtime->extension(wr::ExtensionSlot::DOM) != nullptr;
        }
    }
    void afterOutermostScript(wr::Cx* ctx) override {
        afterScripts++;
        if (abortInCleanup) {
            throw wr::Aborted{};
        }
        fail(ctx, failInCleanup);
    }
    void reportException(wr::Cx* ctx, wr::Value exception) override {
        if (failInReport != Failure::None) {
            exception = wr::Value();
            fail(ctx, failInReport);
        }
        try {
            reported.push_back(ctx->toString(exception).utf8());
        } catch (const wr::Thrown&) {
            ctx->takeException();
            reported.push_back("?");
        }
    }
};

/// globalThis.callThrough(f): calls f through wr::callFunction, as a native caller would.
wr::Local callThrough(wr::Cx* ctx, const wr::Local& thisArg, std::span<const wr::Local> args, int magic) {
    wr::CallResult r = wr::callFunction(ctx, args.empty() ? ctx->undefined() : args[0], ctx->undefined(), {});
    if (r.status == wr::CallStatus::Threw) {
        ctx->throwValue(r.value);
    }
    return r.value;
}

/// globalThis.throwBadAlloc(): a native that runs out of C++ memory.
wr::Local throwBadAlloc(wr::Cx* ctx, const wr::Local& thisArg, std::span<const wr::Local> args, int magic) {
    throw std::bad_alloc();
}

/// globalThis.squeezeMemory(): from here every allocation is refused, so the engine cannot build the errors it throws (on
/// QuickJS every one, its out-of-memory error and the interrupt's included, is then bare null).
wr::Local squeezeMemory(wr::Cx* ctx, const wr::Local& thisArg, std::span<const wr::Local> args, int magic) {
    wr::Runtime& runtime = wr::Runtime::from(ctx);
    runtime.setMemoryLimitForTesting(runtime.memoryUsedForTesting());
    return ctx->undefined();
}

/// globalThis.tick(): a disposer that counts its calls, and those made after the runtime stopped.
struct Ticks {
    int calls = 0;
    int afterStop = 0;
};
Ticks g_ticks;

wr::Local tick(wr::Cx* ctx, const wr::Local& thisArg, std::span<const wr::Local> args, int magic) {
    g_ticks.calls++;
    if (wr::Runtime::from(ctx).stopReason() != wr::StopReason::None) {
        g_ticks.afterStop++;
    }
    return ctx->undefined();
}

/// globalThis.stopAfter(n): the CPU deadline n fake milliseconds (interrupt checks) from now, so a stop lands inside what
/// the script does next.
wr::Local stopAfterNative(wr::Cx* ctx, const wr::Local& thisArg, std::span<const wr::Local> args, int magic) {
    const int32_t n = args.empty() ? 0 : int32_t(ctx->toInt64(args[0]));
    wr_test::stopAfter(wr::Runtime::from(ctx), double(n));
    return ctx->undefined();
}

/// A value made by evaluating `code` directly (not a script call: no depth, no hook).
wr::Value evalValue(wr::Cx* ctx, const char* code) {
    return ctx->evaluate(code, "<value>", wr::ScriptKind::Classic);
}

/// A global's value, read without running script (works on a stopped runtime).
wr::Value global(wr::Cx* ctx, const char* name) {
    return ctx->get(ctx->globalObject(), name);
}

/// A global's int32 value (-1 when it is not a number), with the runtime's default memory limit put back first: reading
/// may allocate.
int32_t globalInt(wr::Runtime& runtime, const char* name) {
    runtime.setMemoryLimitForTesting(wr::Runtime::Options().memoryLimitBytes);
    wr::Cx* ctx = runtime.context();
    const wr::Local v = global(ctx, name);
    return ctx->isNumber(v) ? int32_t(ctx->toInt64(v)) : -1;
}

bool aborts(wr::Runtime& runtime, const char* code) {
    try {
        runtime.runScript(code, "<test>", false);
    } catch (const wr::Aborted&) {
        return true;
    }
    return false;
}

/// How a call into JS ended, any C++ exception included (so a wrong one fails a check instead of the process).
enum class Outcome { Completed, Reported, Aborted, Escaped };

Outcome run(wr::Runtime& runtime, const char* code, bool isModule = false) {
    try {
        return runtime.runScript(code, "<test>", isModule) ? Outcome::Completed : Outcome::Reported;
    } catch (const wr::Aborted&) {
        return Outcome::Aborted;
    } catch (...) {
        return Outcome::Escaped;
    }
}

Outcome call(wr::Cx* ctx, const wr::Local& fn) {
    try {
        wr::CallResult r = wr::callFunction(ctx, fn, ctx->undefined(), {});
        return r.status == wr::CallStatus::Returned ? Outcome::Completed : Outcome::Reported;
    } catch (const wr::Aborted&) {
        return Outcome::Aborted;
    } catch (...) {
        return Outcome::Escaped;
    }
}

Outcome evaluate(wr::Runtime& runtime, const char* code) {
    try {
        bool threw = false;
        runtime.evaluateToString(code, "<test>", &threw);
        return threw ? Outcome::Reported : Outcome::Completed;
    } catch (const wr::Aborted&) {
        return Outcome::Aborted;
    } catch (...) {
        return Outcome::Escaped;
    }
}

/// A runtime whose CPU slice ends 200 fake milliseconds from now.
void limitWork(wr_test::DOMEnv& env) {
    wr_test::stopAfter(env.runtime());
}

} // namespace

WR_TEST(testExtensionSlotsAreIndependent) {
    bool sawDOM = false;
    {
        wr_test::DOMEnv env;
        auto extension = std::make_unique<RecordingExtension>();
        RecordingExtension* raw = extension.get();
        extension->runtime = &env.runtime();
        extension->sawDOMWhenDestroyed = &sawDOM;
        env.runtime().setExtension(wr::ExtensionSlot::Host, std::move(extension));
        CHECK(env.runtime().extension(wr::ExtensionSlot::Host) == raw);
        CHECK(env.runtime().extension(wr::ExtensionSlot::DOM) == &wr::DOMState::of(env.ctx()));
    }
    // The host slot goes first: its state may refer to the DOM's, never the other way round.
    CHECK(sawDOM);
}

WR_TEST(testTheDocumentComesFromDOMState) {
    wr_test::DOMEnv env;
    wr::Cx* ctx = env.ctx();
    CHECK(wr::DOMState::of(ctx).hasDocument());
    CHECK(&wr::globalDocument(ctx) == &wr::DOMState::of(ctx).document());
    CHECK_JS(env, "new Text('x').ownerDocument === document");
    CHECK_JS(env, "new Comment('x').ownerDocument === document");
    CHECK_JS(env, "new DocumentFragment().ownerDocument === document");
}

WR_QUICKJS_ONLY(testTheCpuLimitStopsScriptsForGood) {
    wr_test::TestHost host;
    wr_test::DOMEnv env(host);
    wr::Runtime& runtime = env.runtime();
    wr_test::stopAfter(runtime);
    CHECK(aborts(runtime, "for (;;) {}"));
    CHECK(runtime.stopReason() == wr::StopReason::Cpu);
    // Latched: a new slice does not revive it, and nothing runs.
    wr_test::stopAfter(runtime, 1e9);
    CHECK(aborts(runtime, "globalThis.ran = true"));
    CHECK(env.ctx()->isUndefined(global(env.ctx(), "ran")));
    CHECK(runtime.stopReason() == wr::StopReason::Cpu);
}

WR_QUICKJS_ONLY(testTryCatchCannotSwallowTheStop) {
    wr_test::TestHost host;
    wr_test::DOMEnv env(host);
    wr::Runtime& runtime = env.runtime();
    wr_test::stopAfter(runtime);
    CHECK(aborts(runtime, "try { for (;;) {} } catch (e) { globalThis.caught = true } globalThis.after = true"));
    CHECK(env.ctx()->isUndefined(global(env.ctx(), "caught")));
    CHECK(env.ctx()->isUndefined(global(env.ctx(), "after")));
}

WR_QUICKJS_ONLY(testCallFunctionHasThreeOutcomes) {
    wr_test::TestHost host;
    wr_test::DOMEnv env(host);
    wr::Cx* ctx = env.ctx();
    wr::Value ok = evalValue(ctx, "(() => 42)");
    wr::CallResult r = wr::callFunction(ctx, ok, ctx->undefined(), {});
    CHECK(r.status == wr::CallStatus::Returned);
    CHECK_EQ(ctx->toInt64(r.value), int64_t(42));

    wr::Value bad = evalValue(ctx, "(() => { throw new TypeError('t') })");
    wr::CallResult thrown = wr::callFunction(ctx, bad, ctx->undefined(), {});
    CHECK(thrown.status == wr::CallStatus::Threw);
    CHECK(ctx->isError(thrown.value));
    CHECK(env.runtime().stopReason() == wr::StopReason::None);

    wr::Value loop = evalValue(ctx, "(() => { for (;;) {} })");
    wr_test::stopAfter(env.runtime());
    bool aborted = false;
    try {
        wr::callFunction(ctx, loop, ctx->undefined(), {});
    } catch (const wr::Aborted&) {
        aborted = true;
    }
    CHECK(aborted);
    CHECK(env.runtime().stopReason() == wr::StopReason::Cpu);
}

WR_TEST(testCallInterfaceFollowsWebIDL) {
    wr_test::TestHost host;
    wr_test::DOMEnv env(host);
    wr::Cx* ctx = env.ctx();
    wr::Value thisArg = evalValue(ctx, "({ marker: 1 })");
    const wr::Local five = ctx->number(5);

    // An object's operation is read at call time and called with the object as `this`.
    wr::Value object = evalValue(ctx, "globalThis.o = { handleEvent(x) { this.seen = x; return this === o } }");
    wr::CallResult r = wr::callInterface(ctx, object, "handleEvent", thisArg, std::span<const wr::Local>(&five, 1));
    CHECK(r.status == wr::CallStatus::Returned && ctx->toBoolean(r.value));
    CHECK_JS_EQ(env, "o.seen", "5");

    // A function is called with the given `this`.
    wr::Value fn = evalValue(ctx, "(function () { return this.marker })");
    wr::CallResult viaFunction = wr::callInterface(ctx, fn, "handleEvent", thisArg, {});
    CHECK(ctx->toBoolean(viaFunction.value));

    // The getter runs once per call; a property that is not callable is a TypeError.
    wr::Value counted = evalValue(ctx, "globalThis.reads = 0, ({ get handleEvent() { reads++; return () => 3 } })");
    wr::callInterface(ctx, counted, "handleEvent", ctx->undefined(), {});
    CHECK_JS_EQ(env, "reads", "1");
    wr::Value notCallable = evalValue(ctx, "({ handleEvent: 1 })");
    wr::CallResult typeError = wr::callInterface(ctx, notCallable, "handleEvent", ctx->undefined(), {});
    CHECK(typeError.status == wr::CallStatus::Threw);
    CHECK(env.runtime().stopReason() == wr::StopReason::None);
}

WR_QUICKJS_ONLY(testTheCleanupHookRunsWhenTheOutermostScriptReturns) {
    wr_test::TestHost host;
    wr_test::DOMEnv env(host);
    wr::Cx* ctx = env.ctx();
    auto extension = std::make_unique<RecordingExtension>();
    RecordingExtension* recorder = extension.get();
    env.runtime().setExtension(wr::ExtensionSlot::Host, std::move(extension));
    env.runtime().context()->setGlobal("callThrough", env.runtime().context()->newFunction(callThrough, "callThrough", 1), false);

    // Nested calls run at depth >= 1: only the outermost one cleans up.
    CHECK(env.runtime().runScript("callThrough(() => callThrough(() => 1))", "<test>", false));
    CHECK_EQ(recorder->afterScripts, 1);
    CHECK_EQ(env.runtime().scriptDepth(), 0);

    wr::Value f = evalValue(ctx, "(() => 1)");
    wr::callFunction(ctx, f, ctx->undefined(), {});
    CHECK_EQ(recorder->afterScripts, 2);

    // A stop runs no cleanup.
    wr_test::stopAfter(env.runtime());
    CHECK(aborts(env.runtime(), "callThrough(() => { for (;;) {} })"));
    CHECK_EQ(recorder->afterScripts, 2);
    CHECK_EQ(env.runtime().scriptDepth(), 0);
}

WR_TEST(testUncaughtExceptionsAreReported) {
    wr_test::TestHost host;
    wr_test::DOMEnv env(host);
    CHECK(!env.runtime().runScript("throw new Error('boom')", "boom.js", false));
    // With no host extension the runtime logs it.
    CHECK(host.hasLog(wr::LogLevel::Error, "Uncaught Error: boom"));

    auto extension = std::make_unique<RecordingExtension>();
    RecordingExtension* recorder = extension.get();
    env.runtime().setExtension(wr::ExtensionSlot::Host, std::move(extension));
    CHECK(!env.runtime().runScript("throw new RangeError('r')", "r.js", false));
    CHECK(recorder->reported.size() == 1 && recorder->reported[0] == "RangeError: r");
    // A syntax error is reported the same way, and the runtime keeps running.
    CHECK(!env.runtime().runScript("this is not javascript", "s.js", false));
    CHECK(recorder->reported.size() == 2);
    CHECK(env.runtime().stopReason() == wr::StopReason::None);
}

// Final review I3: the default report's ToString counts as script. A call into JS that the exception's toString makes
// (callThrough) is not the outermost one, so the cleanup hook (the microtask checkpoint) does not run inside the
// conversion; the report's caller runs it after.
WR_TEST(testTheDefaultReportsConversionRunsNoCleanup) {
    /// A Host-slot extension that counts the cleanup hook and keeps the default report (logUncaughtException).
    class CleanupCounter : public wr::RuntimeExtension {
    public:
        int afterScripts = 0;
        void afterOutermostScript(wr::Cx*) override { afterScripts++; }
    };
    wr_test::TestHost host;
    wr_test::DOMEnv env(host);
    wr::Cx* ctx = env.ctx();
    auto extension = std::make_unique<CleanupCounter>();
    CleanupCounter* counter = extension.get();
    env.runtime().setExtension(wr::ExtensionSlot::Host, std::move(extension));
    env.runtime().context()->setGlobal("callThrough", env.runtime().context()->newFunction(callThrough, "callThrough", 1), false);
    wr::Value thrown = evalValue(ctx, "({ toString() { callThrough(() => 1); return 'probe'; } })");
    env.runtime().logUncaughtException(ctx, std::move(thrown));
    CHECK_EQ(counter->afterScripts, 0);
    CHECK(host.hasLog(wr::LogLevel::Error, "Uncaught probe"));
    CHECK_EQ(env.runtime().scriptDepth(), 0);
    // The same call made outside a conversion is the outermost one.
    wr::Value f = evalValue(ctx, "(() => callThrough(() => 1))");
    wr::callFunction(ctx, f, ctx->undefined(), {});
    CHECK_EQ(counter->afterScripts, 1);
}

WR_TEST(testTheUncaughtExceptionLogIsCut) {
    // A diagnostic's text is cut at 4,000 bytes (Ruling 14), and only that much of the exception is converted.
    wr_test::TestHost host;
    wr_test::DOMEnv env(host);
    CHECK(!env.runtime().runScript("throw 'x'.repeat(1 << 20)", "big.js", false));
    CHECK(host.logs.size() == 1 && host.logs[0].second == "Uncaught " + std::string(4000, 'x'));
    // Cut at a character boundary: 1,333 three-byte characters are 3,999 bytes; one more would be 4,002.
    CHECK(!env.runtime().runScript("throw '\\u4e00'.repeat(5000)", "wide.js", false));
    CHECK(host.logs.size() == 2 && host.logs[1].second.size() == std::string("Uncaught ").size() + 3999);
    // Ropes (concatenations) are cut the same way: a thrown one, and an Error's toString.
    CHECK(!env.runtime().runScript("throw ('x'.repeat(1 << 20) + '!')", "rope.js", false));
    CHECK(host.logs.size() == 3 && host.logs[2].second == "Uncaught " + std::string(4000, 'x'));
    CHECK(!env.runtime().runScript("throw new Error('x'.repeat(1 << 20))", "error.js", false));
    CHECK(host.logs.size() == 4 && host.logs[3].second == "Uncaught Error: " + std::string(4000 - 7, 'x'));
    CHECK(env.runtime().stopReason() == wr::StopReason::None);
}

WR_QUICKJS_ONLY(testOutOfMemoryStopsTheRuntime) {
    wr_test::TestHost host;
    wr_test::DOMEnv env(host);
    env.runtime().setMemoryLimitForTesting(size_t(32) << 20);
    // Doubling strings: the allocator refuses the 16 MiB one and latches the stop (quickjs-ng change 9).
    CHECK(aborts(env.runtime(), "var a = []; for (let n = 1024; ; n *= 2) a.push('x'.repeat(n))"));
    CHECK(env.runtime().stopReason() == wr::StopReason::Memory);
}

WR_QUICKJS_ONLY(testOutOfMemoryStopsAtEveryLimit) {
    // Wherever the limit falls, the widget stops with Memory. A refusal that leaves too little free to build QuickJS's
    // out-of-memory error makes QuickJS throw bare null, which reads as an ordinary exception; the latch at the
    // allocator (quickjs-ng change 9) decides instead. This loop of 160 KB arrays, the first form of the test above,
    // landed there for 29% of the limits within 160 KB of 32 MiB (Task 12).
    int failed = 0;
    for (size_t i = 0; i < 64; i++) {
        size_t limit = (size_t(32) << 20) - size_t(160) * 1024 + i * 5 * 1024;
        wr_test::TestHost host;
        wr_test::DOMEnv env(host);
        env.runtime().setMemoryLimitForTesting(limit);
        Outcome outcome = run(env.runtime(), "var a = []; for (;;) a.push(new Array(10000).fill(1))");
        if (outcome != Outcome::Aborted || env.runtime().stopReason() != wr::StopReason::Memory) {
            failed++;
            std::printf("  limit %zu: outcome %d, stop reason %d\n", limit, int(outcome), int(env.runtime().stopReason()));
        }
    }
    if (failed) {
        std::printf("  %d of 64 limits did not stop with Memory\n", failed);
    }
    CHECK_EQ(failed, 0);
}

WR_QUICKJS_ONLY(testOutOfMemoryCannotBeCaught) {
    // QuickJS's out-of-memory error is an ordinary error, but the allocator latched the stop when it refused (quickjs-ng
    // change 9), and from then on no exception can be caught (change 10): the catch does not run, and the widget stops
    // there, with no other limit.
    wr_test::TestHost host;
    wr_test::DOMEnv env(host);
    wr::Runtime& runtime = env.runtime();
    runtime.setMemoryLimitForTesting(size_t(32) << 20);
    CHECK(run(runtime, "try { new ArrayBuffer(256 << 20) } catch (e) { globalThis.caught = true } for (;;) {}") == Outcome::Aborted);
    CHECK(runtime.stopReason() == wr::StopReason::Memory);
    CHECK(env.ctx()->isUndefined(global(env.ctx(), "caught")));
}

WR_QUICKJS_ONLY(testOutOfMemoryInAPromiseStops) {
    // The allocator latched the stop when it refused (quickjs-ng change 9), before QuickJS threw its out-of-memory error,
    // so the executor and the reaction propagate that error rather than rejecting with it (change 10): no rejection, and
    // nothing after the constructor runs.
    {
        wr_test::HostEnv env;
        env.runtime().setMemoryLimitForTesting(size_t(32) << 20);
        CHECK(run(env.runtime(), "new Promise(() => { new ArrayBuffer(256 << 20) }); globalThis.after = true") == Outcome::Aborted);
        CHECK(env.runtime().stopReason() == wr::StopReason::Memory);
        CHECK_EQ(env.runtime().scriptDepth(), 0);
        CHECK(env.ctx()->isUndefined(global(env.ctx(), "after")));
        // No rejection is reported after the latch, and no uncaught exception.
        CHECK(env.host().diagnostics.empty());
    }
    {
        // A reaction runs in the microtask checkpoint after the script.
        wr_test::HostEnv env;
        env.runtime().setMemoryLimitForTesting(size_t(32) << 20);
        CHECK(run(env.runtime(), "Promise.resolve().then(() => { new ArrayBuffer(256 << 20) })") == Outcome::Aborted);
        CHECK(env.runtime().stopReason() == wr::StopReason::Memory);
        CHECK_EQ(env.runtime().scriptDepth(), 0);
        CHECK(env.host().diagnostics.empty());
    }
}

WR_QUICKJS_ONLY(testAStopIsNotCaughtWhenItsErrorCannotBeBuilt) {
    // Once a stop is latched no exception can be caught (quickjs-ng change 10), even where QuickJS cannot build the
    // interrupt's error and throws bare null. squeezeMemory leaves no room for any allocation, so every error is null:
    // the state Task 12a found at one limit of the sweep above (33,651,712, with the sweep's script in a try), where this
    // loop caught all 1,000,000 polls after the Memory latch and ran 126M units past a 50M-unit budget. Here the refused
    // ArrayBuffer latches Memory: neither its own catch nor any in the loop runs.
    wr_test::TestHost host;
    wr_test::DOMEnv env(host);
    wr::Runtime& runtime = env.runtime();
    runtime.context()->setGlobal("squeezeMemory", runtime.context()->newFunction(squeezeMemory, "squeezeMemory", 0), false);
    // The globals exist before the squeeze: assigning them allocates nothing.
    CHECK(run(runtime, "var n = 0, caught = 0; squeezeMemory(); try { new ArrayBuffer(1024) } catch (e) { caught++ }"
                       " for (let i = 0; i < 100000; i++) { try { for (;;) {} } catch (e) { n++ } }") == Outcome::Aborted);
    CHECK(runtime.stopReason() == wr::StopReason::Memory);
    CHECK_EQ(globalInt(runtime, "caught"), 0);
    CHECK_EQ(globalInt(runtime, "n"), 0);
}

WR_QUICKJS_ONLY(testDisposalEndsAtTheStop) {
    // A disposal calls every remaining disposer, collecting their exceptions; once a stop is latched the first disposer to
    // throw ends it (quickjs-ng change 10): in a DisposableStack (also through `using`) and in a scope's `using`
    // declarations. Before that a stack of 100,000 defers ran millions of units past its budget's stop.
    // QuickJS polls its interrupt every 10,000 calls and jumps (stock quickjs-ng since the CPU-clock limits plan's
    // Task 2), so the scope's disposers are more than that many.
    std::string scope = "function scope() { using a0 = d";
    for (int i = 1; i < 20000; i++) {
        scope += ", a" + std::to_string(i) + " = d";
    }
    scope += "; }";
    struct Case {
        const char* setup;
        const char* dispose;
        int total;
    };
    const std::string stack = "var s = new DisposableStack(); for (let i = 0; i < 100000; i++) s.defer(tick)";
    const std::string declarations = "var d = { [Symbol.dispose]: tick }; " + scope;
    const Case cases[] = {
        {stack.c_str(), "stopAfter(1); s.dispose()", 100000},
        {stack.c_str(), "stopAfter(1); { using t = s; }", 100000},
        {declarations.c_str(), "stopAfter(1); scope()", 20000},
    };
    for (const Case& c : cases) {
        wr_test::TestHost host;
        wr_test::DOMEnv env(host);
        wr::Runtime& runtime = env.runtime();
        runtime.context()->setGlobal("tick", runtime.context()->newFunction(tick, "tick", 0), false);
        runtime.context()->setGlobal("stopAfter", runtime.context()->newFunction(stopAfterNative, "stopAfter", 1), false);
        CHECK(run(runtime, c.setup) == Outcome::Completed);
        g_ticks = Ticks{};
        CHECK(run(runtime, c.dispose) == Outcome::Aborted);
        CHECK(runtime.stopReason() == wr::StopReason::Cpu);
        // The stop landed inside the disposal, and at most one disposer ran after it.
        CHECK(g_ticks.calls > 0 && g_ticks.calls < c.total);
        CHECK(g_ticks.afterStop <= 1);
        if (g_ticks.afterStop > 1 || g_ticks.calls >= c.total) {
            std::printf("  `%s`: %d of %d disposers ran, %d after the stop\n", c.dispose, g_ticks.calls, c.total, g_ticks.afterStop);
        }
    }
}

WR_QUICKJS_ONLY(testACpuStopIsNotCaught) {
    // The slice's interrupt cannot be caught: with memory to spare it is QuickJS's uncatchable error; with none (the
    // squeeze) it is bare null, which only the latch's stop makes uncatchable (quickjs-ng change 10). Before that change
    // the squeezed loop caught every poll.
    for (bool squeeze : {false, true}) {
        wr_test::TestHost host;
        wr_test::DOMEnv env(host);
        wr::Runtime& runtime = env.runtime();
        runtime.context()->setGlobal("squeezeMemory", runtime.context()->newFunction(squeezeMemory, "squeezeMemory", 0), false);
        wr_test::stopAfter(runtime);
        std::string script = std::string("var n = 0; ") + (squeeze ? "squeezeMemory(); " : "") +
                             "for (let i = 0; i < 100000; i++) { try { for (;;) {} } catch (e) { n++ } }";
        CHECK(run(runtime, script.c_str()) == Outcome::Aborted);
        CHECK(runtime.stopReason() == wr::StopReason::Cpu);
        CHECK_EQ(globalInt(runtime, "n"), 0);
    }
}

WR_TEST(testAScriptsOwnThrowNullIsCatchable) {
    // QuickJS throws bare null when it cannot build its out-of-memory error, but the allocator's latch is what says a
    // widget ran out of memory: a script's own null stays an ordinary exception, caught or reported.
    wr_test::TestHost host;
    wr_test::DOMEnv env(host);
    CHECK(run(env.runtime(), "try { throw null } catch (e) { globalThis.caught = e === null }") == Outcome::Completed);
    CHECK(env.ctx()->toBoolean(global(env.ctx(), "caught")));
    CHECK(run(env.runtime(), "throw null") == Outcome::Reported);
    CHECK(host.hasLog(wr::LogLevel::Error, "Uncaught null"));
    CHECK(env.runtime().stopReason() == wr::StopReason::None);
}

WR_QUICKJS_ONLY(testNativeOutOfMemoryCannotBeCaught) {
    wr_test::TestHost host;
    wr_test::DOMEnv env(host);
    env.runtime().context()->setGlobal("throwBadAlloc", env.runtime().context()->newFunction(throwBadAlloc, "throwBadAlloc", 0), false);
    CHECK(aborts(env.runtime(), "try { throwBadAlloc() } catch (e) { globalThis.caught = true }"));
    CHECK(env.runtime().stopReason() == wr::StopReason::Memory);
    CHECK(env.ctx()->isUndefined(global(env.ctx(), "caught")));
}

WR_QUICKJS_ONLY(testAStopThatAPromiseSwallowedStillAborts) {
    // A Promise executor that the CPU slice stops: the stop propagates (quickjs-ng change 8), so nothing after the
    // constructor runs. stackTraceLimit 0: otherwise the backtrace's allocation re-arms the poll and stops it by
    // accident.
    const char* executor = "Error.stackTraceLimit = 0; new Promise(() => { for (;;) {} }); globalThis.after = true";
    // Promise.try still turns the stop into a rejection (VENDOR.md entry 8 leaves it), and a module's evaluation
    // always does: the runtime's check of its latch after the call is what stops those.
    const char* tried = "Error.stackTraceLimit = 0; Promise.try(() => { for (;;) {} })";
    {
        wr_test::TestHost host;
        wr_test::DOMEnv env(host);
        limitWork(env);
        CHECK(run(env.runtime(), executor) == Outcome::Aborted);
        CHECK(env.runtime().stopReason() == wr::StopReason::Cpu);
        CHECK(env.ctx()->isUndefined(global(env.ctx(), "after")));
    }
    {
        wr_test::TestHost host;
        wr_test::DOMEnv env(host);
        limitWork(env);
        CHECK(run(env.runtime(), tried) == Outcome::Aborted);
        CHECK(env.runtime().stopReason() == wr::StopReason::Cpu);
        CHECK_EQ(env.runtime().scriptDepth(), 0);
    }
    {
        wr_test::TestHost host;
        wr_test::DOMEnv env(host);
        limitWork(env);
        CHECK(run(env.runtime(), "for (;;) {}", true) == Outcome::Aborted);
        CHECK(env.runtime().stopReason() == wr::StopReason::Cpu);
    }
    {
        wr_test::TestHost host;
        wr_test::DOMEnv env(host);
        wr::Cx* ctx = env.ctx();
        wr::Value viaExecutor = evalValue(ctx, (std::string("(() => { ") + executor + " })").c_str());
        limitWork(env);
        CHECK(call(ctx, viaExecutor) == Outcome::Aborted);
        CHECK(env.runtime().stopReason() == wr::StopReason::Cpu);
        CHECK(ctx->isUndefined(global(ctx, "after")));
    }
    {
        wr_test::TestHost host;
        wr_test::DOMEnv env(host);
        wr::Cx* ctx = env.ctx();
        wr::Value viaTry = evalValue(ctx, (std::string("(() => { ") + tried + " })").c_str());
        limitWork(env);
        CHECK(call(ctx, viaTry) == Outcome::Aborted);
        CHECK(env.runtime().stopReason() == wr::StopReason::Cpu);
        CHECK_EQ(env.runtime().scriptDepth(), 0);
    }
    {
        // evaluateToString too: a call that latched throws Aborted (HostEnv::eval answers "ABORTED").
        wr_test::TestHost host;
        wr_test::DOMEnv env(host);
        limitWork(env);
        CHECK(evaluate(env.runtime(), tried) == Outcome::Aborted);
        CHECK(env.runtime().stopReason() == wr::StopReason::Cpu);
        CHECK_EQ(env.runtime().scriptDepth(), 0);
    }
}

WR_TEST(testAStoppedRuntimeEvaluatesNothing) {
    // evaluateToString on a latched runtime does not evaluate: it answers what a stop inside a script reads back as.
    wr_test::TestHost host;
    wr_test::DOMEnv env(host);
    env.runtime().stop(wr::StopReason::Internal);
    bool threw = false;
    CHECK(env.runtime().evaluateToString("globalThis.ran = true", "<test>", &threw) == "InternalError: interrupted");
    CHECK(threw);
    CHECK(env.ctx()->isUndefined(global(env.ctx(), "ran")));
}

WR_TEST(testAHostFailureAtTheScriptBoundaryStops) {
    // A C++ failure on the host's side of a call into JS (the report, the cleanup hook) stops the widget as one inside a
    // binding does, and leaves as Aborted: bad_alloc is Memory, anything else Internal. A Thrown is classified by its
    // pending exception (PF5): a catchable one is Internal (the engine's out of memory, Memory, is the backend's test).
    struct Case {
        Failure failure;
        bool inReport;
        wr::StopReason expected;
    };
    const Case cases[] = {
        {Failure::BadAlloc, true, wr::StopReason::Memory},
        {Failure::Other, true, wr::StopReason::Internal},
        {Failure::ThrownTypeError, true, wr::StopReason::Internal},
        {Failure::BadAlloc, false, wr::StopReason::Memory},
        {Failure::Other, false, wr::StopReason::Internal},
    };
    for (const Case& c : cases) {
        wr_test::TestHost host;
        wr_test::DOMEnv env(host);
        auto extension = std::make_unique<RecordingExtension>();
        (c.inReport ? extension->failInReport : extension->failInCleanup) = c.failure;
        env.runtime().setExtension(wr::ExtensionSlot::Host, std::move(extension));
        CHECK(run(env.runtime(), c.inReport ? "throw 1" : "1") == Outcome::Aborted);
        CHECK(env.runtime().stopReason() == c.expected);
        CHECK_EQ(env.runtime().scriptDepth(), 0);
    }
    {
        // The cleanup hook after a call (leaveScript).
        wr_test::TestHost host;
        wr_test::DOMEnv env(host);
        wr::Value f = evalValue(env.ctx(), "(() => 1)");
        auto extension = std::make_unique<RecordingExtension>();
        extension->failInCleanup = Failure::BadAlloc;
        env.runtime().setExtension(wr::ExtensionSlot::Host, std::move(extension));
        CHECK(call(env.ctx(), f) == Outcome::Aborted);
        CHECK(env.runtime().stopReason() == wr::StopReason::Memory);
        CHECK_EQ(env.runtime().scriptDepth(), 0);
    }
}

WR_TEST(testAStoppedRuntimeCallsNothing) {
    wr_test::TestHost host;
    wr_test::DOMEnv env(host);
    wr::Cx* ctx = env.ctx();
    wr::Value f = evalValue(ctx, "(() => { globalThis.called = true })");
    env.runtime().stop(wr::StopReason::Internal);
    env.runtime().stop(wr::StopReason::Cpu);
    CHECK(env.runtime().stopReason() == wr::StopReason::Internal);
    bool aborted = false;
    try {
        wr::callFunction(ctx, f, ctx->undefined(), {});
    } catch (const wr::Aborted&) {
        aborted = true;
    }
    CHECK(aborted);
    CHECK(ctx->isUndefined(global(ctx, "called")));
}

namespace {

/// Whether Runtime::throwIfFatal(ctx, exception) threw Aborted.
bool fatal(wr::Cx* ctx, const wr::Local& exception) {
    try {
        wr::Runtime::from(ctx).throwIfFatal(ctx, exception);
    } catch (const wr::Aborted&) {
        return true;
    }
    return false;
}

} // namespace

// The engine's own fatal errors (its out of memory, an uncatchable error with work left) are the backend's test:
// Tests/QuickJS/RuntimeHookQuickJSTests.cpp.
WR_TEST(testThrowIfFatalLatchesOnlyWhatCannotBeCaught) {
    {
        // A catchable exception is the caller's to report: nothing latches.
        wr_test::TestHost host;
        wr_test::DOMEnv env(host);
        wr::Value error = evalValue(env.ctx(), "new TypeError('t')");
        CHECK(!fatal(env.ctx(), error));
        CHECK(env.runtime().stopReason() == wr::StopReason::None);
    }
    {
        // Once stopped, every exception is fatal, and the first reason stays. (The error is made first: evalValue
        // evaluates directly, which a stopped runtime's interrupt refuses at its first poll.)
        wr_test::TestHost host;
        wr_test::DOMEnv env(host);
        wr::Value error = evalValue(env.ctx(), "new TypeError('t')");
        env.runtime().stop(wr::StopReason::Cpu);
        CHECK(fatal(env.ctx(), error));
        CHECK(env.runtime().stopReason() == wr::StopReason::Cpu);
    }
}

WR_TEST(testEvaluateToStringPassesAStopInTheCleanupOn) {
    wr_test::TestHost host;
    wr_test::DOMEnv env(host);
    auto extension = std::make_unique<RecordingExtension>();
    RecordingExtension* recorder = extension.get();
    env.runtime().setExtension(wr::ExtensionSlot::Host, std::move(extension));
    bool threw = false;
    // A script's own exception is still a string.
    CHECK(env.runtime().evaluateToString("throw new Error('e')", "<test>", &threw) == "Error: e" && threw);
    recorder->abortInCleanup = true;
    bool aborted = false;
    try {
        env.runtime().evaluateToString("1", "<test>", &threw);
    } catch (const wr::Aborted&) {
        aborted = true;
    }
    CHECK(aborted);
    CHECK_EQ(env.runtime().scriptDepth(), 0);
}

WR_QUICKJS_ONLY(testDateAndRandomComeFromTheHost) {
    wr_test::TestHost host;
    host.now = 250;
    wr_test::DOMEnv env(host);
    CHECK_JS_EQ(env, "Date.now()", "1767225600250");
    CHECK_JS_EQ(env, "new Date().getTime()", "1767225600250");
    std::string first = env.eval("[Math.random(), Math.random(), Math.random()].join()");

    wr_test::TestHost sameHost;
    wr_test::DOMEnv same(sameHost);
    CHECK(same.eval("[Math.random(), Math.random(), Math.random()].join()") == first);

    wr::Runtime::Options options;
    options.interfaces = &wr::idl::kTable;
    options.host = &host;
    options.randomSeed = 2;
    std::unique_ptr<wr::Runtime> other = wr::Runtime::create(options);
    bool threw = false;
    CHECK(other->evaluateToString("[Math.random(), Math.random(), Math.random()].join()", "<test>", &threw) != first);
}
