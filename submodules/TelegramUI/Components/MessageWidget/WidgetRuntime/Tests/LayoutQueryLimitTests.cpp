// widget-sandbox v0.6.0's layout-query limit (cpu-budget.ts `queryLimitHit`): at most 128 layout queries answered in one
// task, and their time at most 1000 ms (the hang guard); past either the widget stops. A query counts as upstream's shim
// counts its round trips (sandbox/host.ts `query`, layout.ts): an answer is cached until the next flush that sent
// operations, by its question (the element and `box`, `rect`, `rects`, `cs` with its pseudo-element or one custom
// property, an SVG method with its arguments, a point), so a repeated question is free; `box` answers survive a flush
// whose operations were all inline-style properties of the box-neutral list; `getAnimations` is never cached; an element
// outside the document asks nothing.
#include <string>

#include "Sources/Runtime/Runtime.h"
#include "Tests/HostHarness.h"
#include "Tests/RenderHarness.h"

using wr_test::RenderEnv;

namespace {

/// 200 elements #e0…#e199 under #box, and a helper that runs `body` in one timer task.
const char* const kPage = "<!doctype html><html><head></head><body><div id=box></div><script>"
                          "window.box = document.getElementById('box');"
                          "for (let i = 0; i < 200; i++) { const e = document.createElement('div'); e.id = 'e' + i; e.textContent = 'x';"
                          " box.appendChild(e); }"
                          "window.els = [...box.children];</script></body></html>";

void inATask(RenderEnv& env, const std::string& body) {
    env.env().eval("setTimeout(() => { " + body + " }); 1");
    env.env().drain();
}

bool stoppedForQueries(RenderEnv& env, const std::string& prefix) {
    const std::string& detail = env.env().runtime().stopDetail();
    const bool stopped = env.env().runtime().stopReason() == wr::StopReason::LayoutQuery && detail.rfind(prefix, 0) == 0;
    if (!stopped) {
        std::printf("    stopped %d: \"%s\"\n", int(env.env().runtime().stopReason()), detail.c_str());
    }
    return stopped;
}

bool running(RenderEnv& env) {
    if (env.env().runtime().stopReason() != wr::StopReason::None) {
        std::printf("    stopped: \"%s\"\n", env.env().runtime().stopDetail().c_str());
        return false;
    }
    return true;
}

const std::string kCountReason = "Layout query limit exceeded: more than 128 layout queries in one timer task (";

} // namespace

/// 128 elements' offsetWidth in one task run; the 129th stops the widget with upstream's reason. (The answers outlive
/// the task, as the shim's cache does: a later task asking the same 128 again, with no change between, counts nothing.)
WR_TEST(testThe129thQueryStops) {
    {
        RenderEnv env(kPage);
        inATask(env, "for (let i = 0; i < 128; i++) els[i].offsetWidth;");
        CHECK(running(env));
        inATask(env, "for (let i = 0; i < 128; i++) els[i].offsetWidth;");
        CHECK(running(env));
    }
    RenderEnv env(kPage);
    inATask(env, "for (let i = 0; i < 129; i++) els[i].offsetWidth;");
    CHECK(stoppedForQueries(env, kCountReason));
}

/// A repeated question is free: 10,000 reads of one element's box (offsetWidth, clientHeight, scrollTop share it) and of
/// its rectangle are two queries.
WR_TEST(testRepeatedQueriesAreFree) {
    RenderEnv env(kPage);
    inATask(env, "const e = els[0]; for (let i = 0; i < 10000; i++) { e.offsetWidth; e.clientHeight; e.scrollTop;"
                 " e.getBoundingClientRect(); getComputedStyle(e).color; getComputedStyle(e).width; }");
    CHECK(running(env));
}

/// A change in between makes the next question count again: 129 rounds of a width write and offsetWidth stop. A write of
/// a box-neutral inline property (transform) keeps the box answer: 200 rounds of it with offsetWidth run, while 129
/// rounds of it with getBoundingClientRect, whose answer it does change, stop.
WR_TEST(testAChangeMakesTheNextQueryCount) {
    {
        RenderEnv env(kPage);
        inATask(env, "const e = els[0]; for (let i = 0; i < 129; i++) { e.style.width = i + 'px'; e.offsetWidth; }");
        CHECK(stoppedForQueries(env, kCountReason));
    }
    {
        RenderEnv env(kPage);
        inATask(env, "const e = els[0]; for (let i = 0; i < 200; i++) { e.style.transform = 'translateX(' + i + 'px)'; e.offsetWidth; }");
        CHECK(running(env));
    }
    {
        RenderEnv env(kPage);
        inATask(env, "const e = els[0]; for (let i = 0; i < 129; i++) { e.style.transform = 'translateX(' + i + 'px)';"
                     " e.getBoundingClientRect(); }");
        CHECK(stoppedForQueries(env, kCountReason));
    }
}

/// Each task counts afresh: 100 queries in each of three timer tasks run.
WR_TEST(testTheCountIsPerTask) {
    RenderEnv env(kPage);
    for (int t = 0; t < 3; t++) {
        inATask(env, "for (let i = 0; i < 100; i++) { els[i].style.height = '" + std::to_string(t + 1) + "px'; els[i].offsetHeight; }");
        CHECK(running(env));
    }
}

/// An element outside the document asks the renderer nothing, as upstream's elQuery answers it without a round trip.
WR_TEST(testADetachedElementAsksNothing) {
    RenderEnv env(kPage);
    inATask(env, "for (let i = 0; i < 500; i++) { const d = document.createElement('div'); d.offsetWidth; d.getBoundingClientRect(); }");
    CHECK(running(env));
}

/// getAnimations is never cached (upstream's `query({q: 'anims'}, false)`): 129 calls on one element stop.
WR_TEST(testGetAnimationsAlwaysCounts) {
    RenderEnv env(kPage);
    inATask(env, "for (let i = 0; i < 128; i++) els[0].getAnimations();");
    CHECK(running(env));
    inATask(env, "for (let i = 0; i < 129; i++) els[0].getAnimations();");
    CHECK(stoppedForQueries(env, kCountReason));
}

/// The hang guard: queries whose flushes take 30 ms each (the fake clock) pass 1000 ms at the 34th, which stops the
/// widget with upstream's other reason, well before the count.
WR_TEST(testQueriesPastTheTimeGuardStop) {
    wr_test::ScopedFakeClock clock(0.0);
    clock->renderStepMs = 30.0;
    RenderEnv env(kPage);
    inATask(env, "for (let i = 0; i < 60; i++) { els[i].style.width = i + 'px'; els[i].offsetHeight; }");
    CHECK(stoppedForQueries(env, "Layout query limit exceeded: host queries blocked the renderer for more than 1000 ms in one timer task ("));
}

/// innerWidth and innerHeight are the host's numbers upstream, not queries: 1,000 of them after changes count nothing.
WR_TEST(testTheViewportIsNoQuery) {
    RenderEnv env(kPage);
    inATask(env, "for (let i = 0; i < 1000; i++) { els[0].style.height = (i % 9) + 'px'; innerWidth; innerHeight; }");
    CHECK(running(env));
}

/// The final review's M7: the cached questions live outside the widget's heap, so they are bounded: distinct points asked
/// in many tasks with no operation between them keep at most Runtime::kMaxQueryAnswers.
WR_TEST(testTheCachedAnswersAreBounded) {
    RenderEnv env(kPage);
    for (int t = 0; t < 60; t++) {
        inATask(env, "for (let i = 0; i < 120; i++) document.elementFromPoint(" + std::to_string(t) + " + i / 1000, 5);");
        CHECK(running(env));
    }
    CHECK(env.env().runtime().queryAnswersForTesting() <= wr::Runtime::kMaxQueryAnswers);
}
