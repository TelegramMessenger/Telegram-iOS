# LeanSyncCoreRust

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

Use `unhit-functions.csv` in the same directory to assign remaining work. Each row identifies an uncalled generated function, its owning Lean module, and the first and last lines of its outer region in the generated C file. The runner checks the row count against LLVM's function totals. The span helps prioritize review. It can include blank lines, overlap other regions and omit branches in partially hit functions, so never add spans to calculate coverage.

For example, symbols containing `instRepr` generally format diagnostic output. Verify those strings independently of transition rules. Keep all compiler helpers in the raw totals, including specializations that the probe compiler may bypass.

Lean can specialize generic definitions inside a probe. Code emitted into the probe is excluded even when the definition lives in SyncCore. Generated C includes compiler helpers and specialized functions. Its percentage measures neither original Lean source lines nor proof completeness. Track its branch, function and line results separately from the Swift report and from the number of Lean modules checked. See the [joint run report](../TelegramCoreRust/Roadmap/RESULTS.md).

The equality, formatting and scheduler test helpers use `@[noinline, nospecialize]` where the compiler could otherwise emit specialized copies in a test binary. The same 388 tests passed in native coverage mode before and after that change. Measured production hits rose from 100,954 to 107,068 lines. The difference is due to code placement. No additional behavior cases were introduced in that comparison.

The three scheduler probes apply a local Lean reducibility attribute to `State.step` and `State.stepAll`. This keeps calls in the instrumented production library. With identical inputs and expectations, the 429-test suite measured 1,724 scheduler lines before this change and 5,874 after it. The other 61 module reports were identical. These 4,150 additional hits reflect where the code ran.

A separate control reran the 545 Rust tests from `e7d3bd21` with typed generic helpers for ChannelEdges, OutboxEdges, SyncEdges and WriteEdges. Passing the generated `ctorElim` function as a value keeps its production implementation visible to LLVM. The original run covered 154,669 lines and the control covered 155,485. The 816-line increase came from the helper change. In the same instrumented build, adding 33 tests covered another 2,340 lines.

## Reference measurement

At TelegramCore tree `a7449d315b1c19a110b715d5a279b8ea30bf07f6`, all 1,287 Rust tests passed in compiled coverage mode using 148 probes, and again in release mode against the Lean interpreter. All 62 production modules had hits. The [per-module report](coverage.csv) uses the original module names to identify the corresponding generated C files.

| Generated C | Hit | Total | Coverage |
|---|---:|---:|---:|
| Lines | 196,070 | 227,927 | 86.02% |
| Functions | 5,480 | 8,561 | 64.01% |
| Branches | 14,860 | 15,814 | 93.97% |
| Regions | 33,325 | 40,442 | 82.40% |

The [coverage audit](coverage-audit.md) sorts every unhit line. It found compiler helpers, reference-count paths and checks that cannot fail, and no reachable decision.

Coverage runs use the original 4.36.0 compiler and unoptimized generated code. Review generated helpers separately before attributing a gap to a source decision. Keep the full raw denominator. The ordinary interpreter runs and compiled runs share the same assertions. Each probe projects selected fields, so a pass does not guarantee unobserved side effects or every possible event order.
