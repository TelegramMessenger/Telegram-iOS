#!/bin/zsh
# M7b's reference timeline: TruthTimelineTests with references (TRUTH_TIMELINE_REFS=1), before (TRUTH_TIMELINE_INLINE=1)
# and after on the core path, and on the old path. Usage: m7b-timeline.sh OUTDIR
cd /Users/telegram/build/telegram/telegram-ios-state-sync || exit 1
source ~/.zshrc 2>/dev/null
O=$1; mkdir -p $O
BAZEL=./build-input/bazel-9.2.0-darwin-arm64
spare() {
    local user=$(( $(sysctl -n kern.maxprocperuid) - $(ps -U $(id -un) -o pid= | wc -l | tr -d ' ') ))
    local system=$(( $(sysctl -n kern.maxproc) - $(ps -A -o pid= | wc -l | tr -d ' ') ))
    if [ $user -lt $system ]; then echo $user; else echo $system; fi
}
run() {
    local T=$1 INLINE=$2 FIRST=$3 LAST=$4 SHAPE=$5 NAME=$6
    while [ $(spare) -lt 3050 ]; do sleep 30; done
    $BAZEL test --cache_test_results=no --test_output=errors //submodules/TelegramCore:$T --announce_rc \
        --features=swift.use_global_module_cache --verbose_failures --remote_cache_async --define=buildNumber=10000 \
        --disk_cache="$HOME/telegram-bazel-cache" -c dbg --ios_multi_cpus=sim_arm64 --watchos_cpus=arm64_32 \
        '--@build_bazel_rules_swift//swift:copt="-j"' '--@build_bazel_rules_swift//swift:copt="16"' --test_timeout=3600 \
        --test_env=TRUTH_TIMELINE_SEEDS="$FIRST-$LAST" --test_env=TRUTH_SHAPE="$SHAPE" --test_env=TRUTH_TIMELINE_REFS=1 \
        --test_env=TRUTH_TIMELINE_INLINE=$INLINE --test_filter=TruthTimelineTests > $O/$NAME.bazel.log 2>&1
    echo "$NAME exit $?"
    grep -h "TRUTH timeline" bazel-testlogs/submodules/TelegramCore/$T/test.log > $O/$NAME.txt
    grep -h "TRUTH timeline depth\|TRUTH timeline problems" $O/$NAME.txt
}
run TelegramCoreTestsLeanSyncCore 1 1 100 small core-inline-small
run TelegramCoreTestsLeanSyncCore 0 1 100 small core-small
run TelegramCoreTestsLeanSyncCore 1 1 30 large core-inline-large
run TelegramCoreTestsLeanSyncCore 0 1 30 large core-large
run TelegramCoreTests 0 1 100 small old-small
run TelegramCoreTests 0 1 30 large old-large
