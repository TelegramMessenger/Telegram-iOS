#!/bin/sh
# Build tinyasr (Rust, third-party/tinyasr/tinyasr; on-device dictation) as a Mac Catalyst static library.
# Reproduces //third-party/tinyasr:tinyasr_archive (third-party/tinyasr/BUILD): features std + c-api, edition 2024,
# -Copt-level=3 -Ccodegen-units=1 -Cpanic=abort, no LTO. See rust-crate.sh.
# Output: catalyst-build/native/third-party/tinyasr/libtinyasr.a
set -eu
exec sh "$(dirname "$0")/rust-crate.sh" tinyasr third-party/tinyasr/tinyasr third-party/tinyasr
