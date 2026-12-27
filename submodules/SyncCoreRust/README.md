# SyncCoreRust

This Cargo package tests the Lean decision core linked into TelegramCore. Production stays in `../TelegramCore/SyncCore`. Each domain in `tests/` supplies explicit inputs, runs a probe, and compares literal observations. The Lean adapters under `Probes/` call the original functions. There is no replacement library yet.

## Run

Use the toolchain in the sibling `lean-toolchain` file (Lean 4.36.0 for this pin), Python 3.9 or later and a current Rust toolchain. Put the pinned Lean bin directory first on PATH. From this directory run the following.

```sh
python3 -B run.py
cargo test --locked --test sequence
python3 -B run.py --full
python3 -B run.py --release
```

The runner checks the source hashes, copies the Lean sources to `.build/reference` and builds SyncCore and Model there. Full mode also builds the original test modules, scheduler comparisons, binding fixtures and proofs. Release mode optimizes the Rust test binary. The reference interpreter still runs the same Lean definitions. If using a preexisting private source copy, pass `--reference /absolute/path/to/SyncCore`. The source digests must match. Plain Cargo uses the default build directory or an explicit LEAN_PATH.

The Rust sequence suite also loads the JSONL expectations from TelegramCoreRust for the common natural-number domain, using the already normalized span and classification. Negative Swift numbers are outside this domain. The independent large-number cases exercise Lean values beyond the host integer width.

## Candidate protocol

```sh
SYNC_CORE_CANDIDATE=/absolute/path/to/adapter cargo test --locked
```

The first argument is the case-sensitive probe stem. Each remaining argument describes one independent scenario, sometimes a sequence of state transitions. Write exactly one UTF-8 line per argument, including empty lines, in order. Exit successfully. The test compares exact effects, state projections, IDs and ordering. Read each domain test and probe together for its input syntax. This path requires no Lean toolchain.

## Instrumented reference

After the first run, use Clang, llvm-profdata and llvm-cov from a matching LLVM toolchain. Choose a fresh output directory for each measurement.

```sh
python3 -B coverage.py --out .build/coverage-1
```

The runner writes generated.json and coverage.csv to the selected output directory. The instrumented library contains the generated C for all 62 production modules. Only those paths enter generated.json. Test adapters, model drivers, the Lean runtime and proofs are outside this denominator. The handle sentinel represents a null Swift object. The tests do not simulate the lifetime of a live Swift object. The linked simulator configurations check additional integration behavior.

Lean can specialize generic definitions inside a probe. Code emitted into the probe is excluded even when the definition lives in SyncCore. Generated C includes compiler helpers and specialized functions. Its percentage measures neither original Lean source lines nor proof completeness. Track its branch, function and line results separately from the Swift report and from the number of Lean modules checked. See the [joint run report](../TelegramCoreRust/Roadmap/RESULTS.md).

## Reference measurement

At TelegramCore tree `a7449d315b1c19a110b715d5a279b8ea30bf07f6`, 264 Rust tests passed in debug, release and compiled coverage mode using 28 probes. All 62 production modules had hits. The [per-module report](coverage.csv) uses the original module names to identify the corresponding generated C files.

| Generated C | Hit | Total | Coverage |
|---|---:|---:|---:|
| Lines | 66,796 | 227,927 | 29.31% |
| Functions | 1,352 | 8,561 | 15.79% |
| Branches | 6,007 | 15,814 | 37.99% |
| Regions | 13,177 | 40,442 | 32.58% |

Coverage runs use the original 4.36.0 compiler and unoptimized generated code. Review generated helpers separately before attributing a gap to a source decision. Keep the full raw denominator. The ordinary interpreter runs and compiled runs share the same assertions. Each probe projects selected fields, so a pass does not guarantee unobserved side effects or every possible event order.
