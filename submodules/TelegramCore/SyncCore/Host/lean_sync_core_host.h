// The Lean sync core's host API: start-up, opaque Swift objects (handles), strings and reference counts. Lean objects
// are `void *`; this header does not include lean.h, so Swift can import it.
#pragma once

#include <stdint.h>

typedef void (*lean_sync_core_release_fn)(void *swift_object);

// Idempotent and thread-safe (pthread_once): the trimmed runtime start-up, the handle class, the package modules'
// initializers (which run lean_sync_core_stdlib_init, the shaker's initializer of the standard library) and
// lean_io_mark_end_initialization. `release` is called with a handle's Swift object when Lean drops the handle; the
// first caller's is kept. Returns 0, or 1 if a Lean initializer failed (it prints why).
int lean_sync_core_initialize(lean_sync_core_release_fn release);

// A handle owning one retain of `retained_swift_object` (released through `release` when Lean drops it).
void *lean_sync_core_handle_make(void *retained_swift_object);
// The handle's Swift object, unretained; `handle` is borrowed.
void *lean_sync_core_handle_get(void *handle);

void *lean_sync_core_string_make(const char *utf8);
// Borrowed: valid while `string` lives.
const char *lean_sync_core_string_utf8(void *string);

void lean_sync_core_inc(void *object);
void lean_sync_core_dec(void *object);
