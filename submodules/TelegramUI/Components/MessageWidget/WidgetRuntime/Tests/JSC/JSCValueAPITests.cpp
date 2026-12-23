// The JSC backend's own cases (M2 Task 2): what only JSC's ownership model can get wrong. Edges are no roots (D13): a
// payload's object edges are entries of its owner's Map, so a collection must keep what only an edge reaches and free
// what nothing reaches; an edge its constructor set is adopted at attach; and the DOM's bytes reach JSC's collector
// (D15), so garbage DOM is freed before the account's limit is. ValueAPITests and EngineWithoutDOMTests run in this
// binary too, on JSC (WR_TEST_ENGINE=jsc).
#include <cstdio>
#include <string>

#include "Sources/Engine/JSC/JSCCx.h"
#include "Sources/Runtime/Runtime.h"
#include "Tests/DOMHarness.h"
#include "Tests/HostHarness.h"
#include "Tests/JSHarness.h"
#include "Tests/wr_test.h"

WR_TEST(testTheContextIsJSCsWithTheValueAPIGlue) {
    wr_test::DOMEnv env;
    CHECK(env.ctx()->kind() == wr::EngineKind::JSC);
    CHECK(env.ctx()->glue() == wr::Glue::ValueAPI);
    CHECK_EQ(env.eval("typeof document.createElement"), std::string("function"));
}

WR_TEST(testEdgesSurviveACollection) {
    wr_test::DOMEnv env;
    // A tree only its root's edges reach, a listener only its target's edge reaches, an expando its object keeps.
    CHECK_EQ(env.eval("globalThis.root = document.createElement('div');"
                      "for (let i = 0; i < 200; i++) {"
                      "  const child = root.appendChild(document.createElement('i'));"
                      "  child.dataset.n = String(i);"
                      "  child.addEventListener('ping', () => { globalThis.pings = (globalThis.pings || 0) + 1 });"
                      "  child.expando = { n: i };"
                      "}"
                      "for (let i = 0; i < 2000; i++) document.createElement('b').appendChild(document.createElement('u'));"
                      "'made'"),
             std::string("made"));
    env.ctx()->collectGarbage();
    CHECK_EQ(env.eval("let sum = 0, expandos = 0;"
                      "for (const c of root.children) { sum += Number(c.dataset.n); expandos += c.expando.n; c.dispatchEvent(new Event('ping')) }"
                      "[root.children.length, sum, expandos, globalThis.pings].join()"),
             std::string("200,19900,19900,200"));
}

WR_TEST(testConstructorEdgesRegisteredAtAttach) {
    wr_test::HostEnv env;
    // A CustomEvent's detail is an edge its payload's constructor sets, before the event's object exists.
    CHECK_EQ(env.eval("globalThis.ev = new CustomEvent('x', { detail: { big: 'payload' } });"
                      "globalThis.weak = new WeakRef(new CustomEvent('y', { detail: { gone: true } }).detail); 'made'"),
             std::string("made"));
    env.ctx()->collectGarbage();
    // Kept while its event lives; freed with its event (its edge is no root).
    CHECK_EQ(env.eval("[ev.detail.big, typeof weak.deref()].join()"), std::string("payload,undefined"));
}

WR_TEST(testExternalBytesStopNoFalseMemoryStop) {
    wr_test::DOMEnv env;
    env.runtime().setMemoryLimitForTesting(size_t(8) << 20);
    // 50 MB of garbage text nodes of 32 KiB each, the profile's text-value cap, under an 8 MiB account (M0 answer 9).
    CHECK_EQ(env.eval("const s = 'x'.repeat(32768);"
                      "for (let i = 0; i < 1600; i++) document.createTextNode(s + i);"
                      "'done'"),
             std::string("done"));
    CHECK(env.runtime().stopReason() == wr::StopReason::None);
    CHECK(env.runtime().memoryUsedForTesting() < (size_t(8) << 20));
}

WR_TEST(testAnObjectsClassStringIsItsInterfaces) {
    // JSC answers a callback object's @@toStringTag with its class's name, before its prototype's: each interface has a
    // class named after it (JSCCx::processClass).
    wr_test::HostEnv env;
    CHECK_EQ(env.eval("const div = document.createElement('div');"
                      "[div, document.childNodes, div.dataset, globalThis, new URLSearchParams('a=1').entries(), document.createElement, div[Symbol.toStringTag]]"
                      ".map(o => typeof o === 'string' ? o : Object.prototype.toString.call(o)).join()"),
             std::string("[object HTMLDivElement],[object NodeList],[object DOMStringMap],[object Window],[object URLSearchParams Iterator],"
                         "[object Function],HTMLDivElement"));
}

WR_TEST(testADeepTreeCollectsInOnePass) {
    // An owner's edges are a Map in a private field of its object, traced with it: a chain of 5000 nested elements is
    // one pass of the collector. Through a WeakMap of Maps (an ephemeron per owner) each level cost a pass over the
    // whole table: 35 ms a collection at 1000 levels, 1.3 s at 10000 (Task 4's probe).
    wr_test::ScopedLimits compat(wr::Limits::compat());
    wr_test::DOMEnv env;
    CHECK_EQ(env.eval("globalThis.top = document.createElement('div'); let n = top;"
                      "for (let i = 0; i < 5000; i++) n = n.appendChild(document.createElement('div')); n.id = 'deepest'; 'built'"),
             std::string("built"));
    env.ctx()->collectGarbage();
    const double start = wr_test::threadCpuMs();
    env.ctx()->collectGarbage();
    const double ms = wr_test::threadCpuMs() - start;
    if (ms >= 20) {
        std::printf("  a collection took %.1f ms\n", ms);
    }
    CHECK(ms < 20);
    CHECK_EQ(env.eval("let d = 0; for (let m = top; m.firstChild; m = m.firstChild) d++; d + ' ' + top.querySelector('#deepest').id"),
             std::string("5000 deepest"));
}

WR_TEST(testAJSCContextThatCannotBeMadeFails) {
    // The engine is the server's or Debug Settings' to choose (the user): a context JSC cannot make (its realm script
    // refused by an older JSC, say) is a runtime that cannot be made, a widget that fails to start, never QuickJS's.
    wr::JSCCx::failNextCreateForTesting = true;
    bool threw = false;
    try {
        wr_test::DOMEnv env;
    } catch (const std::exception&) {
        threw = true;
    }
    CHECK(threw);
    CHECK(!wr::JSCCx::failNextCreateForTesting);
    wr_test::DOMEnv next;
    CHECK(next.ctx()->kind() == wr::EngineKind::JSC);
}
