// Stops, checks, jobs and rejections on JSC (spec §7). JSC's public API can neither interrupt script nor report
// unhandled rejections, so the runtime's check runs only where script reaches the backend: a binding call, a native
// job, an entry returning to host code (JSCCx::checkIfDue, at most every 5 ms of the thread's CPU). A stop refuses every binding
// and entry from then on; script can catch a refused binding's error, but nothing it does has an effect, and it ends
// when it returns. Script that calls no binding and never returns is never stopped (Tests/JSC/Expectations.md).
#include <cstdio>
#include <string>
#include <thread>

#include "Sources/DOM/DOM.h"
#include "Sources/Events/Events.h"
#include "Sources/Runtime/Runtime.h"
#include "Tests/DOMHarness.h"
#include "Tests/HostHarness.h"
#include "Tests/JSHarness.h"
#include "Tests/wr_test.h"

// The bounds are on the thread's CPU clock (wr_test::threadCpuMs), which the slice counts: tests running beside these
// stretch wall time, not CPU time.
using wr_test::threadCpuMs;

namespace {

/// A native that spends 1 ms of the thread's CPU (HostEnv pins Date to the host's clock, so no script loop can time it).
void installSpin(wr::Cx* cx) {
    cx->setGlobal("spin", cx->newFunction([](wr::Cx* ctx, const wr::Local&, std::span<const wr::Local>, int) -> wr::Local {
                      const double until = threadCpuMs() + 1;
                      while (threadCpuMs() < until) {
                      }
                      return ctx->undefined();
                  }, "spin", 0, 0),
                  false);
}

} // namespace

WR_TEST(testALoopThatCallsABindingStopsAtItsSlice) {
    wr_test::ScopedCpuLimits limits(wr::CpuLimits{});
    wr_test::ScopedThreadClock clock;
    wr_test::HostEnv env;
    env.runtime().beginSlice("timer", 500);
    const double start = threadCpuMs();
    CHECK_EQ(env.eval("try { for (;;) document.body } finally { globalThis.finallyRan = true }"), std::string("ABORTED"));
    const double elapsed = threadCpuMs() - start;
    CHECK(env.runtime().stopReason() == wr::StopReason::Cpu);
    CHECK(elapsed >= 450 && elapsed <= 600);
    CHECK_EQ(env.runtime().stopDetail(), std::string("CPU limit exceeded: more than 500 ms of continuous execution (timer)"));
}

WR_TEST(testScriptThatCallsNoBindingRunsUntilItReturns) {
    // Nothing interrupts script on JSC: a loop of pure arithmetic past its slice ends on its own, and the stop latches as
    // the entry returns. A loop like it that never ended would hold its thread for good.
    wr_test::ScopedCpuLimits limits(wr::CpuLimits{});
    wr_test::ScopedThreadClock clock;
    wr_test::HostEnv env;
    // How many iterations run in 100 ms of this thread's CPU here, warm.
    CHECK_EQ(env.eval("globalThis.burn = (n) => { let x = 0; for (let i = 0; i < n; i++) x = (x + i) | 0; return x }; burn(1e6); 'ok'"),
             std::string("ok"));
    double n = 1e7;
    for (int i = 0; i < 8; i++) {
        const double before = threadCpuMs();
        env.eval("burn(" + std::to_string(int64_t(n)) + "), 'ok'");
        const double spent = threadCpuMs() - before;
        if (spent >= 50) {
            n = n * 100 / spent;
            break;
        }
        n *= 4;
    }
    env.runtime().beginSlice("event", 500);
    const double start = threadCpuMs();
    // About 800 ms of CPU, then a write that only a widget still running makes.
    CHECK_EQ(env.eval("burn(" + std::to_string(int64_t(n * 8)) + "); globalThis.ranToTheEnd = true; 'returned'"), std::string("ABORTED"));
    const double elapsed = threadCpuMs() - start;
    CHECK(env.runtime().stopReason() == wr::StopReason::Cpu);
    if (elapsed < 600) {
        std::printf("  the loop ran %.0f ms of CPU\n", elapsed);
    }
    CHECK(elapsed >= 600);
}

WR_TEST(testAMicrotaskChainThatCallsABindingStops) {
    wr_test::ScopedCpuLimits limits(wr::CpuLimits{});
    wr_test::ScopedThreadClock clock;
    wr_test::HostEnv env;
    env.runtime().beginSlice("event", 500);
    const double start = threadCpuMs();
    env.eval("(function spin() { document.body; Promise.resolve().then(spin) })(); 'queued'");
    CHECK(env.runtime().stopReason() == wr::StopReason::Cpu);
    CHECK(threadCpuMs() - start <= 600);
}

WR_TEST(testARunawayListenerDispatchedByTheHostStops) {
    wr_test::ScopedCpuLimits limits(wr::CpuLimits{});
    wr_test::ScopedThreadClock clock;
    wr_test::DOMEnv env;
    CHECK_EQ(env.eval("globalThis.target = document.createElement('div');"
                      "target.addEventListener('x', () => { for (;;) target.id }); 'ok'"),
             std::string("ok"));
    env.runtime().beginSlice("event", 500);
    const double start = threadCpuMs();
    CHECK_EQ(env.eval("target.dispatchEvent(new Event('x')); 'returned'"), std::string("ABORTED"));
    CHECK(env.runtime().stopReason() == wr::StopReason::Cpu);
    CHECK(threadCpuMs() - start <= 600);
}

WR_TEST(testAStopIsCatchableButEveryLaterBindingAndEntryIsRefused) {
    wr_test::HostEnv env;
    wr::Cx* cx = env.ctx();
    // A native that latches a stop, called inside a try whose catch and finally reach for the DOM.
    cx->setGlobal("latch", cx->newFunction([](wr::Cx* ctx, const wr::Local&, std::span<const wr::Local>, int) -> wr::Local {
                      wr::Runtime::from(ctx).stop(wr::StopReason::Internal);
                      throw wr::Aborted{};
                  }, "latch", 0, 0),
                  false);
    CHECK_EQ(env.eval("const root = document.createElement('div'); root.id = 'root'; document.body.append(root); 'ok'"), std::string("ok"));
    CHECK_EQ(env.eval("let caught = 0;"
                      "try { latch() } catch (e) { caught++; root.append('caught') } finally { root.append('finally') }"
                      "for (let i = 0; i < 100; i++) { try { root.append('looped') } catch (e) { caught++ } }"
                      "root.append('after')"),
             std::string("ABORTED"));
    CHECK(env.runtime().stopReason() == wr::StopReason::Internal);
    // No later entry runs, and nothing the script reached after the latch changed the DOM.
    bool refused = false;
    try {
        cx->evaluate("globalThis.ranAgain = true", "t.js", wr::ScriptKind::Classic);
    } catch (const wr::Thrown&) {
        refused = true;
        CHECK(cx->exceptionKind(cx->takeException()) == wr::ExceptionKind::Uncatchable);
    }
    CHECK(refused);
    wr::Element* root = wr::DOMState::of(cx).document().getElementById(cx, wr::String::fromUTF8(cx, "root"));
    CHECK(root && root->childCount() == 0);
}

WR_TEST(testNativeJobsIgnoreATamperedThen) {
    wr_test::HostEnv env;
    // A widget that replaces Promise.prototype.then, its constructor and @@species before a native job is queued.
    CHECK_EQ(env.eval("globalThis.log = [];"
                      "Promise.prototype.then = function () { log.push('tampered then'); return this };"
                      "Object.defineProperty(Promise.prototype, 'constructor', { get() { log.push('tampered constructor'); return Promise } });"
                      "Object.defineProperty(Promise, Symbol.species, { get() { log.push('tampered species'); return Promise } });"
                      "queueMicrotask(() => log.push('job ran')); 'queued'"),
             std::string("queued"));
    CHECK_EQ(env.eval("log.join()"), std::string("job ran"));
}

WR_TEST(testUnhandledRejectionsAreNotReported) {
    // JSC's public API has no rejection tracker: unhandledrejection never fires, and nothing is reported.
    wr_test::HostEnv env;
    CHECK_EQ(env.eval("globalThis.seen = [];"
                      "addEventListener('unhandledrejection', (e) => seen.push(String(e.reason)));"
                      "Promise.reject('one'); (async () => { throw 'two' })(); 'rejected'"),
             std::string("rejected"));
    env.drain();
    env.eval("1");
    env.drain();
    CHECK_EQ(env.eval("seen.length"), std::string("0"));
}

WR_TEST(testManyShortEntriesStopAtTheSlice) {
    // An event the host dispatches to 2000 listeners of 1 ms each: no one listener nears the slice, so the checks as the
    // listeners' bindings run and as each returns must add up to the stop.
    wr_test::ScopedCpuLimits limits(wr::CpuLimits{});
    wr_test::ScopedThreadClock clock;
    wr_test::HostEnv env;
    wr::Cx* cx = env.ctx();
    installSpin(cx);
    CHECK_EQ(env.eval("globalThis.ran = 0;"
                      "for (let i = 0; i < 2000; i++) document.addEventListener('burn', () => { ran++; spin(); });"
                      "'listening'"),
             std::string("listening"));
    env.runtime().beginSlice("event", 500);
    const double start = threadCpuMs();
    try {
        wr::fireEvent(cx, wr::DOMState::of(cx).document(), wr::Atom::fromUTF8(cx, "burn").id());
    } catch (const wr::Aborted&) {
    }
    CHECK(env.runtime().stopReason() == wr::StopReason::Cpu);
    CHECK(threadCpuMs() - start <= 700);
    // The listeners ran one by one up to the slice: hundreds, then the stop; a plain read of the global runs no script.
    const double ran = cx->toNumber(cx->get(cx->globalObject(), "ran"));
    CHECK(ran > 100 && ran < 2000);
}

WR_TEST(testAnEdgeSetAfterTheStopSurvivesACollection) {
    wr_test::HostEnv env;
    wr::Cx* cx = env.ctx();
    CHECK_EQ(env.eval("const holder = document.createElement('div'); holder.id = 'holder'; document.body.append(holder); 'ok'"), std::string("ok"));
    wr::Runtime::from(cx).stop(wr::StopReason::Internal);
    // The host still builds after the stop (a teardown, a report): an edge set now is no Map entry.
    wr::Document& document = wr::DOMState::of(cx).document();
    wr::Element* holder = document.getElementById(cx, wr::String::fromUTF8(cx, "holder"));
    CHECK(holder != nullptr);
    {
        wr::Ref<wr::Element> child = document.createElement(cx, wr::String::fromUTF8(cx, "span"), wr::String());
        holder->appendChild(cx, child.get());
    }
    cx->collectGarbage();
    CHECK(holder->childCount() == 1);
    CHECK(holder->firstChildNode() != nullptr && holder->firstChildNode()->isElement());
    holder->firstChildNode()->remove(cx);
    cx->collectGarbage();
    CHECK(holder->childCount() == 0);
}

WR_TEST(testThePlatformBrandRefusesTheBackendsOwnObjects) {
    wr_test::HostEnv env;
    CHECK_EQ(env.eval("const div = document.createElement('div');"
                      "const tries = [() => div.appendChild(div.appendChild), () => div.appendChild(new URLSearchParams('a=1').entries()),"
                      " () => div.appendChild(Node), () => div.appendChild(globalThis), () => div.appendChild(document.createElement('i').dataset)];"
                      "tries.map(t => { try { t(); return 'no error' } catch (e) { return e.constructor.name } }).join()"),
             std::string("TypeError,TypeError,TypeError,TypeError,TypeError"));
}

WR_TEST(testTheImageFactoryIsItsInterfacesPrototype) {
    wr_test::HostEnv env;
    CHECK_EQ(env.eval("const img = new Image(2, 3);"
                      "[img instanceof HTMLImageElement, img instanceof Image, Image.prototype === HTMLImageElement.prototype,"
                      " HTMLImageElement.prototype.constructor === HTMLImageElement, img.width, Image.name, Image.length,"
                      " Object.hasOwn(Image, 'prototype')].join()"),
             std::string("true,true,true,true,2,Image,0,true"));
}

WR_TEST(testAnEmptyBufferIsNoDetachedOne) {
    wr_test::HostEnv env;
    CHECK_EQ(env.eval("const d = new ArrayBuffer(8); d.transfer();"
                      "[new TextDecoder().decode(new ArrayBuffer(0)), new TextDecoder().decode(new Uint8Array(0)), new Blob([new ArrayBuffer(0)]).size,"
                      " structuredClone(new ArrayBuffer(0)).byteLength, (() => { try { new TextDecoder().decode(d); return 'decoded' } catch (e) { return e.name } })()].join('|')"),
             std::string("||0|0|decoded"));
}

WR_TEST(testAWidgetMovedToAnotherThreadStillStopsAtTheSlice) {
    // The pool runs a widget's tasks on either of its threads. The backend paces its checks on the thread's CPU, as the
    // slice is counted: a reading taken on a busier thread must not hold the checks off on this one.
    wr_test::ScopedCpuLimits limits(wr::CpuLimits{});
    wr_test::ScopedThreadClock clock;
    wr_test::HostEnv env;
    wr::Cx* cx = env.ctx();
    installSpin(cx);
    CHECK_EQ(env.eval("globalThis.ran = 0;"
                      "for (let i = 0; i < 2000; i++) document.addEventListener('burn', () => { ran++; spin(); });"
                      "'listening'"),
             std::string("listening"));
    // This thread has spent a second of CPU, and the backend has checked.
    for (const double until = threadCpuMs() + 1000; threadCpuMs() < until;) {
    }
    CHECK_EQ(env.eval("'read'"), std::string("read"));
    bool stopped = false;
    double spent = 0;
    std::thread other([&] {
        cx->enterThread();
        env.runtime().beginSlice("event", 500);
        const double start = threadCpuMs();
        try {
            wr::fireEvent(cx, wr::DOMState::of(cx).document(), wr::Atom::fromUTF8(cx, "burn").id());
        } catch (const wr::Aborted&) {
        }
        spent = threadCpuMs() - start;
        stopped = env.runtime().stopReason() == wr::StopReason::Cpu;
    });
    other.join();
    cx->enterThread();
    if (spent > 700) {
        std::printf("  the stop came after %.0f ms of the new thread's CPU\n", spent);
    }
    CHECK(stopped);
    CHECK(spent <= 700);
}

WR_TEST(testTheHostStillDefinesAfterTheStop) {
    // The backend's own helpers are script too (Object.defineProperty, the realm's), and the host still builds after a
    // stop (a teardown, a report): they run to their end.
    wr_test::HostEnv env;
    wr::Cx* cx = env.ctx();
    wr::Runtime::from(cx).stop(wr::StopReason::Internal);
    int failed = 0;
    for (int i = 0; i < 2000; i++) {
        try {
            const wr::Local object = cx->newObject();
            cx->defineData(object, "x", cx->number(i), wr::PropertyFlags::Writable | wr::PropertyFlags::Configurable);
            failed += cx->toNumber(cx->get(object, "x")) != i;
        } catch (...) {
            failed++;
        }
    }
    if (failed) {
        std::printf("  %d of 2000 definitions failed after the stop\n", failed);
    }
    CHECK_EQ(failed, 0);
}
