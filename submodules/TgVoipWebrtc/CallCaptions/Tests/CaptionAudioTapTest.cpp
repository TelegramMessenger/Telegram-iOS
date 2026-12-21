// Host test for tgcalls_captions::CaptionAudioTap: the 16 kHz rings live captions drain from the call's audio threads.
// Run: ./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TgVoipWebrtc:caption_audio_tap_test --test_output=errors

#include "CaptionAudioTap.h"

#include <atomic>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstdio>
#include <map>
#include <mutex>
#include <thread>
#include <vector>

namespace {

int g_failures = 0;

#define CHECK_TRUE(cond)                                                  \
    do {                                                                  \
        if (!(cond)) {                                                    \
            std::printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);   \
            g_failures++;                                                 \
        }                                                                 \
    } while (0)

using tgcalls_captions::CaptionAudioTap;

std::map<uint32_t, std::vector<float>> drainAll(CaptionAudioTap &tap) {
    std::map<uint32_t, std::vector<float>> result;
    tap.drain([&](uint32_t key, const float *samples, size_t count) {
        auto &target = result[key];
        target.insert(target.end(), samples, samples + count);
    });
    return result;
}

std::vector<int16_t> constant(size_t count, int16_t value) {
    return std::vector<int16_t>(count, value);
}

void offWritesNothing() {
    CaptionAudioTap tap;
    auto samples = constant(480, 1000);
    tap.write(5, samples.data(), 480, 1, 48000);
    CHECK_TRUE(!tap.isEnabled());
    CHECK_TRUE(drainAll(tap).empty());
}

void downsamples48kMono() {
    CaptionAudioTap tap;
    tap.setEnabled(true);
    std::vector<int16_t> samples(480);
    for (size_t i = 0; i < samples.size(); i++) {
        samples[i] = (int16_t)i;
    }
    tap.write(5, samples.data(), 480, 1, 48000);
    auto drained = drainAll(tap);
    CHECK_TRUE(drained.size() == 1);
    auto const &values = drained[5];
    CHECK_TRUE(values.size() == 160);
    bool allMatch = values.size() == 160;
    for (size_t j = 0; j < values.size(); j++) {
        float expected = (float)((3 * j) + (3 * j + 1) + (3 * j + 2)) / 3.0f / 32768.0f;
        if (std::fabs(values[j] - expected) > 1e-6f) {
            allMatch = false;
        }
    }
    CHECK_TRUE(allMatch);
}

void mixesStereo() {
    CaptionAudioTap tap;
    tap.setEnabled(true);
    std::vector<int16_t> samples(480 * 2);
    for (size_t i = 0; i < 480; i++) {
        samples[i * 2] = 3000;
        samples[i * 2 + 1] = 1000;
    }
    tap.write(9, samples.data(), 480, 2, 48000);
    auto drained = drainAll(tap);
    auto const &values = drained[9];
    CHECK_TRUE(values.size() == 160);
    bool allMatch = !values.empty();
    for (float value : values) {
        if (std::fabs(value - 2000.0f / 32768.0f) > 1e-6f) {
            allMatch = false;
        }
    }
    CHECK_TRUE(allMatch);
}

void acceptsMultiplesOf16k() {
    CaptionAudioTap tap;
    tap.setEnabled(true);
    auto at32 = constant(320, 100);
    tap.write(1, at32.data(), 320, 1, 32000);
    auto at16 = constant(160, 100);
    tap.write(2, at16.data(), 160, 1, 16000);
    auto drained = drainAll(tap);
    CHECK_TRUE(drained[1].size() == 160);
    CHECK_TRUE(drained[2].size() == 160);
}

void resamplesOtherRates() {
    // A headset's microphone may run at 24 kHz or 8 kHz (Bluetooth), or 44.1 kHz: resampled, never dropped.
    CaptionAudioTap tap;
    tap.setEnabled(true);
    auto at24 = constant(2400, 1000);
    tap.write(1, at24.data(), 2400, 1, 24000);
    auto at8 = constant(800, 1000);
    tap.write(2, at8.data(), 800, 1, 8000);
    auto at44 = constant(4410, 1000);
    tap.write(3, at44.data(), 4410, 1, 44100);
    auto drained = drainAll(tap);
    for (uint32_t key = 1; key <= 3; key++) {
        auto const &values = drained[key];
        // 0.1 s at 16 kHz, less what the interpolation holds back (one input sample).
        CHECK_TRUE(values.size() + 2 >= 1600 && values.size() <= 1601);
        bool constantValue = !values.empty();
        for (float value : values) {
            if (std::fabs(value - 1000.0f / 32768.0f) > 1e-4f) {
                constantValue = false;
            }
        }
        CHECK_TRUE(constantValue);
    }
    CHECK_TRUE(tap.droppedFrames() == 0);
    // A rate of 0 says nothing: dropped and counted.
    auto samples = constant(160, 1000);
    tap.write(4, samples.data(), 160, 1, 0);
    CHECK_TRUE(tap.droppedFrames() == 160);
}

void resamplingKeepsThePitch() {
    // A 1 kHz tone at 24 kHz comes out a 1 kHz tone at 16 kHz, written 10 ms at a time: 2 000 zero crossings a second.
    CaptionAudioTap tap;
    tap.setEnabled(true);
    std::vector<int16_t> tone(24000);
    for (size_t i = 0; i < tone.size(); i++) {
        tone[i] = (int16_t)(8000.0 * std::sin(2.0 * M_PI * 1000.0 * (double)i / 24000.0));
    }
    for (size_t offset = 0; offset < tone.size(); offset += 240) {
        tap.write(5, tone.data() + offset, 240, 1, 24000);
    }
    auto values = drainAll(tap)[5];
    CHECK_TRUE(values.size() + 1 >= 16000 && values.size() <= 16001);
    int crossings = 0;
    for (size_t i = 1; i < values.size(); i++) {
        if ((values[i - 1] < 0.0f) != (values[i] < 0.0f)) {
            crossings++;
        }
    }
    CHECK_TRUE(crossings >= 1990 && crossings <= 2010);
}

void keepsTheLatest8Seconds() {
    CaptionAudioTap tap;
    tap.setEnabled(true);
    for (int second = 0; second < 10; second++) {
        auto samples = constant(16000, (int16_t)(second * 100));
        tap.write(4, samples.data(), 16000, 1, 16000);
    }
    auto drained = drainAll(tap);
    auto const &values = drained[4];
    CHECK_TRUE(values.size() == 128000);
    if (!values.empty()) {
        CHECK_TRUE(std::fabs(values.front() - 200.0f / 32768.0f) < 1e-6f);
        CHECK_TRUE(std::fabs(values.back() - 900.0f / 32768.0f) < 1e-6f);
    }
}

void drainsOnce() {
    CaptionAudioTap tap;
    tap.setEnabled(true);
    auto samples = constant(160, 100);
    tap.write(6, samples.data(), 160, 1, 16000);
    CHECK_TRUE(drainAll(tap).size() == 1);
    CHECK_TRUE(drainAll(tap).empty());
}

void mutedMicrophone() {
    CaptionAudioTap tap;
    tap.setEnabled(true);
    tap.setMicrophoneMuted(true);
    auto samples = constant(160, 100);
    tap.write(CaptionAudioTap::kMicrophoneKey, samples.data(), 160, 1, 16000);
    tap.write(7, samples.data(), 160, 1, 16000);
    auto drained = drainAll(tap);
    CHECK_TRUE(drained.count(CaptionAudioTap::kMicrophoneKey) == 0);
    CHECK_TRUE(drained.count(7) == 1);
    tap.setMicrophoneMuted(false);
    tap.write(CaptionAudioTap::kMicrophoneKey, samples.data(), 160, 1, 16000);
    CHECK_TRUE(drainAll(tap).count(CaptionAudioTap::kMicrophoneKey) == 1);
}

// A call's receivers write every 10 ms whether anyone speaks (the reference engine keeps every SSRC it has heard, and
// WebRTC hands a silent receiver's frames to the sink): silence must not take or keep a ring from someone speaking.
void silentReceiversLeaveRoomForSpeakers() {
    int64_t now = 0;
    CaptionAudioTap tap([&] { return now; });
    tap.setEnabled(true);
    auto silent = constant(480, 0);
    auto faint = constant(480, 3);
    std::map<uint32_t, std::vector<float>> received;
    for (int round = 0; round < 60; round++) {
        for (uint32_t key = 1; key <= 24; key++) {
            if (key <= 3) {
                auto voice = constant(480, (int16_t)(1000 * key));
                tap.write(key, voice.data(), 480, 1, 48000);
            } else {
                tap.write(key, (key % 2 == 0 ? silent : faint).data(), 480, 1, 48000);
            }
        }
        now += 10;
        if (round % 6 == 5) {
            for (auto const &entry : drainAll(tap)) {
                auto &target = received[entry.first];
                target.insert(target.end(), entry.second.begin(), entry.second.end());
            }
        }
    }
    for (uint32_t key = 1; key <= 3; key++) {
        auto const &values = received[key];
        CHECK_TRUE(values.size() == 60 * 160);
        bool intact = !values.empty();
        for (float value : values) {
            if (std::fabs(value - (float)(1000 * key) / 32768.0f) > 1e-6f) {
                intact = false;
            }
        }
        CHECK_TRUE(intact);
    }
    for (uint32_t key = 4; key <= 24; key++) {
        CHECK_TRUE(received.count(key) == 0);
    }
    CHECK_TRUE(tap.slotsClaimed() == 3);
    CHECK_TRUE(tap.droppedFrames() == 0);
}

// A speaker's ring is given to a new one only after 8 s without sound (silence written or nothing at all); until then
// the newcomer's frames are dropped and counted. The microphone's ring is never given away.
void aRingIsReclaimedAfter8SilentSeconds() {
    int64_t now = 0;
    CaptionAudioTap tap([&] { return now; });
    tap.setEnabled(true);
    auto voice = constant(160, 1000);
    auto silent = constant(160, 0);
    tap.write(CaptionAudioTap::kMicrophoneKey, voice.data(), 160, 1, 16000);
    for (uint32_t key = 1; key < (uint32_t)CaptionAudioTap::kMaxKeys; key++) {
        tap.write(key, voice.data(), 160, 1, 16000);
    }
    CHECK_TRUE(drainAll(tap).size() == (size_t)CaptionAudioTap::kMaxKeys);

    now = 1000;
    tap.write(100, voice.data(), 160, 1, 16000);
    CHECK_TRUE(drainAll(tap).count(100) == 0);
    CHECK_TRUE(tap.framesDroppedForWantOfARing() == 160);

    // Key 1 keeps writing silence, the others stop; the microphone is muted for 20 s (writes nothing).
    for (now = 1000; now < 20000; now += 10) {
        tap.write(1, silent.data(), 160, 1, 16000);
    }
    drainAll(tap);
    tap.write(100, voice.data(), 160, 1, 16000);
    for (uint32_t key = 101; key < 101 + (uint32_t)CaptionAudioTap::kMaxKeys; key++) {
        tap.write(key, voice.data(), 160, 1, 16000);
    }
    tap.write(CaptionAudioTap::kMicrophoneKey, voice.data(), 160, 1, 16000);
    auto drained = drainAll(tap);
    CHECK_TRUE(drained.count(100) == 1);
    CHECK_TRUE(drained.count(CaptionAudioTap::kMicrophoneKey) == 1);
    CHECK_TRUE(drained.count(1) == 0);
    CHECK_TRUE(drained.size() == (size_t)CaptionAudioTap::kMaxKeys);
}

void contentionDrops() {
    CaptionAudioTap tap;
    tap.setEnabled(true);
    auto samples = constant(160, 100);
    tap.write(8, samples.data(), 160, 1, 16000);

    std::mutex mutex;
    std::condition_variable condition;
    bool consuming = false;
    bool release = false;
    std::thread drainer([&] {
        tap.drain([&](uint32_t, const float *, size_t) {
            {
                std::lock_guard<std::mutex> lock(mutex);
                consuming = true;
            }
            condition.notify_all();
            std::unique_lock<std::mutex> lock(mutex);
            condition.wait(lock, [&] { return release; });
        });
    });
    {
        std::unique_lock<std::mutex> lock(mutex);
        condition.wait(lock, [&] { return consuming; });
    }
    // The drain is inside `consume`. A write now must not wait for it: whether the tap still holds its lock or not, the
    // writer returns at once.
    auto start = std::chrono::steady_clock::now();
    tap.write(8, samples.data(), 160, 1, 16000);
    auto elapsed = std::chrono::steady_clock::now() - start;
    CHECK_TRUE(elapsed < std::chrono::milliseconds(50));
    {
        std::lock_guard<std::mutex> lock(mutex);
        release = true;
    }
    condition.notify_all();
    drainer.join();
}

void writerNeverWaitsForAHeldLock() {
    CaptionAudioTap tap;
    tap.setEnabled(true);
    auto samples = constant(160, 100);
    std::atomic<bool> holding{false};
    std::atomic<bool> release{false};
    std::thread holder([&] {
        tap.holdLockForTesting([&] {
            holding = true;
            while (!release) {
                std::this_thread::sleep_for(std::chrono::milliseconds(1));
            }
        });
    });
    while (!holding) {
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }
    auto start = std::chrono::steady_clock::now();
    tap.write(8, samples.data(), 160, 1, 16000);
    auto elapsed = std::chrono::steady_clock::now() - start;
    CHECK_TRUE(elapsed < std::chrono::milliseconds(50));
    CHECK_TRUE(tap.droppedFrames() == 160);
    release = true;
    holder.join();
}

} // namespace

int main() {
    offWritesNothing();
    downsamples48kMono();
    mixesStereo();
    acceptsMultiplesOf16k();
    resamplesOtherRates();
    resamplingKeepsThePitch();
    keepsTheLatest8Seconds();
    drainsOnce();
    mutedMicrophone();
    silentReceiversLeaveRoomForSpeakers();
    aRingIsReclaimedAfter8SilentSeconds();
    contentionDrops();
    writerNeverWaitsForAHeldLock();
    if (g_failures != 0) {
        std::printf("%d failure(s)\n", g_failures);
        return 1;
    }
    std::printf("all passed\n");
    return 0;
}
