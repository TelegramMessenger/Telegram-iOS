load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@build_bazel_rules_apple//apple:ios.bzl", "ios_unit_test")
load("@build_bazel_rules_apple//apple/testing/default_runner:ios_test_runner.bzl", "ios_test_runner")

swift_library(
    name = "TelegramCore",
    module_name = "TelegramCore",
    # Sources/**/SwiftPMGenerated holds the SwiftPM copy of the Lean core's Swift bindings
    # (SyncCore/generate-swiftpm.sh); Bazel uses the copy it generates itself.
    srcs = glob(
        ["Sources/**/*.swift"],
        exclude = ["Sources/**/SwiftPMGenerated/**"],
    ) + ["//submodules/TelegramCore/SyncCore:SyncCoreBindingsSwift"],
    copts = [
        "-warnings-as-errors",
        "-DTELEGRAM_NEWS_FEED_API",
        "-DTELEGRAM_BOT_PROFILE_WIDGET_API",
        "-DTELEGRAM_AGENT_API",
        "-DTELEGRAM_PAGE_BLOCK_GROUP_API",
    ],
    deps = [
        "//submodules/TelegramCore/SyncCore:LeanSyncCoreC",
        "//submodules/TelegramApi:TelegramApi",
        "//submodules/MTProtoRustEngine/Primitives:NetworkPrimitives",
        "//submodules/MediaPreuploadRegistry:MediaPreuploadRegistry",
        "//submodules/SimBindRules:SimBindRules",
        "//submodules/WebProxyTransport:WebProxyTransport",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/Postbox:Postbox",
        "//submodules/CloudData:CloudData",
        "//submodules/EncryptionProvider:EncryptionProvider",
        "//submodules/CryptoUtils:CryptoUtils",
        "//submodules/NetworkLogging:NetworkLogging",
        "//submodules/Reachability:Reachability",
        "//submodules/ManagedFile:ManagedFile",
        "//submodules/Utils/RangeSet:RangeSet",
        "//submodules/Utils/DarwinDirStat",
        "//submodules/Emoji",
        "//submodules/TelegramCore/FlatBuffers",
        "//submodules/TelegramCore/FlatSerialization",
        "//submodules/MurMurHash32",
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_library(
    name = "TelegramCoreTestsLib",
    testonly = True,
    srcs = glob([
        "Tests/**/*.swift",
    ]) + ["//submodules/TelegramCore/SyncCore:SyncModelBindingsSwift"],
    copts = [
        "-DTELEGRAM_NEWS_FEED_API",
        "-DTELEGRAM_BOT_PROFILE_WIDGET_API",
        "-DTELEGRAM_AGENT_API",
        "-DTELEGRAM_PAGE_BLOCK_GROUP_API",
    ],
    deps = [
        ":TelegramCore",
        # The Lean model server (SyncCore/Model/), for ServerModelDifferentialTests.
        "//submodules/TelegramCore/SyncCore:LeanSyncCoreC",
        "//submodules/TelegramCore/SyncCore:LeanSyncModelC",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/TelegramApi:TelegramApi",
        "//submodules/Utils/RangeSet:RangeSet",
        "//submodules/MTProtoRustEngine/Primitives:NetworkPrimitives",
        "//submodules/Postbox:Postbox",
        "//submodules/WebProxyTransport:WebProxyTransport",
        "//submodules/SimBindRules:SimBindRules",
        # InstantPageButtonLinkStyleTests round-trips through the flatc-generated TelegramCore_* types.
        "//submodules/TelegramCore/FlatBuffers",
        "//submodules/TelegramCore/FlatSerialization",
    ],
)

ios_test_runner(
    name = "TelegramCoreTestRunner",
    device_type = "iPhone 17",
    os_version = "26.5",
)

# With the truth sessions' outbox steps on (M6b) the suites run about 13 minutes (old path) and over 15 (core path:
# TruthFlipTests' 200 default seeds alone take 9), past a long test's 900 s: eternal (3600 s). No POSTBOX_INDEX_RULES:
# every Postbox the fixtures open runs the app's default index rules, the proved Lean index's (StateSyncFixture). The
# history writes are the proved Lean's (`ProvedHistoryWrites.lean`, `PROVED_HISTORY_WRITES`, read by StateSyncFixture):
# here and on the one machine `.lean`, on the core path `.checked`, with the Swift index `.swift` (phase C4b.1).
ios_unit_test(
    name = "TelegramCoreTests",
    timeout = "eternal",
    minimum_os_version = "15.0",
    runner = ":TelegramCoreTestRunner",
    env = {
        "PROVED_HISTORY_WRITES": "lean",
    },
    deps = [
        ":TelegramCoreTestsLib",
    ],
    visibility = [
        "//visibility:public",
    ],
)

# The three variants below set TELEGRAM_CORE_TESTS_VARIANT: a class that reads none of their switches skips itself
# there and runs on TelegramCoreTests only (ReadMetricsContractTests: the News read metrics on real timers, about
# 8 minutes). Not `test_filter = "-Class"`: these are logic tests (no test host), whose runner ignores skips.

# The same tests with every AccountStateManager on the Lean sync core's path (`useLeanSyncCore`, read from
# LEAN_SYNC_CORE by StateSyncFixture and the tests that build a manager themselves; LeanSyncCoreHostTests run only
# here). docs/superpowers/plans/2026-10-27-lean-sync-core-m2a/run-core-tests.sh runs it by class. Every Postbox the
# fixtures open runs Postbox's Swift index rules checked against the proved Lean index's decisions
# (`PostboxIndexRules.checked`, `POSTBOX_INDEX_RULES`; a difference is an assertionFailure), here and on the one machine.
ios_unit_test(
    name = "TelegramCoreTestsLeanSyncCore",
    timeout = "eternal",
    minimum_os_version = "15.0",
    runner = ":TelegramCoreTestRunner",
    env = {
        "LEAN_SYNC_CORE": "1",
        "POSTBOX_INDEX_RULES": "checked",
        "PROVED_HISTORY_WRITES": "checked",
        "TELEGRAM_CORE_TESTS_VARIANT": "1",
    },
    deps = [
        ":TelegramCoreTestsLib",
    ],
)

# The same tests on the one machine's host (`ios_lean_sync_core` 2, `SyncCoreHost2`; the one machine's phase B): the
# core path's environment, every gate on `LEAN_SYNC_CORE` as there, and StateSyncFixture builds every manager on the one
# machine (`LEAN_SYNC_ONE_MACHINE`). One class: `Make.py test --target //submodules/TelegramCore:TelegramCoreTestsOneMachine
# --testFilter <Class>`.
ios_unit_test(
    name = "TelegramCoreTestsOneMachine",
    timeout = "eternal",
    minimum_os_version = "15.0",
    runner = ":TelegramCoreTestRunner",
    env = {
        "LEAN_SYNC_CORE": "1",
        "LEAN_SYNC_ONE_MACHINE": "1",
        "POSTBOX_INDEX_RULES": "checked",
        "PROVED_HISTORY_WRITES": "lean",
        "TELEGRAM_CORE_TESTS_VARIANT": "1",
    },
    deps = [
        ":TelegramCoreTestsLib",
    ],
)

# The same tests with every Postbox the fixtures open on Postbox's Swift index rules (`PostboxIndexRules.swift`, what the
# server's killswitch and Debug Settings choose; StateSyncFixture reads `POSTBOX_INDEX_RULES`), on the old sync path:
# its result is `TelegramCoreTests`', which runs the app's default, the proved Lean index (C4a). Kept as long as the Swift
# rules, which go one release after the default flipped (docs/state-sync.md, rule 31). One class: `Make.py test --target
# //submodules/TelegramCore:TelegramCoreTestsSwiftIndex --testFilter <Class>`.
ios_unit_test(
    name = "TelegramCoreTestsSwiftIndex",
    timeout = "eternal",
    minimum_os_version = "15.0",
    runner = ":TelegramCoreTestRunner",
    env = {
        "POSTBOX_INDEX_RULES": "swift",
        "PROVED_HISTORY_WRITES": "swift",
        "TELEGRAM_CORE_TESTS_VARIANT": "1",
    },
    deps = [
        ":TelegramCoreTestsLib",
    ],
)

# The benchmarks (`TELEGRAM_CORE_BENCHMARK=1`): skipped elsewhere, run here, built release for numbers that mean
# something (`Make.py test --testConfiguration release_sim_arm64 --target //submodules/TelegramCore:TelegramCoreBenchmarks
# --testFilter ProvedHistoryWritesBenchmarkTests`).
ios_unit_test(
    name = "TelegramCoreBenchmarks",
    timeout = "eternal",
    minimum_os_version = "15.0",
    runner = ":TelegramCoreTestRunner",
    env = {
        "TELEGRAM_CORE_BENCHMARK": "1",
        "TELEGRAM_CORE_TESTS_VARIANT": "1",
    },
    tags = [
        "manual",
    ],
    deps = [
        ":TelegramCoreTestsLib",
    ],
)
