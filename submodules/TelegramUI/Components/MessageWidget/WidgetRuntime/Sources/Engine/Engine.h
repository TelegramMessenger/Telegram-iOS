// The engine layer's basic types (docs/superpowers/specs/2026-11-16-message-widgets-replaceable-js-engine-design.md, §4):
// the runtime reaches its JavaScript engine only through Sources/Engine/, and each engine's backend is the only code
// that includes that engine's headers (build-system/Make/QuickJSImportCheck.py).
#pragma once

#include <cstdint>

namespace wr {

/// The engines a runtime can run on: QuickJS (every build), JSC (the main app, behind WR_ENGINE_JSC; spec D3, D11).
enum class EngineKind : uint8_t { QuickJS, JSC };

/// Which generated glue an engine builds the interfaces from: its own (QuickJS's, the shipping path), or the value
/// API's (Sources/Engine/ValueAPIGlue.h, over the engine layer through the neutral materializer), which JSC runs and
/// QuickJS runs on request (the third build of the suite).
enum class Glue : uint8_t { Engine, ValueAPI };

/// An engine value's bits, the backend's to interpret (QuickJS's JSValue is 16 bytes; a JSC value is a pointer). All
/// zero is "no value" (undefined) in every backend's encoding.
struct ValueBits {
    uint64_t word[2] = {0, 0};
    bool operator==(const ValueBits&) const = default;
};

class Cx;
class Heap;
class PlatformObject;
class Runtime;
class Tracer;

} // namespace wr
