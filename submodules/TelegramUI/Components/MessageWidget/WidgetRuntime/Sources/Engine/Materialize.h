// The neutral materializer (M2): WebIDL's "create an interface object" and "create an interface prototype object", the
// [LegacyUnforgeable] members of an instance and the [Global] interface's members, built through Cx from the table and
// the value-API glue (ValueAPIGlue.h), so any engine makes the same objects. It follows QuickJS's own materializer
// (Sources/Engine/QuickJS/QuickJSInterfaces.cpp) step for step, in its order: MaterializerTests holds the two equal,
// property by property. The backend keeps what only it can do: when an interface is made (lazily, on its first use),
// the global's own interface entries, the global object's class and [[Prototype]].
#pragma once

#include <cstdint>
#include <vector>

#include "Sources/Engine/Cx.h"
#include "Sources/Engine/Interfaces.h"
#include "Sources/Engine/Value.h"
#include "Sources/Engine/ValueAPIGlue.h"

namespace wr {

class Materializer {
public:
    /// `table` must have the value-API glue.
    Materializer(Cx* ctx, const InterfaceTable& table);
    Materializer(const Materializer&) = delete;
    Materializer& operator=(const Materializer&) = delete;

    struct Made {
        Value prototype;
        Value interfaceObject;
    };
    /// Interface `iface`'s prototype and interface object, its parent's (undefined for a root interface) made already.
    /// `prototypeObject`, when given, is the object to make the prototype of (the backend's: JSC's [Global] interface,
    /// whose prototype must be the global class's own prototype object); else a new ordinary object is.
    Made make(uint16_t iface, const Local& parentPrototype, const Local& parentInterfaceObject, const Local* prototypeObject = nullptr);
    /// The [LegacyUnforgeable] members of `iface` and its ancestors as own properties of `object` (an instance).
    void defineUnforgeableMembers(const Local& object, uint16_t iface);
    /// The [Global] interface's regular members as own properties of the global object; an engine global of the same
    /// name gives way. The backend has set the global's [[Prototype]].
    void installGlobalMembers(uint16_t iface);

private:
    /// A member's function, made once per realm and shared by every object it is defined on.
    Local memberFunction(uint16_t iface, uint16_t member, bool setter);
    void defineMember(const Local& object, uint16_t iface, uint16_t member, uint8_t flags);

    Cx* m_ctx;
    const InterfaceTable& m_table;
    const ValueAPIGlue& m_glue;
    std::vector<uint32_t> m_memberBase;
    /// memberFunction's: two per member (the operation or getter, then the setter), undefined until made.
    std::vector<Value> m_functions;
};

} // namespace wr
