#include "Sources/Engine/QuickJS/QuickJSHeap.h"

#include "Sources/Runtime/Runtime.h"

namespace wr::qjs {

Heap& heapOf(JSRuntime* rt) { return static_cast<Runtime*>(JS_GetRuntimeOpaque(rt))->heap(); }

} // namespace wr::qjs
