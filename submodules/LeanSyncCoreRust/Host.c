#include <lean/lean.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <string.h>
#include "SyncCoreBindings.h"
#include "lean_sync_core_host.h"

extern lean_object *lp_SyncCore_SyncCore_Handle_null___boxed(lean_object *);

static pthread_t creator;
static int payload;
static atomic_int released, on_creator, alternate;
static void *_Atomic last;

static void release_object(void *object) {
    atomic_fetch_add(&released, 1);
    atomic_fetch_add(&on_creator, pthread_equal(pthread_self(), creator) != 0);
    atomic_store(&last, object);
}

static void other_release(void *object) {
    atomic_fetch_add(&alternate, 1);
    atomic_store(&last, object);
}

struct Registration {
    lean_sync_core_release_fn callback;
    int result;
};

static pthread_mutex_t gate = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t arrived = PTHREAD_COND_INITIALIZER;
static int participants;

static void *register_callback(void *argument) {
    struct Registration *entry = argument;
    pthread_mutex_lock(&gate);
    ++participants;
    pthread_cond_broadcast(&arrived);
    while (participants < 3) pthread_cond_wait(&arrived, &gate);
    pthread_mutex_unlock(&gate);
    entry->result = lean_sync_core_initialize(entry->callback);
    return NULL;
}

struct Work {
    void *state;
    void *input;
};

static void *step_and_drop(void *argument) {
    struct Work *work = argument;
    void *effects = NULL;
    void *state = sync_core_fn_step(work->state, work->input, &effects);
    lean_sync_core_dec(effects);
    lean_sync_core_dec(state);
    return NULL;
}

int main(int argc, char **argv) {
    creator = pthread_self();
    void *handle = NULL;
    void *retained_state = NULL;
    int ready = 0;
    int references = 0;
    for (int i = 1; i < argc; ++i) {
        const char *action = argv[i];
        if (!strcmp(action, "postbox") || !strcmp(action, "core") || !strcmp(action, "other")) {
            lean_sync_core_release_fn callback = !strcmp(action, "postbox") ? NULL :
                !strcmp(action, "core") ? release_object : other_release;
            int result = lean_sync_core_initialize(callback);
            ready = result == 0;
            printf("init=%d ", result);
        } else if (!strcmp(action, "race")) {
            if (participants) return 2;
            struct Registration entries[] = {{release_object, -1}, {other_release, -1}, {NULL, -1}};
            pthread_t workers[3];
            for (int j = 0; j < 3; ++j) {
                if (pthread_create(&workers[j], NULL, register_callback, &entries[j])) return 1;
            }
            ready = 1;
            for (int j = 0; j < 3; ++j) {
                if (pthread_join(workers[j], NULL)) return 1;
                if (entries[j].result) ready = 0;
            }
            printf("race=%d/%d/%d ", entries[0].result, entries[1].result, entries[2].result);
        } else if (!strcmp(action, "default")) {
            if (!ready) return 2;
            lean_object *first = lp_SyncCore_SyncCore_Handle_null___boxed(lean_box(0));
            lean_object *second = lp_SyncCore_SyncCore_Handle_null___boxed(lean_box(0));
            printf("default=%d/%d ", first == second, lean_sync_core_handle_get(first) == NULL);
            lean_sync_core_dec(first);
            lean_sync_core_dec(second);
        } else if (!strncmp(action, "string=", 7)) {
            if (!ready) return 2;
            void *value = lean_sync_core_string_make(action + 7);
            lean_sync_core_inc(value);
            lean_sync_core_dec(value);
            const unsigned char *bytes = (const unsigned char *)lean_sync_core_string_utf8(value);
            printf("utf8=");
            while (*bytes) printf("%02x", (unsigned int)*bytes++);
            printf(" ");
            lean_sync_core_dec(value);
        } else if (!strcmp(action, "make") || !strcmp(action, "empty")) {
            if (!ready || references) return 2;
            references = 1;
            handle = lean_sync_core_handle_make(!strcmp(action, "empty") ? NULL : &payload);
            void *object = lean_sync_core_handle_get(handle);
            printf("identity=%d ", object == &payload ? 1 : object == NULL ? 0 : -1);
        } else if (!strcmp(action, "retain")) {
            if (!references) return 2;
            ++references;
            lean_sync_core_inc(handle);
        } else if (!strcmp(action, "drop")) {
            if (!references) return 2;
            --references;
            lean_sync_core_dec(handle);
        } else if (!strcmp(action, "end")) {
            if (!retained_state) return 2;
            lean_sync_core_dec(retained_state);
            retained_state = NULL;
        } else if (!strcmp(action, "push") || !strcmp(action, "keep")) {
            if (!references) return 2;
            --references;
            void *groups = sync_core_array_UpdateGroup_empty(1);
            groups = sync_core_array_UpdateGroup_push(groups, sync_core_mk_UpdateGroup_reset());
            struct Work work = {sync_core_fn_initial(sync_core_mk_Policy_mk(2000, 0)),
                                sync_core_mk_Input_pushed(groups, handle)};
            if (!strcmp(action, "keep")) {
                if (retained_state) return 2;
                void *effects = NULL;
                retained_state = sync_core_fn_step(work.state, work.input, &effects);
                lean_sync_core_dec(effects);
            } else {
                pthread_t worker;
                if (pthread_create(&worker, NULL, step_and_drop, &work) || pthread_join(worker, NULL)) return 1;
            }
        } else {
            return 2;
        }
        printf("%d/%d/%d/%d\n", atomic_load(&released), atomic_load(&on_creator),
               atomic_load(&alternate), atomic_load(&last) == &payload);
    }
}
