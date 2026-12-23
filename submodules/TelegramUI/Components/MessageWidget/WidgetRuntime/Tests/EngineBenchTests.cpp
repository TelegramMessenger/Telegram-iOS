// The engines side by side (spec D12's numbers): the same scripts on QuickJS and JSC in one process, each the median
// thread CPU of 5 runs in a fresh HostEnv, with the ratio JSC / QuickJS. Pure JS, the global object's reads (JSC's is a
// class-callback object), the DOM's bindings and the strings that cross them, and a context's own cost. Manual, run
// optimized and by hand:
//   ./build-input/bazel-9.2.0-darwin-arm64 test -c opt
//   //submodules/TelegramUI/Components/MessageWidget/WidgetRuntime:WidgetRuntimeEngineBenchTests --test_output=all
// Times depend on the machine and its load; it fails only when the engines answer a script differently.
#include <pthread.h>

#include <algorithm>
#include <cstdio>
#include <string>
#include <vector>

#include "Tests/HostHarness.h"
#include "Tests/JSHarness.h"
#include "Tests/wr_test.h"

namespace {

struct Bench {
    const char* name;
    const char* setup;
    const char* timed;
};

const Bench kBenches[] = {
    {"JS: a numeric loop (3M)", "",
     "(() => { let s = 0; for (let i = 0; i < 3e6; i++) s = (s + i * 7) % 1000003; return s; })()"},
    {"JS: 200k objects made and sorted", "",
     "(() => { const a = []; for (let i = 0; i < 2e5; i++) a.push({ i, s: 'k' + (i % 100) });"
     " a.sort((x, y) => x.s < y.s ? -1 : x.s > y.s ? 1 : x.i - y.i); return a[1000].i; })()"},
    {"JS: 100k strings joined", "",
     "(() => { const parts = []; for (let i = 0; i < 1e5; i++) parts.push('item ' + i); return parts.join(',').length; })()"},
    {"global reads (1M)", "globalThis.g = 3;", "(() => { let s = 0; for (let i = 0; i < 1e6; i++) s += g; return s; })()"},
    {"local reads (1M), for the above", "", "(() => { const g = 3; let s = 0; for (let i = 0; i < 1e6; i++) s += g; return s; })()"},
    {"DOM: 20k elements made and appended", "",
     "(() => { const root = document.createElement('div'); for (let i = 0; i < 2e4; i++) root.appendChild(document.createElement('span'));"
     " return root.childNodes.length; })()"},
    {"DOM: id set and read (100k)", "globalThis.el = document.createElement('div');",
     "(() => { let n = 0; for (let i = 0; i < 1e5; i++) { el.id = 'x' + i; n += el.id.length; } return n; })()"},
    {"DOM: style.width set (50k)", "globalThis.el = document.createElement('div');",
     "(() => { for (let i = 0; i < 5e4; i++) el.style.width = (i % 300) + 'px'; return el.style.width; })()"},
    {"DOM: 1 KB textContent set and read (20k)", "globalThis.el = document.createElement('div'); globalThis.kb = 'x'.repeat(1024);",
     "(() => { let n = 0; for (let i = 0; i < 2e4; i++) { el.textContent = kb + i; n += el.textContent.length; } return n; })()"},
    {"DOM: querySelectorAll over 2000 nodes (200)",
     "for (let i = 0; i < 2000; i++) { const d = document.createElement('div'); d.className = 'c' + (i % 10); document.body.append(d); }",
     "(() => { let n = 0; for (let i = 0; i < 200; i++) n += document.querySelectorAll('.c' + (i % 10)).length; return n; })()"},
    {"events: 20k dispatched to a listener",
     "globalThis.el = document.createElement('div'); globalThis.hits = 0; el.addEventListener('x', () => { hits++; });",
     "(() => { for (let i = 0; i < 2e4; i++) el.dispatchEvent(new Event('x')); return hits; })()"},
};

double median(std::vector<double> v) {
    std::sort(v.begin(), v.end());
    return v[v.size() / 2];
}

/// The median CPU ms of `bench` on `kind`, and what it answered.
std::pair<double, std::string> run(wr::EngineKind kind, const Bench& bench) {
    wr_test::ScopedEngine engine(kind);
    std::vector<double> times;
    std::string answer;
    for (int i = 0; i < 5; i++) {
        wr_test::HostEnv env;
        env.eval(bench.setup);
        const double start = wr_test::threadCpuMs();
        answer = env.eval(bench.timed);
        times.push_back(wr_test::threadCpuMs() - start);
    }
    return {median(times), answer};
}

double contextMs(wr::EngineKind kind) {
    wr_test::ScopedEngine engine(kind);
    std::vector<double> times;
    for (int i = 0; i < 30; i++) {
        const double start = wr_test::threadCpuMs();
        wr_test::HostEnv env;
        times.push_back(wr_test::threadCpuMs() - start);
    }
    return median(times);
}

} // namespace

WR_TEST(testEnginesSideBySide) {
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
    wr_test::ScopedLimits compat(wr::Limits::compat());
    wr::CpuLimits roomy;
    roomy.cpuLimitMs = 60000;
    roomy.cpuQuotaMs = 60000;
    roomy.mainThreadQuotaMs = 60000;
    wr_test::ScopedCpuLimits limits(roomy);
    wr_test::ScopedThreadClock clock;
    {
        wr_test::ScopedEngine jsc(wr::EngineKind::JSC);
        wr_test::HostEnv probe;
        CHECK(probe.ctx()->kind() == wr::EngineKind::JSC);
    }
    std::printf("\n%-46s %12s %12s %8s\n", "", "QuickJS ms", "JSC ms", "JSC/QJS");
    const double quickjsContext = contextMs(wr::EngineKind::QuickJS), jscContext = contextMs(wr::EngineKind::JSC);
    std::printf("%-46s %12.3f %12.3f %8.2f\n", "a HostEnv (context, DOM, Window)", quickjsContext, jscContext, jscContext / quickjsContext);
    for (const Bench& bench : kBenches) {
        const auto [quickjsMs, quickjsAnswer] = run(wr::EngineKind::QuickJS, bench);
        const auto [jscMs, jscAnswer] = run(wr::EngineKind::JSC, bench);
        std::printf("%-46s %12.3f %12.3f %8.2f\n", bench.name, quickjsMs, jscMs, jscMs / quickjsMs);
        if (quickjsAnswer != jscAnswer) {
            std::printf("  answers differ: %s / %s\n", quickjsAnswer.c_str(), jscAnswer.c_str());
        }
        CHECK_EQ(quickjsAnswer, jscAnswer);
    }
}

/// How long a builtin that does not poll holds the thread past the slice (spec: native code is not interruptible, by the
/// user's call): a generic join of 2^27 holes in one step of the product's 500 ms slice, on the thread's real clock.
WR_TEST(testANativeRunawaysReach) {
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
    wr_test::ScopedCpuLimits limits(wr::CpuLimits{});
    wr_test::ScopedThreadClock clock;
    std::printf("\n%-10s %14s %10s\n", "", "CPU ms held", "stop");
    for (const wr::EngineKind kind : {wr::EngineKind::QuickJS, wr::EngineKind::JSC}) {
        wr_test::ScopedEngine engine(kind);
        wr_test::HostEnv env;
        const double start = wr_test::threadCpuMs();
        env.eval("Array.prototype.join.call({ length: 2 ** 27 }, '').length");
        const double held = wr_test::threadCpuMs() - start;
        const bool stopped = env.runtime().stopReason() == wr::StopReason::Cpu;
        std::printf("%-10s %14.1f %10s\n", kind == wr::EngineKind::JSC ? "JSC" : "QuickJS", held, stopped ? "cpu" : "none");
    }
}
