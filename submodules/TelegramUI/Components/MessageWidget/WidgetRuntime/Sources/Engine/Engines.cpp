#include "Sources/Engine/Engines.h"

#include <cstdio>
#include <stdexcept>

#include "Sources/Engine/Cx.h"

namespace wr {

bool engineAvailable(EngineKind kind) {
    switch (kind) {
    case EngineKind::QuickJS:
        return true;
    case EngineKind::JSC:
#if defined(WR_ENGINE_JSC)
        return jscAvailable();
#else
        return false;
#endif
    }
    return false;
}

std::unique_ptr<Cx> createContext(EngineKind kind, Runtime& runtime, const EngineOptions& options, EngineHooks& hooks) {
    switch (kind) {
    case EngineKind::QuickJS:
        return createQuickJSContext(runtime, options, hooks);
    case EngineKind::JSC:
        // The engine is the server's or Debug Settings' to choose, never the runtime's: JSC where it cannot run, or a
        // context it cannot make, is a widget that fails to start (Runtime::create throws), not a QuickJS one.
#if defined(WR_ENGINE_JSC)
        if (!jscAvailable()) {
            throw std::runtime_error("JSC is unavailable on this system (a private function its debug build calls is missing)");
        }
        return createJSCContext(runtime, options, hooks);
#else
        throw std::runtime_error("JSC is not in this build (--define=wr_engine_jsc=1)");
#endif
    }
    return nullptr;
}

} // namespace wr
