// The account machine through its generated C API, on the host: a launch that reads first, the poll the read makes
// (its state and `pts_total_limit` read back field by field), the standard-library constants the shaker initialized
// (`describe` reads System.Platform.numBits and Nat.reprArray: without the shaken initializer this is a SIGSEGV), and
// handles a push carries, released exactly once each when the core holding them is dropped. Every function consumes its
// object arguments, so an object read twice is incremented before each read.

#include <stdio.h>
#include <string.h>

#include "SyncCoreBindings.h"
#include "lean_sync_core_host.h"

#define CHECK(condition) do { \
    if (!(condition)) { \
        fprintf(stderr, "%s:%d: CHECK failed: %s\n", __FILE__, __LINE__, #condition); \
        return 1; \
    } \
} while (0)

static int released = 0;

static void release(void *object) {
    (void)object;
    released += 1;
}

/// The only effect of `effects` (consumed), checked to be the only one.
static void *only_effect(void *effects) {
    lean_sync_core_inc(effects);
    if (sync_core_array_Effect_size(effects) != 1) {
        return NULL;
    }
    return sync_core_array_Effect_get(effects, 0);
}

int main(void) {
    CHECK(lean_sync_core_initialize(release) == 0);
    CHECK(lean_sync_core_initialize(release) == 0);

    void *effects = NULL;
    void *core = sync_core_fn_step(sync_core_fn_initial(sync_core_mk_Policy_mk(2000, 0)), sync_core_mk_Input_launched(),
        &effects);
    void *read = only_effect(effects);
    CHECK(read != NULL);
    lean_sync_core_inc(read);
    CHECK(sync_core_tag_Effect(read) == 0);  // readPollInputs
    void *readToken = sync_core_get_Effect_readPollInputs_token(read);
    lean_sync_core_inc(readToken);
    CHECK(sync_core_get_Token_mk_n(readToken) == 0);

    void *stored = sync_core_option_AccountState_some(sync_core_mk_AccountState_mk(10, 0, 100, 1));
    void *inputs = sync_core_mk_PollInputs_mk(stored, sync_core_option_Nat_some(10000));
    core = sync_core_fn_step(core, sync_core_mk_Input_pollInputs(readToken, inputs), &effects);
    void *send = only_effect(effects);
    CHECK(send != NULL);
    lean_sync_core_inc(send);
    CHECK(sync_core_tag_Effect(send) == 1);  // send
    lean_sync_core_inc(send);
    void *sendToken = sync_core_get_Effect_send_token(send);
    CHECK(sync_core_get_Token_mk_n(sendToken) == 1);
    void *request = sync_core_get_Effect_send_request(send);
    lean_sync_core_inc(request);
    CHECK(sync_core_tag_Request(request) == 1);  // getDifference
    lean_sync_core_inc(request);
    void *state = sync_core_get_Request_getDifference_state(request);
    CHECK(sync_core_get_AccountState_mk_pts(state) == 10);
    void *limit = sync_core_get_Request_getDifference_ptsTotalLimit(request);
    lean_sync_core_inc(limit);
    CHECK(sync_core_option_Nat_is_some(limit) == 1);
    CHECK(sync_core_option_Nat_get(limit) == 10000);

    // A push while the poll runs is queued with its handles: the record's content, the group's peers, the source.
    static int content = 0, peers = 0, source = 0;
    void *records = sync_core_array_UpdateRecord_empty(1);
    records = sync_core_array_UpdateRecord_push(records, sync_core_mk_UpdateRecord_mk(
        sync_core_option_Span_some(sync_core_mk_Span_mk(11, 1)), sync_core_mk_UpdateKind_other(),
        lean_sync_core_handle_make(&content)));
    void *groups = sync_core_array_UpdateGroup_empty(1);
    groups = sync_core_array_UpdateGroup_push(groups, sync_core_mk_UpdateGroup_withPts(records,
        lean_sync_core_handle_make(&peers)));
    core = sync_core_fn_step(core, sync_core_mk_Input_pushed(groups, lean_sync_core_handle_make(&source)), &effects);
    lean_sync_core_inc(effects);
    CHECK(sync_core_array_Effect_size(effects) == 0);
    lean_sync_core_dec(effects);
    CHECK(released == 0);
    lean_sync_core_dec(core);
    CHECK(released == 3);

    void *described = sync_core_fn_describe(1234567);
    CHECK(strcmp(lean_sync_core_string_utf8(described), "1234567/64") == 0);
    lean_sync_core_dec(described);

    void *numbers = sync_core_array_Nat_empty(3);
    numbers = sync_core_array_Nat_push(numbers, 1);
    numbers = sync_core_array_Nat_push(numbers, 2);
    numbers = sync_core_array_Nat_push(numbers, 3);
    void *joined = sync_core_fn_describeAll(numbers);
    CHECK(strcmp(lean_sync_core_string_utf8(joined), "1,2,3") == 0);
    lean_sync_core_dec(joined);

    CHECK(sync_core_fn_classify(4, 0, sync_core_mk_Span_mk(5, 1)) == 1);
    CHECK(sync_core_fn_classify(5, 0, sync_core_mk_Span_mk(5, 1)) == 0);
    CHECK(sync_core_fn_classify(3, 0, sync_core_mk_Span_mk(5, 1)) == 2);

    puts("PASS");
    return 0;
}
