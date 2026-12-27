# Reference run on December 27, 2026

The implementation under test is TelegramCore tree `a7449d315b1c19a110b715d5a279b8ea30bf07f6` at `32c67f0439d687ab81fb288ec40ca7df5f9d5e8b`. The inventory verification matched all 1,591 files across 520 packets. No Rust replacement has been measured.

| Check | Result |
|---|---|
| Cargo integration tests | 218 passed in debug and 218 in release, including one shared corpus traversal per build |
| Debug replay | 1,310 ordinary cases, 15 traps and 2 exceptions passed twice |
| Optimized replay | 1,310 ordinary cases, 14 fallbacks and 2 exceptions passed twice |
| Comparator | Six tests passed. A deliberately failing candidate also failed the Rust test as expected. |
| Linked SwiftPM | 150 tests passed, including macOS audio file validation |
| Linked simulator package | 149 tests passed. The package alone covered 8,779 of 203,451 instrumented source lines (4.315%). |

These counts overlap. Do not add them. The 58 replay suites exercise selected ranges in 69 files. They hit 4,477 of 4,522 measured lines in debug and 4,512 in release. See [review items](../BLOCKERS.md) for the ten remaining optimized lines. None are subtracted from the totals. The full simulator export measured 854 of 864 tracked Swift files. Line hits do not establish branch, persistence, transport, timing or implementation parity.

## Environment

The isolated reference build used Xcode 27.2, Bazel 9.4.0 and a reused arm64 simulator on runtime 27.2. The source pin requests Xcode 27.1 and Bazel 9.2.0. Local compatibility options included `--noincompatible_disallow_empty_glob`, `--linkopt=-fprofile-instr-generate` and per-module Swift compiler flags `-Wwarning,ImplicitStrongCapture` for Postbox and TelegramCore. No production file was patched. The SwiftPM run used generated dependencies in a private copy and the local macOS 12 deployment override. SwiftPM warned about SSignalKit paths and the newer XCTest libraries. This run does not verify deployment on macOS 10.13.

Use the [runbook](OPERATIONS.md) to regenerate line gaps. The reference suites and the package share code paths. Only a union of compatible profiles can measure the total.
