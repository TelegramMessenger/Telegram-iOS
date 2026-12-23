// What a backend asks the runtime (docs/superpowers/specs/2026-11-16-message-widgets-replaceable-js-engine-design.md,
// §7), and what it is made with. The backend calls the hooks from inside the engine: none may throw, and
// memoryLimitHit runs inside the engine's allocator, so it allocates nothing.
#pragma once

#include <cstddef>
#include <cstdint>

namespace wr {

struct InterfaceTable;
class Cx;
class Local;

class EngineHooks {
public:
    virtual ~EngineHooks() = default;
    /// The engine's periodic check (QuickJS's interrupt handler), once per poll: true stops the running script. A stop
    /// the check latches makes every later poll answer true too.
    virtual bool check() noexcept = 0;
    /// An allocation was refused at the memory limit.
    virtual void memoryLimitHit() noexcept = 0;
    /// The wall clock Date reads, in milliseconds since the epoch.
    virtual double wallClockMs() noexcept = 0;
    /// A module specifier was refused: there is no module loader, so every import is.
    virtual void moduleRefused() noexcept = 0;
    /// ECMAScript's HostPromiseRejectionTracker: `promise` was rejected with no handler (`isHandled` false, "reject"),
    /// or got its first handler after such a rejection (true, "handle"). Runs no script.
    virtual void promiseRejection(Cx* ctx, const Local& promise, const Local& reason, bool isHandled) noexcept = 0;
    /// A native job the engine ran itself (JSC runs its microtasks as an outermost entry returns) threw `exception`: the
    /// runtime reports it as its checkpoint reports a failed job (runOneJob's false), which runs script (error
    /// listeners). False when nothing reports it (no event loop): the backend keeps it for runOneJob.
    virtual bool jobFailed(Cx* ctx, const Local& exception) noexcept = 0;
};

struct EngineOptions {
    /// The engine's memory limit; an allocation refused there stops the widget (Memory).
    size_t memoryLimitBytes;
    size_t maxStackBytes;
    /// Math.random's seed: the same seed gives the same sequence.
    uint64_t randomSeed;
    const InterfaceTable* interfaces;
    Glue glue = Glue::Engine;
};

} // namespace wr
