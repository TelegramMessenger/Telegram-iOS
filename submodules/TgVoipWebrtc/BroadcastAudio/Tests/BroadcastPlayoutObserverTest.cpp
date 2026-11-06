// Host test for the playout observer (what attaches the core to a call's audio device), the C API, and the testbench
// adapter: the core through tgcalls' FakeAudioDeviceModule, as the testbench runner (broadcast Plan 5) will use it.
// Run: ./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TgVoipWebrtc:broadcast_playout_observer_test --test_output=errors

#include "BroadcastAudioCore.h"
#include "BroadcastAudioCoreBridge.h"
#include <TgVoipWebrtc/BroadcastAudioCoreC.h>
#include "BroadcastPlayoutObserver.h"

#include "FakeAudioDeviceModule.h"

#include "api/scoped_refptr.h"
#include "modules/audio_device/include/audio_device.h"
#include "modules/audio_device/include/audio_device_defines.h"

#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <thread>
#include <vector>

// The host webrtc build leaves out audio_device_impl.cc; audio_device_data_observer.cc references its factory from an
// overload this test never calls. Every host binary supplies the stub (tgcalls_cli's main.cpp does the same).
namespace webrtc {
rtc::scoped_refptr<AudioDeviceModule> AudioDeviceModule::Create(AudioDeviceModule::AudioLayer, TaskQueueFactory *) {
    return nullptr;
}
} // namespace webrtc

namespace {

int g_failures = 0;

#define CHECK_TRUE(cond)                                                  \
    do {                                                                  \
        if (!(cond)) {                                                    \
            std::printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);   \
            g_failures++;                                                 \
        }                                                                 \
    } while (0)

bool allEqual(const int16_t *samples, size_t count, int16_t value) {
    for (size_t i = 0; i < count; i++) {
        if (samples[i] != value) {
            return false;
        }
    }
    return true;
}

// A core playing a constant from time 0 on a fake clock fixed at 0.
std::shared_ptr<broadcast_audio::Core> constantCore(int16_t value) {
    auto core = std::make_shared<broadcast_audio::Core>([] { return (int64_t)0; });
    std::vector<int16_t> samples(48000, value);
    broadcast_audio::ChannelSamples channel{1, samples.data(), samples.size()};
    core->enqueueSegment(1000, &channel, 1);
    core->play(1000, 0, 0);
    return core;
}

void TestTheObserverOverwritesOnlyWhileActive() {
    auto core = constantCore(4321);
    broadcast_audio::PlayoutObserver observer(core);
    std::vector<int16_t> block(480, 7);
    observer.OnRenderData(block.data(), 480, 2, 1, 48000);
    CHECK_TRUE(allEqual(block.data(), block.size(), 7));
    core->setActive(true);
    observer.OnRenderData(block.data(), 480, 2, 1, 48000);
    CHECK_TRUE(allEqual(block.data(), block.size(), 4321));
    // Not a 10 ms block of 16-bit samples: left alone.
    std::vector<int16_t> odd(441, 7);
    observer.OnRenderData(odd.data(), 441, 2, 1, 48000);
    CHECK_TRUE(allEqual(odd.data(), odd.size(), 7));
}

// The call's own WebRTC playout: a constant.
class ConstantTransport : public webrtc::AudioTransport {
public:
    explicit ConstantTransport(int16_t value) : _value(value) {
    }

    int32_t RecordedDataIsAvailable(const void *, size_t, size_t, size_t, uint32_t, uint32_t, int32_t, uint32_t, bool, uint32_t &) override {
        return 0;
    }

    int32_t NeedMorePlayData(size_t nSamples, size_t nBytesPerSample, size_t nChannels, uint32_t, void *audioSamples, size_t &nSamplesOut, int64_t *elapsed, int64_t *ntp) override {
        int16_t *samples = (int16_t *)audioSamples;
        for (size_t i = 0; i < nSamples * nChannels; i++) {
            samples[i] = _value;
        }
        nSamplesOut = nSamples;
        if (elapsed) {
            *elapsed = 0;
        }
        if (ntp) {
            *ntp = 0;
        }
        return 0;
    }

    void PullRenderData(int, int, size_t, size_t, void *, int64_t *, int64_t *) override {
    }

private:
    int16_t _value;
};

class RecordingRenderer : public tgcalls::FakeAudioDeviceModule::Renderer {
public:
    bool Render(const tgcalls::AudioFrame &frame) override {
        blocks.emplace_back(frame.audio_samples, frame.audio_samples + frame.num_samples * frame.num_channels);
        return true;
    }

    std::vector<std::vector<int16_t>> blocks;
};

void TestThroughTheFakeAudioDevice() {
    auto core = constantCore(4321);
    auto renderer = std::make_shared<RecordingRenderer>();
    std::function<double()> task;
    tgcalls::FakeAudioDeviceModule::Options options;
    options.samples_per_sec = 48000;
    options.num_channels = 1;
    // The test steps playout one block at a time; StopPlayout is never called (it waits for the loop to see it).
    options.scheduler_ = [&task](tgcalls::FakeAudioDeviceModule::Task next) {
        task = std::move(next);
    };
    auto fake = tgcalls::FakeAudioDeviceModule::Creator(renderer, nullptr, options)(nullptr);
    auto module = broadcast_audio::wrapWithBroadcastAudio(fake, core);
    ConstantTransport transport(1234);
    module->Init();
    module->RegisterAudioCallback(&transport);
    module->InitPlayout();
    module->StartPlayout();
    CHECK_TRUE((bool)task);
    if (!task) {
        return;
    }
    task();
    core->setActive(true);
    task();
    core->setActive(false);
    task();
    CHECK_TRUE(renderer->blocks.size() >= 3);
    if (renderer->blocks.size() >= 3) {
        CHECK_TRUE(allEqual(renderer->blocks[0].data(), renderer->blocks[0].size(), 1234));
        CHECK_TRUE(allEqual(renderer->blocks[1].data(), renderer->blocks[1].size(), 4321));
        CHECK_TRUE(allEqual(renderer->blocks[2].data(), renderer->blocks[2].size(), 1234));
    }
    // StopPlayout (also run by teardown) waits until the loop sees the stop; the test is the loop, so it keeps stepping
    // while another thread stops.
    std::atomic<bool> stopped{false};
    std::thread stopper([&] {
        module->StopPlayout();
        stopped = true;
    });
    while (!stopped.load()) {
        task();
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }
    stopper.join();
}

void TestToggledFromAnotherThreadEachBlockIsWhole() {
    auto core = constantCore(4321);
    broadcast_audio::PlayoutObserver observer(core);
    ConstantTransport transport(1234);
    std::atomic<bool> done{false};
    std::thread toggler([&] {
        bool active = false;
        while (!done.load()) {
            active = !active;
            core->setActive(active);
            std::this_thread::sleep_for(std::chrono::microseconds(50));
        }
    });
    size_t mixed = 0;
    size_t ours = 0;
    std::vector<int16_t> block(480);
    for (int i = 0; i < 2000; i++) {
        size_t out = 0;
        int64_t elapsed = 0;
        int64_t ntp = 0;
        transport.NeedMorePlayData(480, 2, 1, 48000, block.data(), out, &elapsed, &ntp);
        observer.OnRenderData(block.data(), 480, 2, 1, 48000);
        const bool isOurs = allEqual(block.data(), block.size(), 4321);
        const bool isTheirs = allEqual(block.data(), block.size(), 1234);
        if (!isOurs && !isTheirs) {
            mixed++;
        }
        if (isOurs) {
            ours++;
        }
    }
    done = true;
    toggler.join();
    CHECK_TRUE(mixed == 0);
    std::printf("toggled: %zu of 2000 blocks were the core's\n", ours);
}

void TestTheCApiRoundTrips() {
    BroadcastAudioCoreRef core = BroadcastAudioCoreCreate();
    std::vector<int16_t> samples(48000, 2468);
    const uint32_t ssrcs[] = {77};
    const int16_t *channelSamples[] = {samples.data()};
    const size_t counts[] = {samples.size()};
    CHECK_TRUE(BroadcastAudioCoreEnqueueSegment(core, 1000, ssrcs, channelSamples, counts, nullptr, 1));
    CHECK_TRUE(BroadcastAudioCorePlay(core, 1000, BroadcastAudioCoreNow(core), 0));
    BroadcastAudioCoreSetActive(core, true);
    std::vector<int16_t> block(480, 7);
    auto shared = BroadcastAudioCoreShared(core);
    CHECK_TRUE(shared->render(block.data(), 480, 1, 48000));
    CHECK_TRUE(allEqual(block.data(), block.size(), 2468));
    BroadcastAudioLevel levels[4];
    CHECK_TRUE(BroadcastAudioCoreTakeLevels(core, levels, 4) == 1);
    CHECK_TRUE(levels[0].ssrc == 77);
    BroadcastAudioCoreSetVolume(core, 77, 0.5f);
    BroadcastAudioCoreReset(core);
    BroadcastAudioCoreRelease(core);
    // The observer's reference keeps the core alive after the handle is released.
    CHECK_TRUE(shared->isActive());
}

} // namespace

int main() {
    TestTheObserverOverwritesOnlyWhileActive();
    TestThroughTheFakeAudioDevice();
    TestToggledFromAnotherThreadEachBlockIsWhole();
    TestTheCApiRoundTrips();
    if (g_failures != 0) {
        std::printf("%d failure(s)\n", g_failures);
        return 1;
    }
    std::printf("all broadcast playout observer tests passed\n");
    return 0;
}
