#!/bin/sh
# Build tinylid (Rust, third-party/tinylid/tinylid; spoken language identification for dictation) as a Mac Catalyst
# static library. Reproduces //third-party/tinylid:tinylid_archive (third-party/tinylid/BUILD): features std + c-api,
# edition 2024, -Copt-level=3 -Ccodegen-units=1 -Cpanic=abort, no LTO. See rust-crate.sh.
# Output: catalyst-build/native/third-party/tinylid/libtinylid.a
set -eu
exec sh "$(dirname "$0")/rust-crate.sh" tinylid third-party/tinylid/tinylid third-party/tinylid
