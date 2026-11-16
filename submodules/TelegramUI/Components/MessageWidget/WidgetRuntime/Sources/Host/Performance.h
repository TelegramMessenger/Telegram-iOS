// HR-Time's Performance: now() and timeOrigin from the host's clocks, relative to the window's time origin.
#pragma once

#include "Sources/Engine/QuickJS/QuickJSCx.h"
#include "Generated/Bindings.h"
#include "Sources/Events/EventTarget.h"

namespace wr {

class Performance : public EventTarget {
public:
    Performance() = default;
    double now(Cx* ctx);
    double timeOrigin(Cx* ctx);
    Object toJSON(Cx* ctx);
};

} // namespace wr
