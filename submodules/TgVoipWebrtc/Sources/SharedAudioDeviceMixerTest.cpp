// Host test for the shared call audio device's mixer (Sources/OngoingCallThreadLocalContext.mm delegates to it).
// Run: ./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TgVoipWebrtc:shared_audio_device_mixer_test --test_output=errors

#include "SharedAudioDeviceMixer.h"

#include "BroadcastAudioChildModule.h"
#include "BroadcastAudioCore.h"
#include "BroadcastPlayoutObserver.h"

#include "modules/audio_device/include/audio_device.h"
#include "modules/audio_device/include/audio_device_defines.h"

#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <thread>
#include <vector>

// The host webrtc build leaves out audio_device_impl.cc (see BroadcastPlayoutObserverTest.cpp).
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

// A call's transport playing a constant; the timestamps say which transport filled the block.
class ConstantTransport : public webrtc::AudioTransport {
public:
    ConstantTransport(int16_t value, int64_t timestamp) : _value(value), _timestamp(timestamp) {
    }

    int32_t RecordedDataIsAvailable(const void *, size_t, size_t, size_t, uint32_t, uint32_t, int32_t, uint32_t, bool, uint32_t &) override {
        return 0;
    }

    int32_t NeedMorePlayData(size_t nSamples, size_t, size_t nChannels, uint32_t, void *audioSamples, size_t &nSamplesOut, int64_t *elapsed, int64_t *ntp) override {
        int16_t *samples = (int16_t *)audioSamples;
        for (size_t i = 0; i < nSamples * nChannels; i++) {
            samples[i] = _value;
        }
        nSamplesOut = nSamples;
        if (elapsed) {
            *elapsed = _timestamp;
        }
        if (ntp) {
            *ntp = _timestamp;
        }
        return 0;
    }

    void PullRenderData(int, int, size_t, size_t, void *, int64_t *, int64_t *) override {
    }

private:
    int16_t _value;
    int64_t _timestamp;
};

// What CreateAudioDeviceWithDataObserver puts between a device and one call's transport: the transport fills the
// block, then the observer may overwrite it.
class ObservedTransport : public webrtc::AudioTransport {
public:
    ObservedTransport(webrtc::AudioTransport *inner, webrtc::AudioDeviceDataObserver *observer) : _inner(inner), _observer(observer) {
    }

    int32_t RecordedDataIsAvailable(const void *, size_t, size_t, size_t, uint32_t, uint32_t, int32_t, uint32_t, bool, uint32_t &) override {
        return 0;
    }

    int32_t NeedMorePlayData(size_t nSamples, size_t nBytesPerSample, size_t nChannels, uint32_t samplesPerSec, void *audioSamples, size_t &nSamplesOut, int64_t *elapsed, int64_t *ntp) override {
        const int32_t result = _inner->NeedMorePlayData(nSamples, nBytesPerSample, nChannels, samplesPerSec, audioSamples, nSamplesOut, elapsed, ntp);
        _observer->OnRenderData(audioSamples, nSamplesOut, nBytesPerSample, nChannels, samplesPerSec);
        return result;
    }

    void PullRenderData(int, int, size_t, size_t, void *, int64_t *, int64_t *) override {
    }

private:
    webrtc::AudioTransport *_inner;
    webrtc::AudioDeviceDataObserver *_observer;
};

struct Block {
    std::vector<int16_t> samples;
    size_t samplesOut = 0;
    int64_t elapsed = -1;
    // Whether the mixer kept to the block (a guard of as many samples again follows it).
    bool guardIntact = true;
};

Block pull(tgcalls_ios::SharedAudioDeviceMixer &mixer, size_t channels) {
    const size_t count = 480 * channels;
    std::vector<int16_t> buffer(count * 2, 7);
    Block block;
    int64_t ntp = -1;
    // As AudioDeviceBuffer calls it: nBytesPerSample is the size of one frame.
    mixer.needMorePlayData(480, 2 * channels, channels, 48000, buffer.data(), block.samplesOut, &block.elapsed, &ntp);
    block.samples.assign(buffer.begin(), buffer.begin() + count);
    for (size_t i = count; i < buffer.size(); i++) {
        if (buffer[i] != 7) {
            block.guardIntact = false;
        }
    }
    return block;
}

bool allEqual(std::vector<int16_t> const &samples, int value) {
    for (int16_t sample : samples) {
        if (sample != value) {
            return false;
        }
    }
    return true;
}

void TestTwoStereoTransportsMixOverTheWholeBuffer() {
    tgcalls_ios::SharedAudioDeviceMixer mixer;
    ConstantTransport first(1000, 1);
    ConstantTransport second(2000, 2);
    mixer.updateTransport(nullptr, &first, true);
    mixer.updateTransport(nullptr, &second, true);
    Block block = pull(mixer, 2);
    CHECK_TRUE(allEqual(block.samples, 3000));
    CHECK_TRUE(block.samplesOut == 480);
    // Clearing the block used to write nChannels times its size.
    CHECK_TRUE(block.guardIntact);
    // The last transport supplies the timestamps, as before.
    CHECK_TRUE(block.elapsed == 2);
}

void TestASingleInactiveTransportIsSilent() {
    tgcalls_ios::SharedAudioDeviceMixer mixer;
    ConstantTransport only(1000, 1);
    mixer.updateTransport(nullptr, &only, true);
    CHECK_TRUE(allEqual(pull(mixer, 1).samples, 1000));
    mixer.setTransportActive(&only, false);
    Block block = pull(mixer, 1);
    CHECK_TRUE(allEqual(block.samples, 0));
    CHECK_TRUE(block.samplesOut == 480);
}

void TestATransportRegisteredInactiveJoinsWhenActivated() {
    tgcalls_ios::SharedAudioDeviceMixer mixer;
    ConstantTransport active(1000, 1);
    ConstantTransport later(500, 2);
    mixer.updateTransport(nullptr, &active, true);
    mixer.updateTransport(nullptr, &later, false);
    CHECK_TRUE(allEqual(pull(mixer, 1).samples, 1000));
    mixer.setTransportActive(&later, true);
    CHECK_TRUE(allEqual(pull(mixer, 1).samples, 1500));
}

void TestMixingSaturates() {
    tgcalls_ios::SharedAudioDeviceMixer mixer;
    ConstantTransport first(30000, 1);
    ConstantTransport second(30000, 2);
    mixer.updateTransport(nullptr, &first, true);
    mixer.updateTransport(nullptr, &second, true);
    CHECK_TRUE(allEqual(pull(mixer, 1).samples, 32767));
}

void TestRemovingATransport() {
    tgcalls_ios::SharedAudioDeviceMixer mixer;
    ConstantTransport first(1000, 1);
    ConstantTransport second(2000, 2);
    mixer.updateTransport(nullptr, &first, true);
    mixer.updateTransport(nullptr, &second, true);
    mixer.updateTransport(&second, nullptr, false);
    CHECK_TRUE(allEqual(pull(mixer, 1).samples, 1000));
    // Registering a replacement takes the previous transport out.
    ConstantTransport third(300, 3);
    mixer.updateTransport(&first, &third, true);
    CHECK_TRUE(allEqual(pull(mixer, 1).samples, 300));
    mixer.updateTransport(&third, nullptr, false);
    Block empty = pull(mixer, 1);
    CHECK_TRUE(empty.samplesOut == 0);
}

// A transport that holds the device thread inside NeedMorePlayData until released.
class BlockingTransport : public ConstantTransport {
public:
    BlockingTransport() : ConstantTransport(100, 1) {
    }

    int32_t NeedMorePlayData(size_t nSamples, size_t nBytesPerSample, size_t nChannels, uint32_t samplesPerSec, void *audioSamples, size_t &nSamplesOut, int64_t *elapsed, int64_t *ntp) override {
        entered = true;
        while (!released.load()) {
            std::this_thread::sleep_for(std::chrono::milliseconds(1));
        }
        left = true;
        return ConstantTransport::NeedMorePlayData(nSamples, nBytesPerSample, nChannels, samplesPerSec, audioSamples, nSamplesOut, elapsed, ntp);
    }

    std::atomic<bool> entered{false};
    std::atomic<bool> released{false};
    std::atomic<bool> left{false};
};

// The group context's broadcast wrapper unregisters from its child before it is destroyed; that is safe only because
// removal waits for a pull in progress.
void TestRemovalWaitsForAPullInProgress() {
    tgcalls_ios::SharedAudioDeviceMixer mixer;
    BlockingTransport transport;
    mixer.updateTransport(nullptr, &transport, true);
    std::thread device([&] {
        pull(mixer, 1);
    });
    while (!transport.entered.load()) {
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }
    std::atomic<bool> removed{false};
    std::thread control([&] {
        mixer.updateTransport(&transport, nullptr, false);
        removed = true;
    });
    std::this_thread::sleep_for(std::chrono::milliseconds(50));
    CHECK_TRUE(!removed.load());
    transport.released = true;
    control.join();
    device.join();
    CHECK_TRUE(removed.load());
    CHECK_TRUE(transport.left.load());
    CHECK_TRUE(pull(mixer, 1).samplesOut == 0);
}

// A child of the shared device as OngoingCallThreadLocalContext.mm has it: registering a transport puts it in the mix,
// nullptr takes it out.
class MixerChild : public tgcalls::DefaultWrappedAudioDeviceModule {
public:
    explicit MixerChild(tgcalls_ios::SharedAudioDeviceMixer &mixer) : tgcalls::DefaultWrappedAudioDeviceModule(nullptr), _mixer(mixer) {
    }

    int32_t Init() override {
        return 0;
    }

    int32_t RegisterAudioCallback(webrtc::AudioTransport *transport) override {
        _mixer.updateTransport(_transport, transport, true);
        _transport = transport;
        return 0;
    }

private:
    tgcalls_ios::SharedAudioDeviceMixer &_mixer;
    webrtc::AudioTransport *_transport = nullptr;
};

size_t transportCount(tgcalls_ios::SharedAudioDeviceMixer &mixer) {
    size_t count = 0;
    mixer.forEachTransport([&](webrtc::AudioTransport *) {
        count++;
    });
    return count;
}

// What ~WebRtcVoiceEngine does to the module an engine hands it (the reference engine hands over the hook's module
// itself): RegisterAudioCallback(nullptr), then the voice engine's transport dies while the shared device keeps
// pulling. webrtc's wrapper only clears its own pointer, unsynchronized, so the module must take it out of the mix.
void TestUnregisteringTheBroadcastModuleLeavesTheMix() {
    tgcalls_ios::SharedAudioDeviceMixer mixer;
    auto core = std::make_shared<broadcast_audio::Core>([] { return (int64_t)0; });
    auto child = rtc::make_ref_counted<MixerChild>(mixer);
    auto module = rtc::make_ref_counted<tgcalls_ios::BroadcastAudioChildModule>(child, core);
    ConstantTransport voiceEngine(1234, 1);
    module->Init();
    module->RegisterAudioCallback(&voiceEngine);
    CHECK_TRUE(transportCount(mixer) == 1);
    CHECK_TRUE(allEqual(pull(mixer, 1).samples, 1234));
    module->RegisterAudioCallback(nullptr);
    CHECK_TRUE(transportCount(mixer) == 0);
    // Registering again rejoins the mix.
    module->RegisterAudioCallback(&voiceEngine);
    CHECK_TRUE(transportCount(mixer) == 1);
    CHECK_TRUE(allEqual(pull(mixer, 1).samples, 1234));
    module = nullptr;
    CHECK_TRUE(transportCount(mixer) == 0);
}

void TestOneChildsBroadcastOverwritesOnlyThatChild() {
    auto core = std::make_shared<broadcast_audio::Core>([] { return (int64_t)0; });
    std::vector<int16_t> samples(48000, 500);
    broadcast_audio::ChannelSamples channel{1, samples.data(), samples.size()};
    core->enqueueSegment(1000, &channel, 1);
    core->play(1000, 0, 0);
    core->setActive(true);
    broadcast_audio::PlayoutObserver observer(core);

    tgcalls_ios::SharedAudioDeviceMixer mixer;
    ConstantTransport groupCall(9000, 1);
    ObservedTransport observedGroupCall(&groupCall, &observer);
    ConstantTransport heldCall(1000, 2);
    mixer.updateTransport(nullptr, &observedGroupCall, true);
    mixer.updateTransport(nullptr, &heldCall, true);
    CHECK_TRUE(allEqual(pull(mixer, 2).samples, 1500));
    core->setActive(false);
    CHECK_TRUE(allEqual(pull(mixer, 2).samples, 10000));
}

} // namespace

int main() {
    TestTwoStereoTransportsMixOverTheWholeBuffer();
    TestASingleInactiveTransportIsSilent();
    TestATransportRegisteredInactiveJoinsWhenActivated();
    TestMixingSaturates();
    TestRemovingATransport();
    TestRemovalWaitsForAPullInProgress();
    TestUnregisteringTheBroadcastModuleLeavesTheMix();
    TestOneChildsBroadcastOverwritesOnlyThatChild();
    if (g_failures != 0) {
        std::printf("%d failure(s)\n", g_failures);
        return 1;
    }
    std::printf("all shared audio device mixer tests passed\n");
    return 0;
}
