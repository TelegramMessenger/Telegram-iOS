// The value-API glue's table (//build-system/WidgetIDL's `valueapi` back end, Generated/ValueAPIBindings.*): every
// member a NativeFunction over Cx, so any engine can run it, index for index with the table's InterfaceInfo
// (Interfaces.h). A backend builds the interfaces from it through the neutral materializer (Sources/Engine/
// Materialize.h); QuickJS runs it when Runtime::Options::glue asks (the third build of the suite), JSC always.
#pragma once

#include <cstdint>
#include <optional>
#include <vector>

#include "Sources/Engine/Cx.h"
#include "Sources/Engine/Interfaces.h"
#include "Sources/Engine/String.h"
#include "Sources/Engine/Value.h"

namespace wr {

class PlatformObject;

/// One member's functions: an operation's, or an attribute's getter and setter (nullptr where there is none).
struct ValueAPIMemberGlue {
    NativeFunction method;
    NativeFunction getter;
    NativeFunction setter;
};

/// An interface's exotic behaviour (WebIDL 3.9), over its payload. Indexed (an indexed getter): `length` and
/// `indexedValue`. Named without an indexed getter (DOMStringMap): `supportedNames` in order, `namedValue` (nullopt for
/// a name not supported), `setNamed`, `deleteNamed` (true when it deleted a supported name). Each is a binding call
/// for the backend: it maps a C++ exception as a native function's is.
struct ExoticHooks {
    ExoticKind kind;
    uint32_t (*length)(Cx* ctx, PlatformObject& self);
    Local (*indexedValue)(Cx* ctx, PlatformObject& self, uint32_t index);
    std::vector<String> (*supportedNames)(Cx* ctx, PlatformObject& self);
    std::optional<String> (*namedValue)(Cx* ctx, PlatformObject& self, const String& name);
    void (*setNamed)(Cx* ctx, PlatformObject& self, const String& name, const String& value);
    bool (*deleteNamed)(Cx* ctx, PlatformObject& self, const String& name);
};

/// A pair iterator's source (`iterable<K, V>`): the target's current length, and its pair at an index.
struct PairIterationHooks {
    uint32_t (*length)(Cx* ctx, const Local& target);
    void (*pair)(Cx* ctx, const Local& target, uint32_t index, Value* key, Value* value);
};

/// One interface's glue, index for index with its InterfaceInfo.
struct ValueAPIInterfaceGlue {
    const ValueAPIMemberGlue* members;
    NativeConstructor constructor;
    const ExoticHooks* exotic;
    const PairIterationHooks* pairIteration;
};

/// The generated value-API glue (the table namespace's kValueAPIGlue).
struct ValueAPIGlue {
    const ValueAPIInterfaceGlue* interfaces;
};

} // namespace wr
