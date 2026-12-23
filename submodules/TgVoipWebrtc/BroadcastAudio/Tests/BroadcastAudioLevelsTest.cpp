// Host test for broadcast_audio::Levels and the core's level report.
// Run: ./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TgVoipWebrtc:broadcast_audio_levels_test --test_output=errors

#include "BroadcastAudioCore.h"
#include "BroadcastAudioLevels.h"

#include "modules/audio_processing/agc2/cpu_features.h"
#include "modules/audio_processing/agc2/vad_wrapper.h"
#include "modules/audio_processing/audio_buffer.h"
#include "modules/audio_processing/include/audio_frame_view.h"
#include "modules/audio_processing/include/audio_processing.h"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <random>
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

// The engine's level and voice detection, copied verbatim from
// submodules/TgVoipWebrtc/tgcalls/tgcalls/group/StreamingMediaContext.cpp lines 115-234 at tgcalls 81f24e6, so the
// port is checked against the code it replaces rather than against a reading of it.
namespace reference {

static const int kVadResultHistoryLength = 8;

class VadHistory {
private:
    float _vadResultHistory[kVadResultHistoryLength];

public:
    VadHistory() {
        for (int i = 0; i < kVadResultHistoryLength; i++) {
            _vadResultHistory[i] = 0.0f;
        }
    }

    ~VadHistory() {
    }

    bool update(float vadProbability) {
        for (int i = 1; i < kVadResultHistoryLength; i++) {
            _vadResultHistory[i - 1] = _vadResultHistory[i];
        }
        _vadResultHistory[kVadResultHistoryLength - 1] = vadProbability;

        float movingAverage = 0.0f;
        for (int i = 0; i < kVadResultHistoryLength; i++) {
            movingAverage += _vadResultHistory[i];
        }
        movingAverage /= (float)kVadResultHistoryLength;

        bool vadResult = false;
        if (movingAverage > 0.8f) {
            vadResult = true;
        }

        return vadResult;
    }
};

class CombinedVad {
private:
    webrtc::VoiceActivityDetectorWrapper _vadWithLevel;
    VadHistory _history;

public:
    CombinedVad() :
    _vadWithLevel(500, webrtc::GetAvailableCpuFeatures(), webrtc::AudioProcessing::kSampleRate48kHz) {
    }

    ~CombinedVad() {
    }

    bool update(webrtc::AudioBuffer *buffer) {
        if (buffer->num_channels() <= 0) {
            return _history.update(0.0f);
        }
        webrtc::AudioFrameView<float> frameView(buffer->channels(), (int)(buffer->num_channels()), (int)(buffer->num_frames()));
        float peak = 0.0f;
        for (const auto &x : frameView.channel(0)) {
            peak = std::max(std::fabs(x), peak);
        }
        if (peak <= 0.01f) {
            return _history.update(false);
        }

        auto result = _vadWithLevel.Analyze(webrtc::DeinterleavedView<const float>(buffer->channels(), buffer->num_frames(), buffer->num_channels()));

        return _history.update(result);
    }

    bool update() {
        return _history.update(0.0f);
    }
};

class SparseVad {
public:
    SparseVad() {
    }

    std::pair<float, bool> update(webrtc::AudioBuffer *buffer) {
        _sampleCount += buffer->num_frames();
        if (_sampleCount >= 400) {
            _sampleCount = 0;
            _currentValue = _vad.update(buffer);
        }

        float currentPeak = 0.0;
        float *samples = buffer->channels()[0];
        for (int i = 0; i < buffer->num_frames(); i++) {
            float sample = samples[i];
            if (sample < 0.0f) {
                sample = -sample;
            }
            if (_peak < sample) {
                _peak = sample;
            }
            if (currentPeak < sample) {
                currentPeak = sample;
            }
            _peakCount += 1;
        }

        if (_peakCount >= 4400) {
            float norm = 8000.0f;
            _currentLevel = ((float)(_peak)) / norm;
            _peak = 0;
            _peakCount = 0;
        }

        return std::make_pair(_currentLevel, _currentValue);
    }

private:
    CombinedVad _vad;
    bool _currentValue = false;
    size_t _sampleCount = 0;

    int _peakCount = 0;
    float _peak = 0.0;
    float _currentLevel = 0.0;
};

// The engine's `processAudioLevel` wrapping of one 10 ms block.
std::pair<float, bool> update(SparseVad &vad, const int16_t *samples) {
    webrtc::AudioBuffer buffer(48000, 1, 48000, 1, 48000, 1);
    webrtc::StreamConfig config(48000, 1);
    buffer.CopyFrom(samples, config);
    return vad.update(&buffer);
}

} // namespace reference

constexpr double kPi = 3.14159265358979323846;

void appendSine(std::vector<int16_t> &out, double frequency, double amplitude, double seconds) {
    const size_t count = (size_t)(seconds * 48000.0);
    const size_t start = out.size();
    for (size_t i = 0; i < count; i++) {
        out.push_back((int16_t)(amplitude * std::sin(2.0 * kPi * frequency * (double)(start + i) / 48000.0)));
    }
}

std::vector<int16_t> testSignal() {
    std::vector<int16_t> out;
    appendSine(out, 2300.0, 3000.0, 2.0);
    appendSine(out, 2900.0, 3000.0, 2.0);
    // The marker: 8 pitches, a step every 100 ms.
    for (int step = 0; step < 30; step++) {
        appendSine(out, 500.0 + 200.0 * (double)(step % 8), 3000.0, 0.1);
    }
    std::mt19937 random(7);
    for (int burst = 0; burst < 10; burst++) {
        const double amplitude = burst % 2 == 0 ? 500.0 : 8000.0;
        std::uniform_real_distribution<double> noise(-amplitude, amplitude);
        for (size_t i = 0; i < 14400; i++) {
            out.push_back((int16_t)noise(random));
        }
        out.insert(out.end(), 4800, 0);
    }
    out.insert(out.end(), 96000, 0);
    // A chirp 200 → 4000 Hz over 3 s.
    double phase = 0.0;
    for (size_t i = 0; i < 144000; i++) {
        const double frequency = 200.0 + 3800.0 * (double)i / 144000.0;
        phase += 2.0 * kPi * frequency / 48000.0;
        out.push_back((int16_t)(6000.0 * std::sin(phase)));
    }
    out.resize(out.size() / 480 * 480);
    return out;
}

void TestTheLevelsPortMatchesTheEnginePerUpdate() {
    std::vector<int16_t> signal = testSignal();
    reference::SparseVad engine;
    broadcast_audio::Levels port;
    size_t mismatches = 0;
    size_t voiced = 0;
    for (size_t offset = 0; offset < signal.size(); offset += 480) {
        auto expected = reference::update(engine, signal.data() + offset);
        auto actual = port.update(5, signal.data() + offset);
        if (expected.first != actual.first || expected.second != actual.second) {
            mismatches++;
        }
        if (expected.second) {
            voiced++;
        }
    }
    CHECK_TRUE(mismatches == 0);
    std::printf("levels port: %zu updates, %zu voiced, %zu mismatches\n", signal.size() / 480, voiced, mismatches);
}

struct Fixture {
    int64_t now = 0;
    broadcast_audio::Core core;

    Fixture() : core([this] { return now; }) {
        core.setActive(true);
    }

    void render(int64_t atMs) {
        now = atMs * 1000;
        std::vector<int16_t> block(480);
        core.render(block.data(), 480, 1, 48000);
    }
};

void TestTheReportIsTheWindowsMaximumTimesTwoAndVoiceIfAny() {
    std::vector<int16_t> segment;
    appendSine(segment, 2300.0, 1000.0, 0.5);
    appendSine(segment, 2300.0, 8000.0, 0.5);
    // What the engine's detector says about the same blocks.
    reference::SparseVad engine;
    float maximum = 0.0f;
    bool anyVoice = false;
    for (size_t offset = 0; offset < segment.size(); offset += 480) {
        auto value = reference::update(engine, segment.data() + offset);
        maximum = std::max(maximum, value.first);
        anyVoice = anyVoice || value.second;
    }
    Fixture f;
    broadcast_audio::ChannelSamples channel{9, segment.data(), segment.size()};
    f.core.enqueueSegment(1000, &channel, 1);
    f.core.play(1000, 0, 0);
    for (int block = 0; block < 100; block++) {
        f.render(block * 10);
    }
    auto levels = f.core.takeLevels();
    CHECK_TRUE(levels.size() == 1);
    if (levels.size() == 1) {
        CHECK_TRUE(levels[0].ssrc == 9);
        CHECK_TRUE(levels[0].level == maximum * 2.0f);
        CHECK_TRUE(levels[0].voice == anyVoice);
        CHECK_TRUE(std::fabs(levels[0].level - 2.0f * 8000.0f / 8000.0f) < 0.01f);
    }
    CHECK_TRUE(f.core.takeLevels().empty());
}

void TestMoreThan32SsrcsReuseSlots() {
    Fixture f;
    std::vector<int16_t> samples;
    appendSine(samples, 1000.0, 5000.0, 0.2);
    std::vector<bool> seen(40, false);
    for (int i = 0; i < 40; i++) {
        broadcast_audio::ChannelSamples channel{(uint32_t)(100 + i), samples.data(), samples.size()};
        CHECK_TRUE(f.core.enqueueSegment(1000 + 1000 * i, &channel, 1));
        f.core.play(1000 + 1000 * i, (int64_t)i * 1000000, 0);
        for (int block = 0; block < 20; block++) {
            f.render((int64_t)i * 1000 + block * 10);
        }
        for (auto const &level : f.core.takeLevels()) {
            if (level.ssrc >= 100 && level.ssrc < 140) {
                seen[level.ssrc - 100] = true;
            }
        }
    }
    CHECK_TRUE(std::all_of(seen.begin(), seen.end(), [](bool value) { return value; }));
}

void TestZeroFillProducesNoLevels() {
    Fixture f;
    std::vector<int16_t> samples;
    appendSine(samples, 1000.0, 5000.0, 0.01);
    broadcast_audio::ChannelSamples channel{3, samples.data(), samples.size()};
    f.core.enqueueSegment(1000, &channel, 1);
    f.core.play(1000, 0, 0);
    f.render(0);
    auto first = f.core.takeLevels();
    CHECK_TRUE(first.size() == 1 && first[0].ssrc == 3);
    f.render(10);
    CHECK_TRUE(f.core.takeLevels().empty());
}

} // namespace

int main() {
    TestTheLevelsPortMatchesTheEnginePerUpdate();
    TestTheReportIsTheWindowsMaximumTimesTwoAndVoiceIfAny();
    TestMoreThan32SsrcsReuseSlots();
    TestZeroFillProducesNoLevels();
    if (g_failures != 0) {
        std::printf("%d failure(s)\n", g_failures);
        return 1;
    }
    std::printf("all broadcast audio levels tests passed\n");
    return 0;
}
