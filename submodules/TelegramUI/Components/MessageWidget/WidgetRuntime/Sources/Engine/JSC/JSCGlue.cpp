#include "Sources/Engine/JSC/JSCGlue.h"

#include <pthread.h>

namespace wr {

size_t nativeStackLeft() noexcept {
    // The thread's stack grows down from its address; its low end, looked up once per thread.
    thread_local const uintptr_t low = [] {
        pthread_t self = pthread_self();
        return reinterpret_cast<uintptr_t>(pthread_get_stackaddr_np(self)) - pthread_get_stacksize_np(self);
    }();
    const uintptr_t here = reinterpret_cast<uintptr_t>(__builtin_frame_address(0));
    return here > low ? size_t(here - low) : 0;
}

} // namespace wr
