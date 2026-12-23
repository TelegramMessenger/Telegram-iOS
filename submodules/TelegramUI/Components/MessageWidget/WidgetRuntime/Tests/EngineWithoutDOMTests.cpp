// G4 (docs/superpowers/specs/2026-11-16-message-widgets-replaceable-js-engine-design.md §4): the engine layer, the
// event loop, its timers and jobs, and the stops work in a runtime made without the DOM's interfaces (no document, no
// window). Every case reaches the engine through Cx.
#include <string>

#include "Sources/Engine/Interfaces.h"
#include "Sources/Host/EventLoop.h"
#include "Sources/Host/Timers.h"
#include "Sources/Runtime/Runtime.h"
#include "Sources/Support/Callbacks.h"
#include "Tests/HostHarness.h"
#include "Tests/JSHarness.h"
#include "Tests/wr_test.h"

namespace {

const wr::InterfaceTable kNoInterfaces{nullptr, 0, nullptr, 0, nullptr};

wr::Local script(wr::Cx* cx, const char* source) {
    return cx->evaluate(source, "t.js", wr::ScriptKind::Classic);
}

} // namespace

WR_QUICKJS_ONLY(scriptsTimersAndStopsWithoutTheDOM) {
    wr_test::ScopedCpuLimits limits(wr::CpuLimits{});
    wr_test::ScopedFakeClock clock(1.0);
    wr_test::TestHost host;
    wr_test::JSEnv env(kNoInterfaces, &host);
    wr::Cx* cx = env.ctx();
    wr::EventLoop& loop = wr::installEventLoop(cx);

    // A script, with no DOM in its realm.
    CHECK_EQ(env.eval("[typeof document, typeof Node, 6 * 7].join()"), std::string("undefined,undefined,42"));

    // A timer's callback, run by the loop at its deadline.
    loop.timers().start(cx, wr::Callback(script(cx, "(() => { globalThis.fired = (globalThis.fired || 0) + 1 })")), 5, {}, false);
    CHECK(loop.runNextTask(host.now) == wr::StepResult::Idle);
    host.now += 5;
    CHECK(loop.runNextTask(host.now) == wr::StepResult::Ran);
    CHECK_EQ(env.eval("globalThis.fired"), std::string("1"));

    // A promise settled at the microtask checkpoint.
    CHECK_EQ(env.eval("Promise.resolve().then(() => { globalThis.settled = true }); globalThis.settled"), std::string("undefined"));
    loop.performMicrotaskCheckpoint(cx);
    CHECK_EQ(env.eval("globalThis.settled"), std::string("true"));

    // A runaway timer stopped at its slice.
    loop.timers().start(cx, wr::Callback(script(cx, "(() => { for (;;) {} })")), 0, {}, false);
    CHECK(loop.runNextTask(host.now) == wr::StepResult::Stopped);
    CHECK(env.runtime().stopReason() == wr::StopReason::Cpu);
}
