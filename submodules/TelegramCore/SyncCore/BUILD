load("@lean_stdlib_modules//:modules.bzl", "LEAN_STDLIB_ROOTS")
load("@bazel_skylib//rules:build_test.bzl", "build_test")
load("@rules_cc//cc:cc_binary.bzl", "cc_binary")
load("@rules_cc//cc:cc_library.bzl", "cc_library")
load("@rules_cc//cc:cc_test.bzl", "cc_test")
load("@rules_cc//cc:objc_library.bzl", "objc_library")
load("@rules_shell//shell:sh_test.bzl", "sh_test")
load("//build-system/lean:lean.bzl", "LEAN_C_COPTS", "lean_bindings", "lean_library", "lean_proof_check", "lean_shaker")

# The Lean sync core (docs/superpowers/specs/2026-10-26-lean-sync-core-design.md; CLAUDE.md beside this file).
# Modules under SyncCore/ and the generated SyncCoreExport are linked into the app; Proofs/, Bindings/ and Tools/
# never are.

LINKED_IMPORTS = [
    "Init",
    "Std.Data.HashMap",
    "Std.Data.HashSet",
    "SyncCore",
]

lean_library(
    name = "SyncCoreLean",
    srcs = [
        "SyncCore/Sequence.lean",
        "SyncCore/Core.lean",
        "SyncCore/Smoke.lean",
        "SyncCore/Types.lean",
        "SyncCore/Account/Boundary.lean",
        "SyncCore/Account/Sequencing.lean",
        "SyncCore/Account/Step.lean",
        "SyncCore/Account/Host.lean",
        "SyncCore/Channels/Boundary.lean",
        "SyncCore/Channels/Step.lean",
        "SyncCore/Channels/Host.lean",
        "SyncCore/ChatList/Boundary.lean",
        "SyncCore/ChatList/Step.lean",
        "SyncCore/ChatList/Host.lean",
        "SyncCore/History/Boundary.lean",
        "SyncCore/History/Step.lean",
        "SyncCore/History/Host.lean",
        "SyncCore/TopicList/Boundary.lean",
        "SyncCore/TopicList/Step.lean",
        "SyncCore/TopicList/Host.lean",
        "SyncCore/ReadState/Boundary.lean",
        "SyncCore/ReadState/Step.lean",
        "SyncCore/ReadState/Host.lean",
        "SyncCore/Outbox/Boundary.lean",
        "SyncCore/Outbox/Step.lean",
        "SyncCore/Outbox/Host.lean",
        "SyncCore/Priority/Boundary.lean",
        "SyncCore/Priority/Step.lean",
        "SyncCore/Priority/Hold.lean",
        "SyncCore/Priority/Host.lean",
        "SyncCore/Refs/Boundary.lean",
        "SyncCore/Refs/Step.lean",
        "SyncCore/Refs/Host.lean",
        "SyncCore/Refresh/Boundary.lean",
        "SyncCore/Refresh/Step.lean",
        "SyncCore/Refresh/Host.lean",
        "SyncCore/Counters/Boundary.lean",
        "SyncCore/Counters/Step.lean",
        "SyncCore/Counters/Host.lean",
        "SyncCore/Sync.lean",
    ],
    allowed_imports = LINKED_IMPORTS,
    stdlib_modules = "//build-system/lean:lean_stdlib_modules_txt",
)

# The truth server's model (Model/, docs in CLAUDE.md): never linked into the app, linked into TelegramCoreTests. It
# initializes the standard library in full (no stdlib_modules), a cost only the tests pay. Not testonly, because the
# world theorems (`ModelProofsCheck`) gate the app's build and read its .oleans; private to this package, and every
# target that compiles or links its C (`SyncModelC` and what holds it) is testonly, so the app links nothing of it.
lean_library(
    name = "SyncModelLean",
    srcs = [
        "Model/Wire.lean",
        "Model/Server.lean",
        "Model/Answers.lean",
        "Model/Translate.lean",
        "Model/Store.lean",
        "Model/World.lean",
        "Model/ChannelCost.lean",
        "Model/Bound.lean",
        "Model/Run.lean",
        "Model/ChatListWorld.lean",
        "Model/TopicListWorld.lean",
        "Model/HistoryWorld.lean",
        "Model/ReadStateWorld.lean",
        "Model/OutboxWorld.lean",
        "Model/PriorityWorld.lean",
        "Model/RefsWorld.lean",
        "Model/RefreshWorld.lean",
        "Model/LaunchGate.lean",
        "Model/ResetWrite.lean",
        "Model/CounterIndex.lean",
        "Model/CounterWorld.lean",
    ],
    allowed_imports = LINKED_IMPORTS + ["Model"],
    visibility = ["//visibility:private"],
    deps = [":SyncCoreLean"],
)

lean_library(
    name = "ModelLeanTestsLean",
    testonly = True,
    srcs = [
        "Model/Tests/ServerTests.lean",
        "Model/Tests/AnswerTests.lean",
        "Model/Tests/StoreTests.lean",
        "Model/Tests/WorldTests.lean",
        "Model/Tests/ChatListWorldTests.lean",
        "Model/Tests/TopicListWorldTests.lean",
        "Model/Tests/HistoryWorldTests.lean",
        "Model/Tests/ReadStateWorldTests.lean",
        "Model/Tests/OutboxWorldTests.lean",
        "Model/Tests/PriorityWorldTests.lean",
        "Model/Tests/RefsWorldTests.lean",
        "Model/Tests/RefreshWorldTests.lean",
        "Model/Tests/LaunchGateTests.lean",
        "Model/Tests/CounterIndexTests.lean",
        "Model/Tests/CounterWorldTests.lean",
    ],
    emit_c = False,
    deps = [":SyncModelLean"],
)

# Building the test modules runs their `#guard`s: a false one fails the build.
build_test(
    name = "ModelLeanTests",
    targets = [":ModelLeanTestsLean"],
)

# The core's `#guard` tests (SyncCore/Tests/): building them runs them, a false one fails the build.
lean_library(
    name = "SyncCoreLeanTestsLean",
    testonly = True,
    srcs = [
        "SyncCore/Tests/SequencingTests.lean",
        "SyncCore/Tests/AccountTests.lean",
        "SyncCore/Tests/ChannelTests.lean",
        "SyncCore/Tests/ChatListTests.lean",
        "SyncCore/Tests/HistoryTests.lean",
        "SyncCore/Tests/TopicListTests.lean",
        "SyncCore/Tests/ReadStateTests.lean",
        "SyncCore/Tests/OutboxTests.lean",
        "SyncCore/Tests/PriorityTests.lean",
        "SyncCore/Tests/RefsTests.lean",
        "SyncCore/Tests/CountersTests.lean",
        "SyncCore/Tests/RefreshTests.lean",
    ],
    emit_c = False,
    deps = [":SyncCoreLean"],
)

build_test(
    name = "SyncCoreLeanTests",
    targets = [":SyncCoreLeanTestsLean"],
)

# `Proofs/Account/Step.lean` (and Extension.lean) are listed here and in `ModelProofsCheck` on purpose: a proof check
# elaborates its own sources and takes no other check's (M1b-5).
lean_proof_check(
    name = "SyncCoreProofsCheck",
    srcs = [
        "Proofs/Sequence.lean",
        "Proofs/Account/Step.lean",
        "Proofs/Account/Extension.lean",
        "Proofs/Channels/Step.lean",
        "Proofs/Channels/Fresh.lean",
        "Proofs/Channels/Plans.lean",
        "Proofs/Priority/Machine.lean",
        "Proofs/Refs/Machine.lean",
        "Proofs/Refresh/Machine.lean",
        "Proofs/Counters/Machine.lean",
    ],
    checker = "Tools/AxiomCheck.lean",
    trailing = "Proofs/Trailing.txt",
    deps = [":SyncCoreLean"],
)

# Theorems about the world (Model/): an input of the app's build (a gate of `SyncCoreBindings`, M8a), so a change that
# breaks one does not build. A changed proof set re-checks in about 3 minutes, an unchanged one is cached. It lists
# `Proofs/Account/Step.lean` and Extension.lean again, as `SyncCoreProofsCheck` does, on purpose (M1b-5).
# `ModelProofsTest` runs it in `Make.py test --suite sync` too.
lean_proof_check(
    name = "ModelProofsCheck",
    srcs = [
        "Proofs/World/ServerLaws.lean",
        "Proofs/World/Commit.lean",
        "Proofs/World/Chats.lean",
        "Proofs/World/Holes.lean",
        "Proofs/World/Reset.lean",
        "Proofs/World/ChannelLaws.lean",
        "Proofs/World/ChannelCommit.lean",
        "Proofs/Account/Extension.lean",
        "Proofs/Account/ReplyBound.lean",
        "Proofs/Account/Step.lean",
        "Proofs/Account/ExtensionWF.lean",
        "Proofs/World/Invariant.lean",
        "Proofs/Channels/Plans.lean",
        "Proofs/World/ChannelInvariant.lean",
        "Proofs/World/Safety.lean",
        "Proofs/World/ChannelSafety.lean",
        "Proofs/World/FirstLaunch.lean",
        "Proofs/World/LivenessInvariant.lean",
        "Proofs/World/LivenessCover.lean",
        "Proofs/World/LivenessCore.lean",
        "Proofs/World/LivenessRows.lean",
        "Proofs/Account/ReplyQ.lean",
        "Proofs/World/LivenessStep.lean",
        "Proofs/World/LivenessExt.lean",
        "Proofs/World/LivenessMeasure.lean",
        "Proofs/World/OneRoundTrip.lean",
        "Proofs/Channels/Live.lean",
        "Proofs/Channels/Emit.lean",
        "Proofs/World/ChannelLiveness.lean",
        "Proofs/World/ChannelLatent.lean",
        "Proofs/World/AccountLatent.lean",
        "Proofs/Channels/Watch.lean",
        "Proofs/Channels/Keeps.lean",
        "Proofs/Channels/Fresh.lean",
        "Proofs/Channels/Sorted.lean",
        "Proofs/World/ChannelMeasure.lean",
        "Proofs/World/ChannelBound.lean",
        "Proofs/World/ChannelCost.lean",
        "Proofs/World/ChannelServer.lean",
        "Proofs/World/ChannelDecrease.lean",
        "Proofs/World/ChannelDelta.lean",
        "Proofs/World/Liveness.lean",
        "Proofs/ChatList/Order.lean",
        "Proofs/ChatList/Safety.lean",
        "Proofs/ChatList/Machine.lean",
        "Proofs/ChatList/Live.lean",
        "Proofs/ChatList/Link.lean",
        "Proofs/ChatList/Measure.lean",
        "Proofs/ChatList/Liveness.lean",
        "Proofs/TopicList/Machine.lean",
        "Proofs/TopicList/Order.lean",
        "Proofs/TopicList/Safety.lean",
        "Proofs/TopicList/Coverage.lean",
        "Proofs/TopicList/Live.lean",
        "Proofs/TopicList/Liveness.lean",
        "Proofs/History/Window.lean",
        "Proofs/History/Confirm.lean",
        "Proofs/History/Safety.lean",
        "Proofs/History/Spaces.lean",
        "Proofs/History/Machine.lean",
        "Proofs/History/Live.lean",
        "Proofs/History/Liveness.lean",
        "Proofs/History/Revalidation.lean",
        "Proofs/History/Views.lean",
        "Proofs/ReadState/Machine.lean",
        "Proofs/ReadState/Safety.lean",
        "Proofs/ReadState/Live.lean",
        "Proofs/ReadState/Liveness.lean",
        "Proofs/Outbox/Machine.lean",
        "Proofs/Outbox/Safety.lean",
        "Proofs/Outbox/Live.lean",
        "Proofs/Outbox/Liveness.lean",
        "Proofs/Priority/Machine.lean",
        "Proofs/Priority/Safety.lean",
        "Proofs/Priority/Liveness.lean",
        "Proofs/Refs/Machine.lean",
        "Proofs/Refs/Safety.lean",
        "Proofs/Refs/Live.lean",
        "Proofs/Refs/Liveness.lean",
        "Proofs/Refresh/Machine.lean",
        "Proofs/Refresh/Safety.lean",
        "Proofs/Refresh/Live.lean",
        "Proofs/Refresh/Liveness.lean",
        "Proofs/Refresh/Stall.lean",
        "Proofs/LaunchGate/Safety.lean",
        "Proofs/Counters/Machine.lean",
        "Proofs/Counters/Index.lean",
        "Proofs/Counters/Safety.lean",
        "Proofs/Counters/Base.lean",
        "Proofs/Counters/Live.lean",
        "Proofs/Counters/LiveWorld.lean",
        "Proofs/Counters/Liveness.lean",
        "Proofs/Counters/ReadAlls.lean",
        "Proofs/Counters/Rows.lean",
        "Proofs/Counters/Agree.lean",
        "Proofs/Counters/Exact.lean",
        "Proofs/Counters/Theorems.lean",
    ],
    checker = "Tools/AxiomCheck.lean",
    trailing = "Proofs/Trailing.txt",
    deps = [":SyncModelLean"],
)

build_test(
    name = "ModelProofsTest",
    targets = [":ModelProofsCheck"],
)

# The bindings generator and the spec (build tools, never linked).
lean_library(
    name = "BindingsLean",
    srcs = [
        "Bindings/Generator.lean",
        "Bindings/Spec.lean",
    ],
    emit_c = False,
    uses_compiler = True,
    deps = [":SyncCoreLean"],
)

# No build succeeds with a failing proof: the generation waits for both proof checks, the machines' and the world's.
lean_bindings(
    name = "SyncCoreBindings",
    lib = ":BindingsLean",
    main = "Bindings/Main.lean",
    gates = [
        ":SyncCoreProofsCheck",
        ":ModelProofsCheck",
    ],
)

# The generator's fixture (never linked into the app): the types the core's spec does not use yet, through a spec of
# its own (Bindings/tests/Fixture.lean, FixtureSpec.lean).
lean_library(
    name = "BindingsFixtureLean",
    testonly = True,
    srcs = ["Bindings/tests/Fixture.lean"],
    root = "Bindings/tests",
)

lean_library(
    name = "BindingsFixtureSpecLean",
    testonly = True,
    srcs = ["Bindings/tests/FixtureSpec.lean"],
    root = "Bindings/tests",
    emit_c = False,
    uses_compiler = True,
    deps = [
        ":BindingsFixtureLean",
        ":BindingsLean",
    ],
)

lean_bindings(
    name = "BindingsFixture",
    testonly = True,
    lib = ":BindingsFixtureSpecLean",
    main = "Bindings/Main.lean",
    spec_module = "FixtureSpec",
    spec = "BindingsFixture.spec",
    export_module = "BindingsFixtureExport",
    c_name = "BindingsFixtureBindings",
)

filegroup(
    name = "BindingsFixtureExportSource",
    testonly = True,
    srcs = [":BindingsFixture"],
    output_group = "lean",
)

filegroup(
    name = "BindingsFixtureCSource",
    testonly = True,
    srcs = [":BindingsFixture"],
    output_group = "c",
)

filegroup(
    name = "BindingsFixtureHeader",
    testonly = True,
    srcs = [":BindingsFixture"],
    output_group = "header",
)

lean_library(
    name = "BindingsFixtureExportLean",
    testonly = True,
    srcs = [":BindingsFixtureExportSource"],
    root = "BindingsFixture",
    deps = [":BindingsFixtureLean"],
)

cc_library(
    name = "BindingsFixtureC",
    testonly = True,
    srcs = [
        ":BindingsFixtureCSource",
        ":BindingsFixtureExportLean",
        ":BindingsFixtureLean",
    ],
    hdrs = [":BindingsFixtureHeader"],
    includes = ["BindingsFixture"],
    copts = LEAN_C_COPTS,
    deps = [
        "//build-system/lean:lean_stdlib",
        "//third-party/lean-runtime:lean_runtime",
    ],
)

cc_test(
    name = "BindingsFixtureTests",
    srcs = ["Host/tests/bindings_fixture_test.c"],
    deps = [":BindingsFixtureC"],
)

# The generator's own checks (Bindings/tests/GeneratorTests.lean): building the module runs them, a failing one fails
# the build (two spec'd types with one Swift name).
lean_library(
    name = "BindingsGeneratorTestsLean",
    testonly = True,
    srcs = ["Bindings/tests/GeneratorTests.lean"],
    root = "Bindings/tests",
    emit_c = False,
    uses_compiler = True,
    deps = [
        ":BindingsFixtureLean",
        ":BindingsLean",
    ],
)

build_test(
    name = "BindingsGeneratorTests",
    targets = [":BindingsGeneratorTestsLean"],
)

filegroup(
    name = "SyncCoreExportSource",
    srcs = [":SyncCoreBindings"],
    output_group = "lean",
)

filegroup(
    name = "SyncCoreBindingsCSource",
    srcs = [":SyncCoreBindings"],
    output_group = "c",
)

filegroup(
    name = "SyncCoreBindingsHeader",
    srcs = [":SyncCoreBindings"],
    output_group = "header",
)

filegroup(
    name = "SyncCoreBindingsSwift",
    srcs = [":SyncCoreBindings"],
    output_group = "swift",
    visibility = ["//submodules/TelegramCore:__pkg__"],
)

# The model server's bindings, for TelegramCoreTests only (Bindings/ModelSpec.lean).
# Module `ModelSpec` (root Bindings/): Lean finds a top-level module name in the first LEAN_PATH root that has its
# directory, so a second library cannot add modules under `Bindings`.
lean_library(
    name = "ModelBindingsLean",
    testonly = True,
    srcs = ["Bindings/ModelSpec.lean"],
    root = "Bindings",
    emit_c = False,
    uses_compiler = True,
    deps = [
        ":BindingsLean",
        ":SyncModelLean",
    ],
)

lean_bindings(
    name = "SyncModelBindings",
    testonly = True,
    lib = ":ModelBindingsLean",
    main = "Bindings/Main.lean",
    spec_module = "ModelSpec",
    spec = "Bindings.modelSpec",
    export_module = "SyncModelExport",
    c_name = "SyncModelBindings",
)

filegroup(
    name = "SyncModelExportSource",
    testonly = True,
    srcs = [":SyncModelBindings"],
    output_group = "lean",
)

filegroup(
    name = "SyncModelBindingsCSource",
    testonly = True,
    srcs = [":SyncModelBindings"],
    output_group = "c",
)

filegroup(
    name = "SyncModelBindingsHeader",
    testonly = True,
    srcs = [":SyncModelBindings"],
    output_group = "header",
)

filegroup(
    name = "SyncModelBindingsSwift",
    testonly = True,
    srcs = [":SyncModelBindings"],
    output_group = "swift",
    visibility = ["//submodules/TelegramCore:__pkg__"],
)

lean_library(
    name = "SyncModelExportLean",
    testonly = True,
    srcs = [":SyncModelExportSource"],
    root = "SyncModelBindings",
    deps = [":SyncModelLean"],
)

cc_library(
    name = "SyncModelC",
    testonly = True,
    srcs = [
        ":SyncModelBindingsCSource",
        ":SyncModelExportLean",
        ":SyncModelLean",
        "Host/lean_sync_model_host.c",
    ],
    hdrs = [
        ":SyncModelBindingsHeader",
        "Host/lean_sync_model_host.h",
    ],
    includes = [
        "Host",
        "SyncModelBindings",
    ],
    copts = LEAN_C_COPTS,
    deps = [":SyncCoreC"],
)

# The C module the model's generated Swift imports (beside LeanSyncCoreC, whose host functions it calls).
objc_library(
    name = "LeanSyncModelC",
    testonly = True,
    module_name = "LeanSyncModelC",
    enable_modules = True,
    hdrs = [
        ":SyncModelBindingsHeader",
        "Host/lean_sync_model_host.h",
    ],
    includes = [
        "Host",
        "SyncModelBindings",
    ],
    deps = [":SyncModelC"],
    visibility = ["//submodules/TelegramCore:__pkg__"],
)

lean_library(
    name = "SyncCoreExportLean",
    srcs = [":SyncCoreExportSource"],
    root = "SyncCoreBindings",
    allowed_imports = LINKED_IMPORTS,
    stdlib_modules = "//build-system/lean:lean_stdlib_modules_txt",
    deps = [":SyncCoreLean"],
)

lean_shaker(
    name = "SyncCoreShaken",
    lib = ":SyncCoreExportLean",
    runtime_exports = "//third-party/lean-runtime:runtime_lean_exports.txt",
    shaker = "Tools/Shaker.lean",
    stdlib_roots = LEAN_STDLIB_ROOTS,
)

filegroup(
    name = "SyncCoreShakenInit",
    srcs = [":SyncCoreShaken"],
    output_group = "init_c",
)

filegroup(
    name = "SyncCoreShakenEager",
    srcs = [":SyncCoreShaken"],
    output_group = "eager_globals",
)

cc_library(
    name = "SyncCoreC",
    srcs = [
        ":SyncCoreLean",
        ":SyncCoreExportLean",
        ":SyncCoreBindingsCSource",
        ":SyncCoreShakenInit",
        "Host/lean_sync_core_host.c",
    ],
    hdrs = [
        ":SyncCoreBindingsHeader",
        "Host/lean_sync_core_host.h",
    ],
    includes = [
        "Host",
        "SyncCoreBindings",
    ],
    copts = LEAN_C_COPTS,
    deps = [
        "//build-system/lean:lean_stdlib",
        "//third-party/lean-runtime:lean_runtime",
    ],
    visibility = ["//visibility:public"],
)

# The module TelegramCore imports (`internal import LeanSyncCoreC`): the generated C API and the host API. It lists
# the budget gate's header, so building it runs the budget and linker check.
objc_library(
    name = "LeanSyncCoreC",
    module_name = "LeanSyncCoreC",
    enable_modules = True,
    hdrs = [
        ":SyncCoreBindingsHeader",
        ":SyncCoreBudgetGate",
        "Host/lean_sync_core_host.h",
    ],
    includes = [
        "Host",
        "SyncCoreBindings",
    ],
    deps = [":SyncCoreC"],
    visibility = ["//submodules/TelegramCore:__pkg__"],
)

sh_test(
    name = "EagerAgreementTest",
    srcs = ["//build-system/lean:run_python.sh"],
    args = [
        "$(rootpath Tools/check_eager_agreement.py)",
        "$(rootpath :SyncCoreShaken_names)",
    ],
    data = [
        "Tools/check_eager_agreement.py",
        ":SyncCoreShaken_names",
    ],
)

# The shaker follows partial applications: a fixture (never linked) reaching a standard-library constant only
# through a `pap` (Tools/tests/PapFixture.lean).
lean_library(
    name = "ShakerPapFixtureLean",
    srcs = ["Tools/tests/PapFixture.lean"],
    root = "Tools/tests",
    emit_c = False,
)

lean_shaker(
    name = "ShakerPapFixtureShaken",
    lib = ":ShakerPapFixtureLean",
    runtime_exports = "//third-party/lean-runtime:runtime_lean_exports.txt",
    shaker = "Tools/Shaker.lean",
    check_names = False,
)

filegroup(
    name = "ShakerPapFixtureEager",
    srcs = [":ShakerPapFixtureShaken"],
    output_group = "eager_globals",
)

sh_test(
    name = "ShakerPapFixtureTest",
    srcs = ["//build-system/lean:run_python.sh"],
    args = [
        "$(rootpath Tools/check_shaker_selects.py)",
        "$(rootpath :ShakerPapFixtureEager)",
        "l_ByteArray_empty",
    ],
    data = [
        "Tools/check_shaker_selects.py",
        ":ShakerPapFixtureEager",
    ],
)

cc_test(
    name = "SyncCoreBindingsSmokeTests",
    srcs = ["Host/tests/bindings_smoke_test.c"],
    deps = [":SyncCoreC"],
)

cc_test(
    name = "SyncCoreHandleThreadTests",
    srcs = ["Host/tests/handle_thread_test.c"],
    deps = [":SyncCoreC"],
)

sh_test(
    name = "SyncCoreBudgetTest",
    srcs = ["//build-system/lean:run_python.sh"],
    args = [
        "$(rootpath Budget/check_budget.py)",
        "--probe",
        "$(rootpath :probe)",
        "--baseline",
        "$(rootpath :baseline)",
        "--eager",
        "$(rootpath :SyncCoreShakenEager)",
        "--header",
        "$(rootpath :SyncCoreBindingsHeader)",
    ],
    data = [
        "Budget/check_budget.py",
        ":SyncCoreBindingsHeader",
        ":SyncCoreShakenEager",
        ":baseline",
        ":probe",
    ],
)

# The budget (design section 11) and the shaker checked against the linker, on the host: Budget/check_budget.py.
cc_binary(
    name = "probe",
    srcs = ["Budget/probe.c"],
    linkopts = ["-Wl,-dead_strip"],
    deps = [":SyncCoreC"],
)

cc_binary(
    name = "baseline",
    srcs = ["Budget/baseline.c"],
    linkopts = ["-Wl,-dead_strip"],
)

# The same checks without the start-up time, as a build step: LeanSyncCoreC lists this header, so every app build
# (CI's included) enforces the budget and the shaker's agreement with the linker. It builds the probe for the exec
# platform: on a clean build that compiles the core and the standard library's C once more (cached afterwards).
genrule(
    name = "SyncCoreBudgetGate",
    srcs = [
        "Budget/check_budget.py",
        ":SyncCoreBindingsHeader",
        ":SyncCoreShakenEager",
    ],
    outs = ["sync_core_budget_gate.h"],
    tools = [
        ":baseline",
        ":probe",
    ],
    cmd = "python3 $(location Budget/check_budget.py) --probe $(execpath :probe) --baseline $(execpath :baseline) " +
          "--eager $(location :SyncCoreShakenEager) --header $(location :SyncCoreBindingsHeader) " +
          "--deterministic --out $@",
)
