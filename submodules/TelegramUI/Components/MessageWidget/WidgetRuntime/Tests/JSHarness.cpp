#include "Tests/JSHarness.h"

#include <cstdlib>
#include <string>

#include "Sources/Support/Errors.h"

namespace wr_test {

namespace {

wr::Limits g_limits = wr::Limits::strict();

wr::Glue initialGlue() {
    const char* name = std::getenv("WR_TEST_GLUE");
    return name && std::string(name) == "valueapi" ? wr::Glue::ValueAPI : wr::Glue::Engine;
}

wr::Glue g_glue = initialGlue();

wr::EngineKind initialEngine() {
    const char* name = std::getenv("WR_TEST_ENGINE");
    return name && std::string(name) == "jsc" ? wr::EngineKind::JSC : wr::EngineKind::QuickJS;
}

wr::EngineKind g_engine = initialEngine();
FakeCpuClock g_clock;
bool g_threadClock = false;

/// The product's slice; both windows lifted (ScopedCpuLimits).
wr::CpuLimits harnessLimits() {
    wr::CpuLimits limits;
    limits.cpuQuotaMs = 1e12;
    limits.mainThreadQuotaMs = 1e12;
    return limits;
}

wr::CpuLimits g_cpuLimits = harnessLimits();

} // namespace

wr::CpuClock FakeCpuClock::clock() {
    return wr::CpuClock{[this] { return cpu; }, [this] { return wall; },
                        [this](wr::CpuClock::Pace pace) {
                            const double ms = pace == wr::CpuClock::Pace::Interrupt ? stepMs : renderStepMs;
                            cpu += ms;
                            wall += ms;
                        }};
}

FakeCpuClock& testClock() {
    return g_clock;
}

ScopedThreadClock::ScopedThreadClock() : m_previous(g_threadClock) {
    g_threadClock = true;
}

ScopedThreadClock::~ScopedThreadClock() {
    g_threadClock = m_previous;
}

wr::CpuClock testRuntimeClock() {
    return g_threadClock ? wr::CpuClock::thread() : g_clock.clock();
}

ScopedFakeClock::ScopedFakeClock(double stepMs) : m_previous(g_clock) {
    g_clock = FakeCpuClock{};
    g_clock.stepMs = stepMs;
}

ScopedFakeClock::~ScopedFakeClock() {
    g_clock = m_previous;
}

ScopedLimits::ScopedLimits(const wr::Limits& limits) : m_previous(g_limits) {
    g_limits = limits;
}

ScopedLimits::~ScopedLimits() {
    g_limits = m_previous;
}

ScopedGlue::ScopedGlue(wr::Glue glue) : m_previous(g_glue) {
    g_glue = glue;
}

ScopedGlue::~ScopedGlue() {
    g_glue = m_previous;
}

wr::Glue testGlue() {
    return g_engine == wr::EngineKind::JSC ? wr::Glue::ValueAPI : g_glue;
}

ScopedEngine::ScopedEngine(wr::EngineKind engine) : m_previous(g_engine) {
    g_engine = engine;
}

ScopedEngine::~ScopedEngine() {
    g_engine = m_previous;
}

wr::EngineKind testEngine() {
    return g_engine;
}

size_t collectorSlack(wr::Cx* ctx) {
    return ctx->kind() == wr::EngineKind::QuickJS ? 0 : 8;
}

// Not instrumented: ASan would move the buffer to a fake stack, off the thread's.
__attribute__((noinline, no_sanitize("address"))) void clobberStack() {
    volatile char buffer[64 * 1024];
    for (size_t i = 0; i < sizeof buffer; i++) {
        buffer[i] = 0;
    }
}

bool countsMatch(wr::Cx* ctx, size_t actual, size_t expected) {
    const size_t slack = collectorSlack(ctx);
    return actual + slack >= expected && actual <= expected + slack;
}

const wr::Limits& testLimits() {
    return g_limits;
}

wr::Limits strictWithoutPaintCount() {
    wr::Limits limits = wr::Limits::strict();
    limits.countsPaint = false;
    return limits;
}

wr::Limits strictWithoutNodeCap() {
    wr::Limits limits = wr::Limits::strict();
    limits.documentNodes = 0;
    return limits;
}

ScopedCpuLimits::ScopedCpuLimits(const wr::CpuLimits& limits) : m_previous(g_cpuLimits) {
    g_cpuLimits = limits;
}

ScopedCpuLimits::~ScopedCpuLimits() {
    g_cpuLimits = m_previous;
}

const wr::CpuLimits& testCpuLimits() {
    return g_cpuLimits;
}

double threadCpuMs() {
    static const wr::CpuClock clock = wr::CpuClock::thread();
    return clock.cpuMs();
}

void stopAfter(wr::Runtime& runtime, double ms) {
    runtime.beginSlice("event", ms);
}

JSEnv::JSEnv(const wr::InterfaceTable& table, wr::Host* host) {
    wr::Runtime::Options options;
    options.limits = g_limits;
    options.cpu = g_cpuLimits;
    options.clock = testRuntimeClock();
    options.interfaces = &table;
    options.host = host;
    options.glue = testGlue();
    options.engine = g_engine;
    m_runtime = wr::Runtime::create(options);
}

JSEnv::~JSEnv() = default;

std::string JSEnv::eval(std::string_view code) {
    m_runtime->startBatch();
    EvalSlice slice(*m_runtime);
    bool threw = false;
    std::string result;
    try {
        result = m_runtime->evaluateToString(code, "<test>", &threw);
    } catch (const wr::Aborted&) {
        // A stop inside the script (HostEnv::eval's answer too).
        return "ABORTED";
    }
    return threw ? "THROW " + result : result;
}

} // namespace wr_test
