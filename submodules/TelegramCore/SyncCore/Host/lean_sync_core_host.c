#include <lean/lean.h>
#include <pthread.h>
#include <stdatomic.h>

#include "lean_sync_core_host.h"

// Exported by the runtime but not declared in lean.h.
extern void lean_initialize_runtime_module(void);
// The generated export modules import every linked module, so their initializers initialize them all: the core's, and
// the index's (Postbox's decisions, Bindings/IndexSpec.lean), which shares the core's runtime and start-up.
extern lean_object *initialize_SyncCoreExport(uint8_t builtin);
extern lean_object *initialize_SyncIndexExport(uint8_t builtin);

static _Atomic(lean_sync_core_release_fn) g_release;
static lean_external_class *g_handle_class;
static lean_object *g_null_handle;
static pthread_once_t g_once = PTHREAD_ONCE_INIT;
static int g_result = 1;

static void handle_finalize(void *swift_object) {
    lean_sync_core_release_fn release = atomic_load(&g_release);
    if (swift_object != NULL && release != NULL) {
        release(swift_object);
    }
}

static void handle_foreach(void *swift_object, b_lean_obj_arg f) {
    (void)swift_object;
    (void)f;
}

static void initialize_once(void) {
    lean_initialize_runtime_module();
    // Before the modules: `instInhabitedHandle` (a module constant) is made from `lean_sync_core_handle_null`.
    g_handle_class = lean_register_external_class(handle_finalize, handle_foreach);
    g_null_handle = lean_alloc_external(g_handle_class, NULL);
    lean_mark_persistent(g_null_handle);
    lean_object *res = initialize_SyncCoreExport(1);
    if (lean_io_result_is_ok(res)) {
        lean_dec_ref(res);
        res = initialize_SyncIndexExport(1);
    }
    if (lean_io_result_is_ok(res)) {
        g_result = 0;
    } else {
        lean_io_result_show_error(res);
    }
    lean_dec_ref(res);
    lean_io_mark_end_initialization();
}

int lean_sync_core_initialize(lean_sync_core_release_fn release) {
    lean_sync_core_release_fn none = NULL;
    atomic_compare_exchange_strong(&g_release, &none, release);
    pthread_once(&g_once, initialize_once);
    return g_result;
}

// `SyncCore.Handle.null : Unit → Handle`.
lean_object *lean_sync_core_handle_null(lean_object *unit) {
    (void)unit;
    return g_null_handle;
}

void *lean_sync_core_handle_make(void *retained_swift_object) {
    return lean_alloc_external(g_handle_class, retained_swift_object);
}

void *lean_sync_core_handle_get(void *handle) {
    return lean_get_external_data((lean_object *)handle);
}

void *lean_sync_core_string_make(const char *utf8) {
    return lean_mk_string(utf8);
}

const char *lean_sync_core_string_utf8(void *string) {
    return lean_string_cstr((lean_object *)string);
}

void lean_sync_core_inc(void *object) {
    lean_inc((lean_object *)object);
}

void lean_sync_core_dec(void *object) {
    lean_dec((lean_object *)object);
}
