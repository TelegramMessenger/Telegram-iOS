# Postbox in Rust: coding and keys

The bytes that Postbox keeps in its tables. Nothing in the app uses this crate yet. It is checked with the cases of [`PostboxRust`](../../PostboxRust).

| Module | Contents |
|---|---|
| `coding` | The keyed format of `PostboxEncoder` and `PostboxDecoder`, plain and `Codable` |
| `json` | The JSON inside `encodeCodable` fields, written like Foundation writes it |
| `hash32`, `type_hash` | The hash that stands for a Swift type |
| `ids` | Ids of peers, messages and media: number, order, neighbours, text |
| `keys` | The keys of the tables, to bytes and back |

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
    adapted:: exact_coding_bytes phase3_storage_format::
```

For an operation it doesn't have the program stops with "unknown operation".

## Differences from Swift

- Damaged data ends with an error.
- A key name longer than 127 bytes makes `finish` return `None`.
