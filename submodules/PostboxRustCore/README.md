# Postbox in Rust

Postbox in Rust, moved part by part. Nothing in the app uses it yet. It is checked as a candidate of [`PostboxRust`](../PostboxRust).

| Crate | Contents |
|---|---|
| `sqlite` | Bindings to the SQLCipher in `submodules/sqlcipher`. `crypto`: the system's AES, HMAC, MD5 and random bytes. `system`: when a process started, cloning a file, whether a volume is local. The only crate with `unsafe` |
| `core` | `value_box`: tables, ranges, full text search, transactions, opening with a key. `reencryption`: changing the key of a file, the owner's lock. `key_probe`: which key opens a file, without changing it. `postbox`: transactions and watches. `preferences`, `ordered_list`, `unordered_list`, `item_cache` and `collections`: the tables with these names and their views. `media_box`: the media files of an account, with `media_folder` (where they are and how they are written). `cached_media`: files made from a resource on request, such as thumbnails. `media_file`: a file that arrives in parts, with `media_file_map` (what of it is stored) and `byte_ranges`. `media_cipher`: encrypted media files. `media_content`: reading, writing and copying whole media files, encrypted or not. `media_usage`: how much space each resource takes, which files belong to no known resource, and filling the index from the files. `media_leases`: plain copies of them for other code. `storage_box`: which messages use a media file and how much space the files take. `media_cleanup`: removing old files and files over the size limit. `media_sweep`: removing files that no key opens and leftovers of an unfinished encryption. `media_migration`: encrypting files from before encryption. `media_access`: keeping writers away from a resource while it is removed. `purge_journal`: which removals were started, for the next launch. `temp_box`: temporary files |
| `probe` | The program that the suite runs |

There are no outside crates in `sqlite` and `core`. `probe` uses `serde_json`, as the suite does.

## Checking

On Linux the build links OpenSSL's `libcrypto`, on macOS CommonCrypto.

```sh
cd submodules/PostboxRustCore && cargo build
cd ../PostboxRust
POSTBOX_BACKEND=candidate POSTBOX_CANDIDATE="$PWD/../PostboxRustCore/target/debug/postbox-probe" \
    cargo test --locked --test conformance
```

1,868 tests of the suite pass on Linux. A full run takes about five minutes, because two tests wait for a lock that long. For an operation it doesn't have the probe stops with "unsupported operation", and the test fails. In the parts that are done:

- all of `storage_matrix`, `list_matrix`, `preference_matrix`, `list_boundaries`, `lists`, `storage_review`, `queries`, `sqlnext`, `walnext`, `snapshotnext`, `durability`, `recovery`, `storegaps`, `storeaudit`, `database_checks`, `portable_wal` and the preference tests in `conformance.rs` pass;
- all of `partial`, `fetch`, `files`, `encryption` and `portable_media` pass; in `media`, `mediaextra`, `mediaedge`, `api_media`, `cache`, `partialnext`, `phase2_media_a`, `phase2_media_storage_b`, `fileaudit`, `filegaps`, `content`, `leasenext`, `mediagaps`, `medialast`, `mediaaudit`, `protected` and `purge` those pass that need no messages, no change of the key of an open `MediaBox` and none of the older `ManagedFile` API;
- 11 in `phase1_storage` look at the text of Swift's log and at functions that only its adapter calls;
- `storage::value_box_key_comparison_and_binary_operations` is about `ValueBoxKey`.

## Differences from Swift

- An open that fails returns an `OpenFailure`. Swift returns `nil` or stops the process, depending on the kind of client. What is deleted, and when, is the same.
- `begin` returns SQLite's error instead of stopping the process.
- The caller supplies the free space of the disk through `OpenObserver::available_space`. Without it the space check before a key change is skipped.
- `Key` has only what the tables here need. It isn't a replacement for `ValueBoxKey`.
- A failed `BEGIN` or `COMMIT` and a schema version that isn't supported yet come back as an `Error` from `transaction` and `open`. Swift stops the process.
- Encoded values are plain bytes. The app supplies what depends on their type through `Host`.
- Databases of older schema versions aren't upgraded yet: `open` returns `UnsupportedSchema`.
- A media file has no callbacks: its methods leave events in a queue, and the owner takes them. Results of an earlier fetch are ignored by their `FetchId`.
- `StorageBox` has no queue and no subscribers: a call returns its result, and `total_size` is read when it is needed.
- Cleaning up media is one function. The app decides when to call it and can cancel it. The list of files is kept in memory, not in a temporary database.
- `MediaEncryption` never changes: a new key means a new one. The folders and their keys are in a `ProtectedFolders` that the app owns, not in a global list.
- A lease of a plain copy ends when it is dropped. With a grace period the app calls `remove_unused`, which says when to call it again.
- `MediaBox` has no queues, timers or subscribers. Writing needs an `AccessTicket`, taken when the write is requested, and returns an error if it fails. `MediaFolder` can be used from several threads, `MediaBox` belongs to one.
- Requests for a resource that is being removed end with `Failed`. Swift leaves them waiting.
- `MediaBox::open` returns the removals that an earlier launch didn't finish, and the caller finishes them with `purge`. `removeStaleEmptyPartialFiles` is two calls: `stale_partials` lists, `remove_stale_partial` removes one.
- A cached file is always made from an empty one, and its partial file is renamed when it is done. Swift adds to what an earlier attempt left, and keeps the partial file as a second name of the result. A part that can't be written is returned as an error to whoever makes the file.
- A file is marked as used as soon as it is read. Swift does it with a timer.
- A partial file takes the blocks it uses on disk, 512 bytes each. Swift multiplies them by `st_blksize`, which is eight times too much with blocks of 4 KB. A cached file with two names counts once.
- The index of the space used is filled by `IndexUpdate` in steps that the app calls, not by timers.
- Encrypting old files is one function that runs on a thread of the app. Before it replaces or removes a file it gives the change to the app, and `MediaBox::apply` carries it out if nobody uses the file. The app then removes the resources that no key opens with `begin_purge`.
- A file encrypted this way keeps its modification date, so the cleanup by age still removes it in time. In Swift it looks new.
- `media_sweep` and `media_migration` get the clock and whether file times can be trusted as parameters, not from global variables. Outside Apple every volume counts as local.
