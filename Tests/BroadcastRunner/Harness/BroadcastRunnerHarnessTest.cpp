// The harness's listener chain: the audio core's audio reaches the testbench's detector while the listener's engine
// idles in `none`, and the promotion connects the engine over WebRTC.
// Run: ./build-input/bazel-9.2.0-darwin-arm64 test //Tests/BroadcastRunner:harness_test --test_output=errors

#include "BroadcastRunnerHarness.h"

#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <fstream>
#include <string>
#include <thread>
#include <vector>

#include "third-party/json11.hpp"

namespace {

int g_failures = 0;

#define CHECK_TRUE(cond)                                                  \
    do {                                                                  \
        if (!(cond)) {                                                    \
            std::printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);   \
            g_failures++;                                                 \
        }                                                                 \
    } while (0)

void sleepMs(int ms) {
    std::this_thread::sleep_for(std::chrono::milliseconds(ms));
}

std::atomic<bool> g_connected{false};

void onRtcConnected(void *, bool isConnected) {
    if (isConnected) {
        g_connected = true;
    }
}

} // namespace

int main() {
    const char *fixtures = "submodules/TgVoipWebrtc/tgcalls/tools/go_sfu/testdata/broadcast";
    BroadcastRunnerConfig config = {"handoff", "wifi", "", fixtures, 300, true};
    BroadcastRunnerHarnessRef harness = BroadcastRunnerHarnessCreate(&config);
    CHECK_TRUE(harness != nullptr);
    if (!harness) {
        return 1;
    }
    const int64_t startMs = BroadcastRunnerHarnessStart(harness);
    CHECK_TRUE(startMs > 0);
    BroadcastAudioCoreRef core = BroadcastRunnerHarnessAudioCore(harness);
    CHECK_TRUE(core != nullptr);
    if (!core) {
        return 1;
    }

    // One second of a 2300 Hz tone through the core, played from now: what the player hands it.
    std::vector<int16_t> tone(48000);
    for (size_t i = 0; i < tone.size(); i++) {
        tone[i] = (int16_t)(3000.0 * std::sin(2.0 * M_PI * 2300.0 * (double)i / 48000.0));
    }
    const uint32_t ssrcs[] = {7};
    const int16_t *samples[] = {tone.data()};
    const size_t counts[] = {tone.size()};
    CHECK_TRUE(BroadcastAudioCoreEnqueueSegment(core, 1000, ssrcs, samples, counts, nullptr, 1));
    CHECK_TRUE(BroadcastAudioCorePlay(core, 1000, BroadcastAudioCoreNow(core), 0));
    BroadcastAudioCoreSetActive(core, true);
    sleepMs(1200);
    const int heard = BroadcastRunnerHarnessHeardBlocks(harness, "2300");
    std::printf("2300 Hz heard in %d blocks while the engine idles in none\n", heard);
    CHECK_TRUE(heard >= 80);

    // The promotion: the engine connects over WebRTC.
    BroadcastAudioCoreSetActive(core, false);
    const int64_t promotedAtMs = (int64_t)std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::system_clock::now().time_since_epoch()).count() - startMs;
    CHECK_TRUE(BroadcastRunnerHarnessPromote(harness, onRtcConnected, nullptr));
    for (int i = 0; i < 100 && !g_connected.load(); i++) {
        sleepMs(100);
    }
    CHECK_TRUE(g_connected.load());
    sleepMs(1000);

    const std::string reportPath = std::string(std::getenv("TEST_TMPDIR") ? std::getenv("TEST_TMPDIR") : "/tmp") + "/harness_report.json";
    CHECK_TRUE(BroadcastRunnerHarnessFinish(harness, reportPath.c_str(), 5, 0, 0, promotedAtMs));
    std::ifstream file(reportPath);
    std::string text((std::istreambuf_iterator<char>(file)), std::istreambuf_iterator<char>());
    std::string error;
    json11::Json report = json11::Json::parse(text, error);
    CHECK_TRUE(error.empty());
    CHECK_TRUE(report["implementation"].string_value() == "player");
    CHECK_TRUE(report["scenario"].string_value() == "handoff");
    CHECK_TRUE(report["audio"]["heardBlocks"]["2300"].int_value() >= 80);
    CHECK_TRUE(report["handoff"].is_object());
    CHECK_TRUE(report["levels"]["speaker0"].is_object());

    if (g_failures != 0) {
        std::printf("%d failure(s)\n", g_failures);
        return 1;
    }
    std::printf("ok\n");
    return 0;
}
