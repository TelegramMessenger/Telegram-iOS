// What a payload reports its edges to (PlatformObject::trace): the engine's collector, where it traces through host
// objects (QuickJS's gc_mark). An engine that keeps edges by registration instead never calls trace.
#pragma once

#include "Sources/Engine/Engine.h"

namespace wr {

class Tracer {
public:
    virtual void mark(const ValueBits& bits) = 0;

protected:
    ~Tracer() = default;
};

} // namespace wr
