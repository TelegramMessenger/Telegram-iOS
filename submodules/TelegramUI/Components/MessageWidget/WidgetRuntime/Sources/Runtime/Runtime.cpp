#include "Sources/Runtime/Runtime.h"

#include <algorithm>
#include <cstdio>
#include <cstring>
#include <optional>
#include <stdexcept>

#include "Sources/Engine/Engines.h"
#include "Sources/Support/Callbacks.h"
#include "twidget/cpu_budget.h"

namespace wr {

void noteCreated(Cx* ctx) {
    Runtime::from(ctx).noteObjectCreated();
}

namespace {

/// The host of a runtime made without one: its clocks read zero, it logs nothing, it refuses every script source, and it has
/// no locale data.
class RefusingHost final : public Host {
public:
    double monotonicNow() override { return 0; }
    double wallClockNow() override { return 0; }
    void log(LogLevel, std::string_view) override {}
    void diagnostic(std::string_view, std::string_view) override {}
};

RefusingHost g_refusingHost;

} // namespace

void RuntimeExtension::reportException(Cx* ctx, Value exception) {
    Runtime::from(ctx).logUncaughtException(ctx, std::move(exception));
}

NativeFrame::NativeFrame(Cx* ctx) : m_ctx(ctx) {
    Runtime::from(ctx).m_nativeDepth++;
}

NativeFrame::~NativeFrame() {
    if (!m_left) {
        Runtime::from(m_ctx).m_nativeDepth--;
    }
}

void NativeFrame::leave() {
    Runtime& runtime = Runtime::from(m_ctx);
    m_left = true;
    if (--runtime.m_nativeDepth > 0 || !runtime.m_nativeExitWork) {
        return;
    }
    runtime.m_nativeExitWork = false;
    if (runtime.stopReason() != StopReason::None) {
        return;
    }
    if (RuntimeExtension* host = runtime.extension(ExtensionSlot::Host)) {
        host->afterOutermostNative(m_ctx);
    }
}

Runtime::Runtime(const Options& options)
    : m_table(options.interfaces), m_host(options.host ? options.host : &g_refusingHost), m_limits(options.limits) {
    m_cpu = options.cpu;
    m_clock = options.clock;
}

std::unique_ptr<Runtime> Runtime::create(const Options& options) {
    if (!options.interfaces) {
        throw std::invalid_argument("Runtime needs an interface table");
    }
    std::unique_ptr<Runtime> r(new Runtime(options));
    const InterfaceTable& table = *r->m_table;
    for (uint16_t i = 0; i < table.count; i++) {
        if (table.interfaces[i].isGlobal) {
            r->m_globalInterface = i;
        }
    }
    EngineOptions engine{options.memoryLimitBytes, options.maxStackBytes, options.randomSeed, options.interfaces, options.glue};
    r->m_cx = createContext(options.engine, *r, engine, *r);
    auto atoms = std::make_unique<AtomTable>(r->m_cx->heap().memory());
    r->m_atoms = atoms.get();
    r->m_cx->attachAtomTable(std::move(atoms));
    return r;
}

void Runtime::setMemoryLimitForTesting(size_t bytes) {
    m_cx->setMemoryLimit(bytes);
}

Runtime::~Runtime() {
    if (m_cx) {
        // The host layer's state may refer to the DOM's, never the other way round; both go before the engine, and the
        // engine's built-ins (which neither refers to) after them.
        m_extensions[size_t(ExtensionSlot::Host)].reset();
        // The loop's queued tasks may hold references into the DOM: it goes before it.
        m_extensions[size_t(ExtensionSlot::EventLoop)].reset();
        m_extensions[size_t(ExtensionSlot::DOM)].reset();
        m_extensions[size_t(ExtensionSlot::EngineBuiltins)].reset();
        // The engine destroys the name table after its last finalizer (attachAtomTable).
        m_tableAtoms.clear();
        m_cx.reset();
    }
}


AtomId Runtime::tableAtom(uint16_t id) {
    // One slot per name, each interned the first time it is asked for: a widget pays for the names it touches, and a
    // refusal at the memory limit leaves only that slot empty, to be made again on the next ask.
    if (m_tableAtoms.empty()) {
        m_tableAtoms.resize(m_table->reflectedCount);
    }
    Atom& slot = m_tableAtoms[id];
    if (slot.id() == kNullAtom) {
        slot = Atom::fromUTF8(m_cx.get(), m_table->reflectedNames[id]);
    }
    return slot.id();
}

bool Runtime::implementsInterface(int index, uint16_t iface) const {
    for (int i = index; i >= 0; i = m_table->interfaces[i].parent) {
        if (i == iface) {
            return true;
        }
    }
    return false;
}


std::string Runtime::evaluateToString(std::string_view code, const char* filename, bool* threw) {
    // A call into JS like the others (Ruling 6): the test's script starts at native depth 0.
    ScriptBoundary boundary(*this);
    if (m_stopReason != StopReason::None) {
        // A latched runtime evaluates nothing. It answers the text an uncatchable error that latched nothing converts
        // to below; a stop inside the script throws Aborted instead.
        *threw = true;
        return "InternalError: interrupted";
    }
    Cx* ctx = m_cx.get();
    Local result;
    m_scriptDepth++;
    try {
        result = ctx->evaluate(code, filename, ScriptKind::Classic);
        *threw = false;
    } catch (const Thrown&) {
        *threw = true;
    }
    m_scriptDepth--;
    if (*threw) {
        result = ctx->takeException();
    }
    if (m_stopReason != StopReason::None) {
        // The call latched the runtime: Aborted, as from every call into JS. Checked before converting, which would
        // run script on a stopped runtime.
        throw Aborted{};
    }
    std::string out;
    try {
        out = ctx->toString(result).utf8();
    } catch (const Thrown&) {
        ctx->takeException();
        out = "<unprintable>";
    }
    result = Local();
    // The conversion runs a toString, whose polls can stop the widget too.
    this->throwIfStopped();
    // An Aborted from the cleanup hook (the checkpoint stopped the widget) propagates: HostEnv::eval reads it.
    this->runCleanupIfOutermost(ctx);
    return out;
}


namespace {

/// The wall-clock backstop: max(10 x slice, 5 s) (upstream's kWallBackstopFactor, kWallBackstopMinMs).
constexpr double kWallBackstopFactor = 10;
constexpr double kWallBackstopMinMs = 5000;

std::string wholeMs(double ms) {
    return std::to_string(static_cast<long long>(ms));
}

} // namespace

bool Runtime::check() noexcept {
    Runtime* runtime = this;
    if (runtime->m_stopReason != StopReason::None) {
        return true;
    }
    // Inside our renderer the time is not the widget's, and the deadlines move by it only when the scope ends: no slice
    // check there. Script reaches a poll there only through a path no ScriptScope covers; the wall-clock backstop,
    // counted from the scope's start, still ends it (the final review's C1).
    if (runtime->m_sliceActive && runtime->m_renderDepth > 0) {
        if (runtime->m_clock.pace) {
            runtime->m_clock.pace(CpuClock::Pace::Interrupt);
        }
        if (runtime->m_clock.wallMs() - runtime->m_renderWallStart > std::max(kWallBackstopFactor * runtime->m_sliceMs, kWallBackstopMinMs)) {
            runtime->stopForCpu();
            return true;
        }
        return false;
    }
    if (runtime->m_sliceActive) {
        if (runtime->m_clock.pace) {
            runtime->m_clock.pace(CpuClock::Pace::Interrupt);
        }
        // Both clocks at every call, as upstream's interrupt handler reads them (quickjs_context.cpp).
        if (!runtime->queryLimitHit().empty()) {
            runtime->stopForLayoutQueries();
            return true;
        }
        if (runtime->m_clock.cpuMs() > runtime->m_cpuDeadline || runtime->m_clock.wallMs() > runtime->m_wallDeadline) {
            runtime->stopForCpu();
            return true;
        }
    }
    return false;
}

void Runtime::beginSlice(std::string_view kind, double sliceMs, std::string_view where) {
    m_sliceActive = true;
    m_sliceKind = std::string(kind);
    m_sliceWhere = std::string(where.empty() ? kind : where);
    m_sliceMs = sliceMs;
    m_renderMs = 0;
    m_queryMs = 0;
    m_taskQueries = 0;
    m_sliceCpuStart = m_clock.cpuMs();
    m_cpuDeadline = m_sliceCpuStart + sliceMs;
    m_wallDeadline = m_clock.wallMs() + std::max(kWallBackstopFactor * sliceMs, kWallBackstopMinMs);
}

Runtime::SliceUsage Runtime::endSlice() {
    SliceUsage usage;
    if (!m_sliceActive) {
        return usage;
    }
    m_sliceActive = false;
    usage.renderMs = m_renderMs;
    usage.queryMs = m_queryMs;
    usage.jsMs = std::max(0.0, m_clock.cpuMs() - m_sliceCpuStart - m_renderMs);
    return usage;
}

std::string_view Runtime::queryLimitHit() const {
    return m_sliceActive ? twidget::CpuBudget::queryLimitHit(int(std::min<uint64_t>(m_taskQueries, INT32_MAX)), m_queryMs)
                         : std::string_view();
}

void Runtime::countQuery(const QueryKey& key) {
    if (m_totalOps != m_queryOpsMark) {
        if (m_opsBoxNeutral) {
            std::erase_if(m_queryAnswers, [](const QueryKey& answered) { return answered.kind != QueryKind::Box; });
        } else {
            m_queryAnswers.clear();
        }
        m_queryOpsMark = m_totalOps;
        m_opsBoxNeutral = true;
    }
    if (m_queryAnswers.size() >= kMaxQueryAnswers) {
        // Outside the widget's heap, so bounded: past it the answers are forgotten, and the next questions count again.
        m_queryAnswers.clear();
    }
    if (key.kind == QueryKind::Animations || m_queryAnswers.insert(key).second) {
        m_taskQueries++;
    }
}

void Runtime::stopForPaint(const std::string& reason, std::string_view code) {
    if (m_stopReason != StopReason::None) {
        return;
    }
    try {
        this->host().diagnostic(code, reason);
    } catch (...) {
    }
    this->stopForLimit(reason);
    m_paintStopped = true;
}

void Runtime::stopForLayout(const std::string& reason) {
    if (m_stopReason != StopReason::None) {
        return;
    }
    try {
        this->host().diagnostic("layout-limit", reason);
    } catch (...) {
    }
    this->stopForLimit(reason);
}

void Runtime::stopForLayoutQueries() {
    const std::string_view hit = this->queryLimitHit();
    if (m_stopReason == StopReason::None && !hit.empty()) {
        m_stopDetail = twidget::CpuBudget::queryLimitReason(hit, m_sliceKind) + " (" + m_sliceWhere + ")";
        this->stop(StopReason::LayoutQuery);
    }
}

void Runtime::stopForThrottling(double throttledForMs) {
    if (m_stopReason != StopReason::None) {
        return;
    }
    char text[160];
    snprintf(text, sizeof text, "CPU quota: throttled for %.1f s (%d ms per %d ms, cpuKillAfterMs=%d)", throttledForMs / 1000,
             int(m_cpu.cpuQuotaMs), int(m_cpu.cpuQuotaWindowMs), int(m_cpu.cpuKillAfterMs));
    m_stopDetail = text;
    this->stop(StopReason::Cpu);
}

void Runtime::stopForCpu() {
    if (m_stopReason != StopReason::None) {
        return;
    }
    // Every task gets the whole slice since widget-sandbox v0.6.0 (CpuBudget::decide), so the reason names no quota.
    m_stopDetail = "CPU limit exceeded: more than " + wholeMs(m_sliceMs) + " ms of continuous execution (" + m_sliceWhere + ")";
    this->stop(StopReason::Cpu);
}

void Runtime::foldRenderTime() {
    const double cpuNow = m_clock.cpuMs();
    const double wallNow = m_clock.wallMs();
    const double cpu = std::max(0.0, cpuNow - m_renderCpuStart);
    const double wall = std::max(0.0, wallNow - m_renderWallStart);
    m_renderCpuStart = cpuNow;
    m_renderWallStart = wallNow;
    if (m_sliceActive) {
        m_cpuDeadline += cpu;
        m_wallDeadline += wall;
        m_renderMs += cpu;
        if (m_renderQuery) {
            m_queryMs += cpu;
        }
    }
}

Runtime::RenderScope::RenderScope(Runtime& runtime, bool query) : m_runtime(runtime), m_outermost(runtime.m_renderDepth++ == 0) {
    if (m_outermost) {
        runtime.m_renderQuery = query;
        runtime.m_renderCpuStart = runtime.m_clock.cpuMs();
        runtime.m_renderWallStart = runtime.m_clock.wallMs();
    }
}

Runtime::RenderScope::~RenderScope() {
    m_runtime.m_renderDepth--;
    if (!m_outermost) {
        return;
    }
    if (m_runtime.m_clock.pace) {
        m_runtime.m_clock.pace(CpuClock::Pace::Render);
    }
    m_runtime.foldRenderTime();
}

Runtime::ScriptScope::ScriptScope(Runtime& runtime)
    : m_runtime(runtime), m_renderDepth(runtime.m_renderDepth), m_renderQuery(runtime.m_renderQuery) {
    if (m_renderDepth > 0) {
        runtime.foldRenderTime();
        runtime.m_renderDepth = 0;
    }
}

Runtime::ScriptScope::~ScriptScope() {
    if (m_renderDepth > 0) {
        // A render scope the script opened (a layout query's flush) has ended and booked itself; the one suspended
        // resumes with fresh clocks.
        m_runtime.m_renderDepth = m_renderDepth;
        m_runtime.m_renderQuery = m_renderQuery;
        m_runtime.m_renderCpuStart = m_runtime.m_clock.cpuMs();
        m_runtime.m_renderWallStart = m_runtime.m_clock.wallMs();
    }
}


void Runtime::addOps(uint64_t count, bool boxNeutral) {
    if (m_quietOps) {
        return;
    }
    if (count && !boxNeutral) {
        m_opsBoxNeutral = false;
    }
    m_batchOps += count;
    m_totalOps += count;
    m_maxBatchOps = std::max(m_maxBatchOps, m_batchOps);
    if (m_stopReason == StopReason::None && m_limits.stops && m_limits.opsPerBatch && m_batchOps > m_limits.opsPerBatch) {
        this->stopForLimit("Ops limit exceeded: " + std::to_string(m_batchOps) + " operations in one batch (max " +
                           std::to_string(m_limits.opsPerBatch) + ")");
        throw Aborted{};
    }
}

void Runtime::throwIfStopped() const {
    if (m_stopReason != StopReason::None) {
        throw Aborted{};
    }
}


StopReason Runtime::classifyFatal(Cx* ctx, const Local& exception) const {
    if (m_stopReason != StopReason::None) {
        return m_stopReason;
    }
    switch (ctx->exceptionKind(exception)) {
    case ExceptionKind::Ordinary:
        return StopReason::None;
    case ExceptionKind::OutOfMemory:
        return StopReason::Memory;
    case ExceptionKind::Uncatchable:
        // A CPU or layout-query stop latched its reason at the check already; an uncatchable error without one is ours.
        return StopReason::Internal;
    }
    return StopReason::Internal;
}

void Runtime::throwIfFatal(Cx* ctx, const Local& exception) {
    StopReason reason = this->classifyFatal(ctx, exception);
    if (reason != StopReason::None) {
        this->stop(reason);
        throw Aborted{};
    }
}

void Runtime::abortWithPendingException(Cx* ctx) {
    Local exception = ctx->takeException();
    StopReason reason = this->classifyFatal(ctx, exception);
    // A stop comes here (the interrupt latched its reason), and so does a Thrown that
    // abortForCaughtException caught on a path that may only abort. A catchable exception there is a failure of our
    // own: Internal.
    this->stop(reason == StopReason::None ? StopReason::Internal : reason);
    throw Aborted{};
}

void Runtime::abortForCaughtException(Cx* ctx) {
    try {
        throw;
    } catch (const Aborted&) {
        throw;
    } catch (const Thrown&) {
        this->abortWithPendingException(ctx);
    } catch (const std::bad_alloc&) {
        this->stop(StopReason::Memory);
    } catch (...) {
        this->stop(StopReason::Internal);
    }
    throw Aborted{};
}

void Runtime::runCleanupIfOutermost(Cx* ctx) {
    if (m_scriptDepth != 0 || m_inCleanup || m_stopReason != StopReason::None) {
        return;
    }
    RuntimeExtension* host = this->extension(ExtensionSlot::Host);
    if (!host) {
        return;
    }
    m_inCleanup = true;
    struct Reset {
        bool& flag;
        ~Reset() { flag = false; }
    } reset{m_inCleanup};
    try {
        host->afterOutermostScript(ctx);
    } catch (...) {
        this->abortForCaughtException(ctx);
    }
}

CallResult Runtime::leaveScriptThrew(Cx* ctx) {
    m_scriptDepth--;
    // Owned from here: an Aborted from the fatal check or the cleanup releases it on the way out.
    Value thrown = ctx->takeException();
    this->throwIfFatal(ctx, thrown);
    this->runCleanupIfOutermost(ctx);
    return CallResult{CallStatus::Threw, std::move(thrown)};
}

CallResult Runtime::leaveScriptReturned(Cx* ctx, Value value) {
    m_scriptDepth--;
    // A call can return normally on a runtime it stopped: QuickJS turns some exceptions, the stop's included, into a
    // promise rejection (Promise.try; quickjs-ng change 8 fixed only the executor, VENDOR.md).
    this->throwIfStopped();
    this->runCleanupIfOutermost(ctx);
    return CallResult{CallStatus::Returned, std::move(value)};
}

bool Runtime::runScript(std::string_view source, const char* filename, bool isModule) {
    Cx* ctx = m_cx.get();
    // Ruling 6: the script starts at native depth 0, so its binding calls are outermost again.
    ScriptBoundary boundary(*this);
    this->throwIfStopped();
    m_scriptDepth++;
    Local result;
    bool threw = false;
    try {
        result = ctx->evaluate(source, filename, isModule ? ScriptKind::Module : ScriptKind::Classic);
    } catch (const Thrown&) {
        threw = true;
    } catch (...) {
        m_scriptDepth--;
        this->abortForCaughtException(ctx);
    }
    bool completed = true;
    if (threw) {
        // HTML "run a classic script": the exception is reported while the script is still on the stack (listeners the
        // report runs are nested), and only then cleaned up. A fatal one aborts instead, and so does a C++ failure in
        // the report.
        try {
            Value exception = ctx->takeException();
            this->throwIfFatal(ctx, exception);
            this->reportException(ctx, std::move(exception));
        } catch (...) {
            m_scriptDepth--;
            this->abortForCaughtException(ctx);
        }
        completed = false;
    } else if (isModule && ctx->promiseState(result) == PromiseState::Rejected) {
        // HTML "run a module script": a throw in the module's body rejected its evaluation promise. The promise is
        // handled first (the rejection tracker drops it from its about-to-be-notified list: no allocation, no script),
        // then its reason goes the exception's way: the fatal check, then the report.
        try {
            ctx->markPromiseHandled(result);
            Value reason = ctx->promiseResult(result);
            this->throwIfFatal(ctx, reason);
            this->reportException(ctx, std::move(reason));
        } catch (...) {
            m_scriptDepth--;
            this->abortForCaughtException(ctx);
        }
        completed = false;
    }
    // Otherwise a classic script's completion value, or a module's fulfilled (or still pending) evaluation promise: a
    // pending one that rejects later is an ordinary promise rejection, which Task 9 tracks (unhandledrejection, not
    // HTML's report).
    result = Local();
    m_scriptDepth--;
    // A script can complete on a runtime it stopped: QuickJS turns some exceptions, the stop's included, into a
    // promise rejection (Promise.try, VENDOR.md entry 8; a module's evaluation, in entry 10's list of what it leaves
    // alone).
    this->throwIfStopped();
    this->runCleanupIfOutermost(ctx);
    return completed;
}

void Runtime::reportException(Cx* ctx, Value exception) {
    if (RuntimeExtension* host = this->extension(ExtensionSlot::Host)) {
        host->reportException(ctx, std::move(exception));
    } else {
        this->logUncaughtException(ctx, std::move(exception));
    }
}

void Runtime::logUncaughtException(Cx* ctx, Value exception) {
    Value owned = std::move(exception);
    // ToString can run a script's own toString: at a safe point, counted as script (ConversionScope: no cleanup runs
    // inside it), and a stop it hits still stops the widget. Only the diagnostic's 4,000 bytes are copied out of the engine
    // and converted to UTF-8.
    std::optional<String> text;
    try {
        // A thrown rope: JS_ToString flattens it, a copy of all of it, which QuickJS counts toward the memory limit as
        // it allocates (as it does a rope an object's toString returns, in every conversion).
        ConversionScope conversion(*this);
        text = ctx->toStringPrefix(owned, kMaxDiagnosticBytes + 1);
    } catch (const Thrown&) {
        Local failure = ctx->takeException();
        this->throwIfFatal(ctx, failure);
    }
    if (!text) {
        m_host->log(LogLevel::Error, "Uncaught exception");
        return;
    }
    m_host->log(LogLevel::Error, "Uncaught " + text->utf8Prefix(kMaxDiagnosticBytes, nullptr));
}

} // namespace wr
