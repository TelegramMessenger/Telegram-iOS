// Postbox starts the runtime first and passes no release function (its index decisions hold no Swift objects);
// TelegramCore's start-up comes later with its own. The start-up keeps the first non-NULL release, and a handle's
// finalizer reads it when it runs, so a handle made after both and dropped is released exactly once, through
// TelegramCore's function.

#include <stdatomic.h>
#include <stdio.h>

#include "lean_sync_core_host.h"

#define CHECK(condition) do { \
    if (!(condition)) { \
        fprintf(stderr, "%s:%d: CHECK failed: %s\n", __FILE__, __LINE__, #condition); \
        return 1; \
    } \
} while (0)

static atomic_int released = 0;
static void *_Atomic released_object = NULL;

static void release(void *object) {
    atomic_fetch_add(&released, 1);
    atomic_store(&released_object, object);
}

int main(void) {
    CHECK(lean_sync_core_initialize(NULL) == 0);
    CHECK(lean_sync_core_initialize(release) == 0);

    static int swift_object;
    void *handle = lean_sync_core_handle_make(&swift_object);
    CHECK(lean_sync_core_handle_get(handle) == &swift_object);
    CHECK(atomic_load(&released) == 0);
    lean_sync_core_dec(handle);
    CHECK(atomic_load(&released) == 1);
    CHECK(atomic_load(&released_object) == &swift_object);

    printf("startup order: released once\n");
    return 0;
}
