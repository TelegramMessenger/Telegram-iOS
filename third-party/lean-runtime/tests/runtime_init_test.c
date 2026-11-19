// The vendored runtime's start-up, in a fresh process: it installs no SIGSEGV/SIGBUS handler (which would compete
// with a crash reporter), leaves SIGPIPE's disposition alone, starts no thread (the libuv loop), and an object
// allocates and frees. Linked with test-only stubs of the standard library's functions (make_stdlib_stubs.py).

#include <lean/lean.h>
#include <mach/mach.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>

// Exported by the runtime but not declared in lean.h.
extern void lean_initialize_runtime_module(void);

#define CHECK(condition) do { \
    if (!(condition)) { \
        fprintf(stderr, "%s:%d: CHECK failed: %s\n", __FILE__, __LINE__, #condition); \
        return 1; \
    } \
} while (0)

static unsigned thread_count(void) {
    thread_act_array_t threads = NULL;
    mach_msg_type_number_t count = 0;
    if (task_threads(mach_task_self(), &threads, &count) != KERN_SUCCESS) {
        return 0;
    }
    for (mach_msg_type_number_t i = 0; i < count; i++) {
        mach_port_deallocate(mach_task_self(), threads[i]);
    }
    vm_deallocate(mach_task_self(), (vm_address_t)threads, count * sizeof(thread_act_t));
    return count;
}

int main(void) {
    struct sigaction segvBefore, segvAfter, busBefore, busAfter, pipeBefore, pipeAfter;
    sigaction(SIGSEGV, NULL, &segvBefore);
    sigaction(SIGBUS, NULL, &busBefore);
    sigaction(SIGPIPE, NULL, &pipeBefore);
    unsigned threadsBefore = thread_count();

    lean_initialize_runtime_module();
    lean_io_mark_end_initialization();

    sigaction(SIGSEGV, NULL, &segvAfter);
    sigaction(SIGBUS, NULL, &busAfter);
    sigaction(SIGPIPE, NULL, &pipeAfter);
    CHECK(segvBefore.sa_handler == SIG_DFL && segvAfter.sa_handler == SIG_DFL);
    CHECK(busBefore.sa_handler == SIG_DFL && busAfter.sa_handler == SIG_DFL);
    CHECK(pipeAfter.sa_handler == pipeBefore.sa_handler);
    CHECK(threadsBefore != 0 && thread_count() == threadsBefore);

    lean_object *o = lean_alloc_ctor(0, 1, 0);
    lean_ctor_set(o, 0, lean_box(7));
    CHECK(lean_unbox(lean_ctor_get(o, 0)) == 7);
    lean_dec(o);

    puts("PASS");
    return 0;
}
