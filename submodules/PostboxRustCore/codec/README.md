# Postbox in Rust: coding, keys and the message record

The bytes that Postbox keeps in its tables. Nothing in the app uses this crate yet. It is checked with the cases of [`PostboxRust`](../../PostboxRust).

| Module | Contents |
|---|---|
| `coding` | The keyed format of `PostboxEncoder` and `PostboxDecoder`, plain and `Codable` |
| `json` | The JSON inside `encodeCodable` fields, written like Foundation writes it |
| `hash32`, `type_hash` | The hash that stands for a Swift type |
| `ids` | Ids of peers, messages and media: number, order, neighbours, text |
| `keys` | The keys of the tables, to bytes and back |
| `message_record` | The record of a stored message: `encode`, `decode`. Attributes, media and tags stay encoded bytes |

There are no outside crates and no `unsafe`.

The crate is a workspace of its own, so it builds with or without the other crates of this folder. To join their workspace, add `"codec"` to `members` there and remove `[workspace]` here.

## Checking

```sh
cd submodules/PostboxRustCore/codec
cargo test
cargo build --release --example candidate
cd ../../PostboxRust
POSTBOX_BACKEND=candidate POSTBOX_CANDIDATE="$PWD/../PostboxRustCore/codec/target/release/examples/candidate" \
    cargo test --locked --test conformance -- coding:: coding_matrix:: coding_boundaries:: codec:: codegaps:: \
    adapted:: values:: single_checks:: exact_coding_bytes phase3_storage_format:: portable_errors::raw_object \
    codeaudit::old_history --skip api_values::
```

This runs the 576 tests of domain D01, and 555 pass. For an operation it doesn't have the program stops with "unknown operation", which fails the other 21:

- 10 read whole tables and 4 look at SQLite files;
- 3 are about files of the media box;
- 2 give a raw object to Swift's own JSON coder, which has no counterpart here;
- 2 need a database that stays: message ids across a restart and the cleanup of old history.

`tests/key_rows.rs` and `tests/message_rows.txt` hold keys and records from the traces of the suite. All of them are made up.

## Differences from Swift

- Damaged data ends with an error.
- A key name longer than 127 bytes makes `finish` return `None`.
- A changed message keeps the flags of its forward, and the author is found in a record with any set of optional parts. Swift loses some of both.

The record of an old hole, type 1, is refused.
