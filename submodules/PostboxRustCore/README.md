# Postbox in Rust: the storage layer

The part of Postbox that owns the SQLite file: `SqliteValueBox.swift` and `SqliteValueBoxReencryption.swift`. Nothing in the app uses it yet. It is checked as a candidate of [`PostboxRust`](../PostboxRust).

| Crate | Contents |
|---|---|
| `sqlite` | Bindings to the SQLCipher in `submodules/sqlcipher`. The only crate with `unsafe` |
| `core` | `value_box`: tables, ranges, full text search, transactions, opening with a key. `reencryption`: changing the key of a file, the owner's lock. `key_probe`: which key opens a file, without changing it |
| `probe` | The program that the suite runs |

There are no outside crates in `sqlite` and `core`. `probe` uses `serde_json`, as the suite does.

## Checking

On Linux the build links OpenSSL's `libcrypto`, on macOS CommonCrypto.

```sh
cd submodules/PostboxRustCore && cargo build
cd ../PostboxRust
POSTBOX_BACKEND=candidate POSTBOX_CANDIDATE="$PWD/../PostboxRustCore/target/debug/postbox-probe" \
    cargo test --locked --test conformance -- storage_matrix:: storage:: storage_review:: queries:: \
    sqlnext:: walnext:: snapshotnext:: durability:: recovery:: storegaps:: storeaudit:: database_checks:: portable_wal:: \
    phase2_media_storage_b::rotation_ phase2_media_storage_b::recovery_ phase2_media_storage_b::sqlite_
```

This runs 647 tests in about five minutes, because two of them wait for a lock that long; 633 pass on Linux. For an operation it doesn't have the probe stops with "unsupported operation". That fails the other 14:

- 11 in `phase1_storage`, which look at the text of Swift's log and at functions that only its adapter calls;
- `phase2_media_storage_b::rotation_owner_open_file_replaced_under_handle`, which reads Swift's log too;
- `storage::value_box_key_comparison_and_binary_operations`, which is about `ValueBoxKey`;
- `storage_review::interrupted_preference_insertion_stays_absent_from_fresh_observer`, which needs the table of preferences.

## Differences from Swift

- An open that fails returns an `OpenFailure`. Swift returns `nil` or stops the process, depending on the kind of client. What is deleted, and when, is the same.
- `begin` returns SQLite's error instead of stopping the process.
- The caller supplies the free space of the disk through `OpenObserver::available_space`. Without it the space check before a key change is skipped.
- Keys are plain byte slices here. `ValueBoxKey` isn't part of this crate.
