#include "Sources/Engine/QuickJS/QuickJSCx.h"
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
    Value object = Value::adopt(ctx, checked(ctx, JS_NewObject(wr::qjs::raw(ctx))));
    check(ctx, JS_DefinePropertyValueStr(wr::qjs::raw(ctx), object.get(), "timeOrigin", JS_NewFloat64(wr::qjs::raw(ctx), this->timeOrigin(ctx)), JS_PROP_C_W_E));
    return Object(std::move(object));
}

} // namespace wr
