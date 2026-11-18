#include "Sources/Engine/QuickJS/QuickJSHeap.h"

#include "Sources/Engine/QuickJS/QuickJSCx.h"

namespace wr {

PlatformObject* QuickJSHeap::payloadOf(const ValueBits& bits) const {
    JSClassID id;
    return static_cast<PlatformObject*>(JS_GetAnyOpaque(qjs::value(bits), &id));
}

} // namespace wr

namespace wr::qjs {

Heap& heapOf(JSRuntime* rt) { return engine(rt).heap(); }

} // namespace wr::qjs
