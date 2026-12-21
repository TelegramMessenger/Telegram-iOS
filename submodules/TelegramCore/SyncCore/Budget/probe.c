// The budget probe (check_budget.py): the core, the shaken standard library and the runtime, as the app links them,
// measured against baseline.c. It keeps every exported function (`SYNC_CORE_FUNCTIONS` and the index's
// `SYNC_INDEX_FUNCTIONS`, the generated headers' lists) so the link keeps at least what the app's would, and runs a
// launch, the strings canary and a classification.

#include <stdio.h>
#include <time.h>

#include "SyncCoreBindings.h"
#include "SyncIndexBindings.h"
#include "lean_sync_core_host.h"

#define KEEP(function) (void *)function,
static void *volatile kept[] = { SYNC_CORE_FUNCTIONS(KEEP) SYNC_INDEX_FUNCTIONS(KEEP) };

static void release(void *swift_object) {
    (void)swift_object;
}

int main(void) {
    uint64_t start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    if (lean_sync_core_initialize(release) != 0) {
        return 1;
    }
    uint64_t end = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    printf("init_ns=%llu\n", (unsigned long long)(end - start));
    printf("kept=%zu first=%d\n", sizeof kept / sizeof kept[0], kept[0] != NULL);

    void *described = sync_core_fn_describe(1234567);
    printf("describe=%s\n", lean_sync_core_string_utf8(described));
    lean_sync_core_dec(described);

    void *numbers = sync_core_array_Nat_empty(3);
    for (uint64_t n = 1; n <= 3; n++) {
        numbers = sync_core_array_Nat_push(numbers, n);
    }
    void *joined = sync_core_fn_describeAll(numbers);
    printf("describeAll=%s\n", lean_sync_core_string_utf8(joined));
    lean_sync_core_dec(joined);

    void *effects = NULL;
    void *core = sync_core_fn_step(sync_core_fn_initial(sync_core_mk_Policy_mk(2000, 0)), sync_core_mk_Input_launched(),
        &effects);
    lean_sync_core_inc(effects);
    printf("effects=%llu\n", (unsigned long long)sync_core_array_Effect_size(effects));
    lean_sync_core_inc(effects);
    void *effect = sync_core_array_Effect_get(effects, 0);
    printf("tag=%u\n", sync_core_tag_Effect(effect));
    lean_sync_core_dec(effects);
    lean_sync_core_dec(core);
    lean_sync_core_dec(lean_sync_core_string_make("x"));

    printf("classify=%u\n", sync_core_fn_classify(0, 0, sync_core_mk_Span_mk(1, 1)));
    return 0;
}
