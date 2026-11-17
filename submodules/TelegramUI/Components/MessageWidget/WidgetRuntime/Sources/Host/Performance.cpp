#include "Sources/Host/Performance.h"

#include "Sources/Events/Event.h"
#include "Sources/Host/HostState.h"

namespace wr {

double Performance::now(Cx* ctx) {
    return currentHighResTime(ctx);
}

double Performance::timeOrigin(Cx* ctx) {
    return HostState::of(ctx).wallTimeOrigin();
}

Object Performance::toJSON(Cx* ctx) {
    const Local object = ctx->newObject();
    ctx->defineData(object, "timeOrigin", ctx->number(this->timeOrigin(ctx)), Writable | Enumerable | Configurable);
    return Object(object);
}

} // namespace wr
