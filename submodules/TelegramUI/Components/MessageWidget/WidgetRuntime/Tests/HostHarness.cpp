#include "Tests/HostHarness.h"

#include <algorithm>
#include <optional>

#include "Generated/Bindings.h"
#include "Sources/DOM/DOM.h"
#include "Sources/Host/Globals.h"

namespace wr_test {

void TestHost::log(wr::LogLevel level, std::string_view text) {
    logs.emplace_back(level, std::string(text));
}

void TestHost::diagnostic(std::string_view kind, std::string_view detail) {
    diagnostics.emplace_back(std::string(kind), std::string(detail));
}

bool TestHost::hasLog(wr::LogLevel level, std::string_view text) const {
    for (const auto& [l, line] : logs) {
        if (l == level && line.find(text) != std::string::npos) {
            return true;
        }
    }
    return false;
}

namespace {

wr::Local runGC(wr::Cx* ctx, const wr::Local&, std::span<const wr::Local>, int) {
    ctx->collectGarbage();
    return ctx->undefined();
}

} // namespace

void HostEnv::install(uint64_t randomSeed) {
    wr::Runtime::Options options;
    options.limits = testLimits();
    options.cpu = testCpuLimits();
    options.clock = testRuntimeClock();
    options.interfaces = &wr::idl::kTable;
    options.host = &m_host;
    options.randomSeed = randomSeed;
    options.glue = testGlue();
    options.engine = testEngine();
    m_runtime = wr::Runtime::create(options);
    wr::Cx* ctx = m_runtime->context();
    // The host's clock and seed, as QuickJS reads them: JSC's own in production (spec D5), pinned for tests.
    ctx->pinHostClock();
    ctx->setRandomSeed(randomSeed);
    // installDOM first: the element factory reads the DOM state's interned names, and installHost reads the document.
    wr::installDOM(ctx, wr::Document::createHTML(ctx));
    wr::installHost(ctx);
    ctx->setGlobal("gc", ctx->newFunction(runGC, "gc", 0), false);
}

HostEnv::HostEnv(std::string_view html, uint64_t randomSeed) {
    this->install(randomSeed);
    wr::parseDocumentInto(this->ctx(), wr::globalDocument(this->ctx()), html);
}

HostEnv::HostEnv(BootTag, std::string_view html, std::string url, uint64_t randomSeed, wr::ParseLimits limits) {
    this->install(randomSeed);
    m_bootOutcome = wr::boot(this->ctx(), wr::BootOptions{html, std::move(url), limits});
}

HostEnv::HostEnv(InstallOnly, uint64_t randomSeed) {
    this->install(randomSeed);
}

std::unique_ptr<HostEnv> HostEnv::booted(const wr::BootOptions& options, uint64_t randomSeed,
                                         const std::function<void(HostEnv&)>& beforeBoot) {
    // The constructor is private, so not std::make_unique.
    std::unique_ptr<HostEnv> env(new HostEnv(InstallOnly{}, randomSeed));
    if (beforeBoot) {
        beforeBoot(*env);
    }
    env->m_bootOutcome = wr::boot(env->ctx(), options);
    return env;
}

HostEnv::~HostEnv() = default;

std::string HostEnv::eval(std::string_view code) {
    if (m_runtime->stopReason() != wr::StopReason::None) {
        return "STOPPED";
    }
    wr::EventLoop::of(this->ctx()).advanceTime(m_host.now);
    // A script of its own, as a task is: it starts an operations batch (limit.batch) and runs in a slice.
    m_runtime->startBatch();
    EvalSlice slice(*m_runtime);
    bool threw = false;
    std::string out;
    try {
        out = m_runtime->evaluateToString(code, "<test>", &threw);
    } catch (const wr::Aborted&) {
        // A stop inside the script, or in the checkpoint after it, comes back from evaluateToString as Aborted.
        return "ABORTED";
    }
    // evaluateToString throws Aborted for every stop it sees; a latch it did not see would still not read as success.
    if (m_runtime->stopReason() != wr::StopReason::None) {
        return "ABORTED";
    }
    return threw ? "THROW " + out : out;
}

wr::StepResult HostEnv::step() {
    return wr::EventLoop::of(this->ctx()).runNextTask(m_host.now);
}

int HostEnv::drain(int maxSteps) {
    int ran = 0;
    while (ran < maxSteps && this->step() == wr::StepResult::Ran) {
        ran++;
    }
    return ran;
}

void HostEnv::advance(double ms) {
    double target = m_host.now + ms;
    this->drain();
    wr::EventLoop& loop = wr::EventLoop::of(this->ctx());
    for (;;) {
        if (m_runtime->stopReason() != wr::StopReason::None) {
            return;
        }
        std::optional<double> next = loop.nextTimerDeadline();
        if (!next || *next > target) {
            break;
        }
        m_host.now = std::max(m_host.now, *next);
        this->drain();
    }
    m_host.now = target;
    this->drain();
}

void HostEnv::frame(double ms) {
    this->advance(ms);
    wr::EventLoop::of(this->ctx()).runAnimationFrame(m_host.now);
    this->drain();
}

namespace {

wr::Local burnNative(wr::Cx* ctx, const wr::Local&, std::span<const wr::Local> args, int) {
    const double ms = args.empty() ? 0 : ctx->toNumber(args[0]);
    testClock().advance(ms);
    return ctx->undefined();
}

wr::Local renderNative(wr::Cx* ctx, const wr::Local&, std::span<const wr::Local> args, int) {
    const double ms = args.empty() ? 0 : ctx->toNumber(args[0]);
    wr::Runtime::RenderScope scope(wr::Runtime::from(ctx), false);
    testClock().advance(ms);
    return ctx->undefined();
}

wr::Local queryNative(wr::Cx* ctx, const wr::Local&, std::span<const wr::Local> args, int) {
    const double ms = args.empty() ? 0 : ctx->toNumber(args[0]);
    wr::Runtime::RenderScope scope(wr::Runtime::from(ctx), true);
    testClock().advance(ms);
    return ctx->undefined();
}

/// elapse(ms): the host's clock moves `ms` (a task that took that long on the wall), the CPU clock not.
wr::Local elapseNative(wr::Cx* ctx, const wr::Local&, std::span<const wr::Local> args, int) {
    const double ms = args.empty() ? 0 : ctx->toNumber(args[0]);
    static_cast<TestHost&>(wr::Runtime::from(ctx).host()).now += ms;
    return ctx->undefined();
}

/// renderAround(ms, fn, script): a render scope of `ms` before and after a call of `fn` inside it, made in a ScriptScope
/// when `script`, as our renderer calls script.
wr::Local renderAroundNative(wr::Cx* ctx, const wr::Local&, std::span<const wr::Local> args, int) {
    const double ms = ctx->toNumber(args[0]);
    const bool script = ctx->toBoolean(args[2]);
    wr::Runtime::RenderScope scope(wr::Runtime::from(ctx), false);
    testClock().advance(ms);
    {
        std::optional<wr::Runtime::ScriptScope> scriptScope;
        if (script) {
            scriptScope.emplace(wr::Runtime::from(ctx));
        }
        // What the call throws propagates (Thrown) as the native's own exception.
        ctx->call(args[1], ctx->undefined(), {});
    }
    testClock().advance(ms);
    return ctx->undefined();
}

} // namespace

void installClockNatives(HostEnv& env) {
    env.ctx()->setGlobal("burn", env.ctx()->newFunction(burnNative, "burn", 1), false);
    env.ctx()->setGlobal("render", env.ctx()->newFunction(renderNative, "render", 1), false);
    env.ctx()->setGlobal("query", env.ctx()->newFunction(queryNative, "query", 1), false);
    env.ctx()->setGlobal("renderAround", env.ctx()->newFunction(renderAroundNative, "renderAround", 3), false);
    env.ctx()->setGlobal("elapse", env.ctx()->newFunction(elapseNative, "elapse", 1), false);
}

std::string echoIntl(std::string_view request) {
    const std::string kind = std::string(request.substr(9, request.find('"', 9) - 9));  // {"kind":"…"
    const std::string text(request);
    if (kind.size() > 5 && kind.compare(kind.size() - 5, 5, "Parts") == 0) {
        std::string quoted;
        for (char c : text) {
            quoted += (c == '"' || c == '\\') ? std::string("\\") + c : std::string(1, c);
        }
        return "[{\"type\":\"literal\",\"value\":\"" + quoted + "\"}]";
    }
    if (kind.size() > 7 && kind.compare(kind.size() - 7, 7, "Options") == 0) {
        return "{\"request\":" + text + "}";
    }
    return text;
}

} // namespace wr_test
