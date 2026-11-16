// The engine layer's basic types (docs/superpowers/specs/2026-11-16-message-widgets-replaceable-js-engine-design.md, §4):
// the runtime reaches its JavaScript engine only through Sources/Engine/, and each engine's backend is the only code
// that includes that engine's headers (build-system/Make/QuickJSImportCheck.py).
#pragma once

#include <cstdint>

namespace wr {

/// The engines a runtime can run on. QuickJS is the only one until the JSC backend (M2).
enum class EngineKind : uint8_t { QuickJS };

class Cx;
class Runtime;

} // namespace wr
