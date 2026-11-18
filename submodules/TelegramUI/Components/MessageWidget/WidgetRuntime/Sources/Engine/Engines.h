// Making a widget's engine context: each backend's factory, declared here so the runtime reaches a backend without
// including it (build-system/Make/QuickJSImportCheck.py), and the one dispatch by kind.
#pragma once

#include <memory>

#include "Sources/Engine/Engine.h"
#include "Sources/Engine/Hooks.h"

namespace wr {

/// The QuickJS backend (Sources/Engine/QuickJS/QuickJSEngine.cpp).
std::unique_ptr<Cx> createQuickJSContext(Runtime& runtime, const EngineOptions& options, EngineHooks& hooks);

/// The JSC backend (Sources/Engine/JSC/JSCCx.cpp), in builds with WR_ENGINE_JSC.
std::unique_ptr<Cx> createJSCContext(Runtime& runtime, const EngineOptions& options, EngineHooks& hooks);
/// Whether every private JSC function the backend calls resolved at run time (all or none: spec §8).
bool jscAvailable();

/// The built-ins QuickJS's realm lacks, which the runtime supplies over Host::intl: Intl and the locale-sensitive methods
/// of Number, Date and String (Sources/Engine/QuickJS/Intl/; their state is the EngineBuiltins extension). The host's
/// boot installs them once on QuickJS; JSC's own built-ins win, so it gets none (spec D12).
void installQuickJSBuiltins(Cx* ctx);

/// Whether a context of `kind` is `kind`'s: QuickJS always; JSC in a build with it whose private functions resolved.
/// Defined in every build (the iOS layer asks it whatever the switch).
bool engineAvailable(EngineKind kind);

/// The context of engine `kind`. `hooks` outlives it. Throws where `kind` cannot run (JSC outside a build with it, or
/// where its private functions are missing) or its context cannot be made: the engine is the caller's choice, never
/// replaced by another.
std::unique_ptr<Cx> createContext(EngineKind kind, Runtime& runtime, const EngineOptions& options, EngineHooks& hooks);

} // namespace wr
