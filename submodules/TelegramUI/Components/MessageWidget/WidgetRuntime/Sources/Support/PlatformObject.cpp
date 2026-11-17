#include "Sources/Support/PlatformObject.h"

#include "Sources/Runtime/Runtime.h"

namespace wr {

Heap& heapOf(PlatformObject& owner) { return owner.heap(); }

Heap* attachedHeapOf(PlatformObject& owner) { return owner.attachedHeap(); }

Heap& heapOf(Cx* ctx) { return ctx->runtime().heap(); }

PlatformObject* payloadImplementing(Cx* ctx, const Local& value, uint16_t iface) {
    int index = ctx->interfaceOf(value);
    return index >= 0 && ctx->runtime().implementsInterface(index, iface) ? ctx->payloadOf(value) : nullptr;
}

MemoryAccount& memoryOf(Cx* ctx) { return ctx->runtime().heap().memory(); }

} // namespace wr
