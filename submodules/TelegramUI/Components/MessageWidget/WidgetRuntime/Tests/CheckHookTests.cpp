// The engine's hooks (Sources/Engine/Hooks.h, M1 plan Task 8): the runtime answers its engine's periodic check once per
// poll, so a fake clock steps exactly as it did with QuickJS's interrupt handler in the runtime; a stop latches once.
#include "Generated/Bindings.h"
#include "Sources/Runtime/Runtime.h"
#include "Tests/JSHarness.h"
#include "Tests/wr_test.h"

#include <type_traits>

#include "Sources/Engine/Hooks.h"

static_assert(std::is_base_of_v<wr::EngineHooks, wr::Runtime>, "the runtime answers its engine's hooks");

namespace {

/// The engine polls a 200 ms slice of a runaway takes on the 1 ms fake clock.
int pollsToStopARunaway() {
    wr_test::ScopedCpuLimits limits(wr::CpuLimits{});
    wr_test::ScopedFakeClock clock(1.0);
    wr_test::JSEnv env(wr::idl::kTable);
    int polls = 0;
    wr::CpuClock counting = env.runtime().cpuClock();
    auto inner = counting.pace;
    counting.pace = [&polls, inner](wr::CpuClock::Pace pace) {
        if (pace == wr::CpuClock::Pace::Interrupt) {
            polls++;
        }
        if (inner) {
            inner(pace);
        }
    };
    env.runtime().setCpuClock(counting);
    wr_test::stopAfter(env.runtime(), 200);
    CHECK_EQ(env.eval("for (;;) {}"), std::string("ABORTED"));
    CHECK(env.runtime().stopReason() == wr::StopReason::Cpu);
    return polls;
}

} // namespace

WR_QUICKJS_ONLY(testTheCheckRunsOncePerEnginePoll) {
    // 201 with QuickJS's interrupt handler in the runtime (measured before the move, 2026-11-17): the 200 ms slice ends
    // at the first check past it.
    CHECK_EQ(pollsToStopARunaway(), 201);
}

WR_TEST(testAStopLatchesOnce) {
    wr_test::JSEnv env(wr::idl::kTable);
    env.runtime().stop(wr::StopReason::Memory);
    env.runtime().stop(wr::StopReason::Cpu);
    CHECK(env.runtime().stopReason() == wr::StopReason::Memory);
    // Nothing runs on a stopped runtime, and the engine is stopped too: a script reads back the uncatchable error.
    CHECK_EQ(env.eval("globalThis.ran = 1"), std::string("THROW InternalError: interrupted"));
    CHECK(env.runtime().stopReason() == wr::StopReason::Memory);
}
