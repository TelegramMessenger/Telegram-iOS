#include <pthread.h>

#include <lean/lean.h>

#include "lean_sync_model_host.h"

extern lean_object *initialize_SyncModelExport(uint8_t builtin);

static pthread_once_t g_once = PTHREAD_ONCE_INIT;
static int g_status = 1;

static void initialize_once(void) {
    lean_object *res = initialize_SyncModelExport(1);
    if (lean_io_result_is_ok(res)) {
        g_status = 0;
    }
    lean_dec_ref(res);
}

int lean_sync_model_initialize(void) {
    pthread_once(&g_once, initialize_once);
    return g_status;
}
