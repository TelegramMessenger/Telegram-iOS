#include "Sources/Engine/QuickJS/QuickJSMemory.h"

namespace wr {

void* QuickJSMemoryAccount::allocate(size_t bytes) { return js_malloc_rt(m_rt, bytes); }

void QuickJSMemoryAccount::deallocate(void* p, size_t) { js_free_rt(m_rt, p); }

size_t QuickJSMemoryAccount::usedBytes() const {
    JSMemoryUsage usage;
    JS_ComputeMemoryUsage(m_rt, &usage);
    return size_t(usage.malloc_size);
}

} // namespace wr
