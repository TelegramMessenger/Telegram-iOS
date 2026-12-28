# `messages.requestEncryption` field length

The [linked measurement](../fill/README.md#fresh-result) recorded a request with a 255-byte `g_a` field where the [original Rust assertion](../../tests/linked/secret_out_lifecycle.rs#L205) expected 256 bytes. The local [TL schema](../../../TelegramApi/swift_scheme.tl#L2794) defines `g_a` as `bytes`. The [TL writer](../../../TelegramApi/ObjC/Sources/TLEngine.m#L409) encodes the supplied buffer length and appends alignment padding outside the field. The [call site](../../../TelegramCore/Sources/TelegramEngine/Peers/CreateSecretChat.swift#L28) passes the result of `MTExp` to the request constructor directly. The linked provider's [byte export](../../SwiftTests/TelegramCoreRustTests/LinkedSecretOutHandshake.swift#L203) omits leading zero bytes, while the [Rust expectation](../../tests/linked/secret_out_lifecycle.rs#L200) emits all 32 eight-byte limbs. These two representations explain how the 255-versus-256 mismatch can arise before TL serialization. The schema permits both field lengths. The archived result establishes the length discrepancy. Server acceptance was outside this offline check.

| Supplied bytes | TL length prefix size | TL padding size | Request size |
| ---: | ---: | ---: | ---: |
| 253 | 1 | 2 | 284 |
| 254 | 4 | 2 | 288 |
| 255 | 4 | 1 | 288 |
| 256 | 4 | 0 | 288 |

Both 255 and 256 bytes produce a 288-byte request with this `InputUser` constructor. The TL length header distinguishes the two cases.

[`length.rs`](length.rs) supplies eight deterministic synthetic buffers to the existing lifecycle suite's supplemental `serializePublic` observer. For each row it sends one buffer with a leading zero and one with a nonzero first byte. Rust checks the exact serialized request, including the constructors, fixed user and random ID, TL length header, unchanged fixture bytes and zero alignment padding. Failure messages identify the fixture by size and leading-zero setting. The fixtures exercise the generated request constructor without starting a chat or deriving key material.

The direct writer and provider comparison each passed in three simultaneous-schedule rounds. Rust now calculates the width from the expected field using the established export convention. The final full-packet comparison and deadlines are unchanged. See [results](README.md#serialized-field-length).
