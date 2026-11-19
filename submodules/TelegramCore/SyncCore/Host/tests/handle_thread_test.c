// A handle made on one thread and last dropped on another: the main thread makes the handle and a push holding it (as
// the push's source), a second thread steps the core with them and drops every result, so the Swift object must be
// released exactly once, there. (In Swift a handle's whole Lean lifetime is inside one generated call, so only C can split it across threads.)

#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>

#include "SyncCoreBindings.h"
#include "lean_sync_core_host.h"

#define CHECK(condition) do { \
    if (!(condition)) { \
        fprintf(stderr, "%s:%d: CHECK failed: %s\n", __FILE__, __LINE__, #condition); \
        return 1; \
    } \
} while (0)

static pthread_t main_thread;
static atomic_int released = 0;
static atomic_int released_on_main = 0;
static void *_Atomic released_object = NULL;

static void release(void *object) {
    atomic_fetch_add(&released, 1);
    if (pthread_equal(pthread_self(), main_thread)) {
        atomic_fetch_add(&released_on_main, 1);
    }
    atomic_store(&released_object, object);
}

typedef struct {
    void *core;
    void *input;
} Work;

static void *step_and_drop(void *argument) {
    Work *work = argument;
    void *effects = NULL;
    void *core = sync_core_fn_step(work->core, work->input, &effects);
    lean_sync_core_dec(effects);
    lean_sync_core_dec(core);
    return NULL;
}

int main(void) {
    main_thread = pthread_self();
    CHECK(lean_sync_core_initialize(release) == 0);

    static int object = 0;
    void *groups = sync_core_array_UpdateGroup_empty(1);
    groups = sync_core_array_UpdateGroup_push(groups, sync_core_mk_UpdateGroup_reset());
    Work work = {sync_core_fn_initial(sync_core_mk_Policy_mk(2000, 0)),
        sync_core_mk_Input_pushed(groups, lean_sync_core_handle_make(&object))};
    pthread_t worker;
    CHECK(pthread_create(&worker, NULL, step_and_drop, &work) == 0);
    CHECK(pthread_join(worker, NULL) == 0);

    CHECK(atomic_load(&released) == 1);
    CHECK(atomic_load(&released_on_main) == 0);
    CHECK(atomic_load(&released_object) == &object);
    puts("PASS");
    return 0;
}
