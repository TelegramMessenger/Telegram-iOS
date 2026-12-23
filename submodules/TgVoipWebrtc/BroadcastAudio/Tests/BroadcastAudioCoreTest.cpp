// Host test for broadcast_audio::Core: the position rule, mixing and resampling.
// Run: ./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TgVoipWebrtc:broadcast_audio_core_test --test_output=errors

#include "BroadcastAudioCore.h"

#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <vector>

extern "C" double CACurrentMediaTime(void);

namespace {

int g_failures = 0;

#define CHECK_TRUE(cond)                                                  \
    do {                                                                  \
        if (!(cond)) {                                                    \
            std::printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);   \
            g_failures++;                                                 \
        }                                                                 \
    } while (0)

using broadcast_audio::ChannelSamples;
using broadcast_audio::Core;

struct Fixture {
    int64_t now = 0;
    Core core;

    Fixture() : core([this] { return now; }) {
        core.setActive(true);
    }

    // One segment with one channel per (ssrc, samples) pair.
    bool enqueue(int64_t timestampMs, std::vector<std::pair<uint32_t, std::vector<int16_t>>> const &channels) {
        std::vector<ChannelSamples> list;
        for (auto const &channel : channels) {
            list.push_back(ChannelSamples{channel.first, channel.second.data(), channel.second.size()});
        }
        return core.enqueueSegment(timestampMs, list.data(), list.size());
    }

    struct Entry {
        uint32_t ssrc = 0;
        std::vector<int16_t> samples;
        size_t startSample = 0;
    };

    // One segment of entries, each holding its ssrc's samples from `startSample`.
    bool enqueueEntries(int64_t timestampMs, std::vector<Entry> const &entries) {
        std::vector<ChannelSamples> list;
        for (auto const &entry : entries) {
            ChannelSamples channel{entry.ssrc, entry.samples.data(), entry.samples.size()};
            channel.startSample = entry.startSample;
            list.push_back(channel);
        }
        return core.enqueueSegment(timestampMs, list.data(), list.size());
    }

    std::vector<int16_t> render(int64_t atMs, size_t channels = 1, uint32_t rate = 48000) {
        now = atMs * 1000;
        std::vector<int16_t> block(rate / 100 * channels, 7);
        bool rendered = core.render(block.data(), rate / 100, channels, rate);
        CHECK_TRUE(rendered);
        return block;
    }
};

std::vector<int16_t> ramp(size_t count = 48000, size_t from = 0) {
    std::vector<int16_t> result(count);
    for (size_t i = 0; i < count; i++) {
        result[i] = (int16_t)((from + i) % 30000);
    }
    return result;
}

std::vector<int16_t> constant(int16_t value, size_t count = 48000) {
    return std::vector<int16_t>(count, value);
}

// True when the block holds ramp samples [from, from + size).
bool isRamp(std::vector<int16_t> const &block, size_t from) {
    for (size_t i = 0; i < block.size(); i++) {
        if (block[i] != (int16_t)((from + i) % 30000)) {
            return false;
        }
    }
    return true;
}

bool isConstant(std::vector<int16_t> const &block, int value, int tolerance = 0) {
    for (int16_t sample : block) {
        if (std::abs((int)sample - value) > tolerance) {
            return false;
        }
    }
    return true;
}

void TestPlaysASegmentFromItsStartAtItsHostTime() {
    Fixture f;
    CHECK_TRUE(f.enqueue(1000, {{1, ramp()}}));
    CHECK_TRUE(f.core.play(1000, 0, 0));
    CHECK_TRUE(isRamp(f.render(0), 0));
    CHECK_TRUE(isRamp(f.render(10), 480));
    CHECK_TRUE(isRamp(f.render(20), 960));
}

void TestStartsAtTheOffset() {
    Fixture f;
    f.enqueue(1000, {{1, ramp()}});
    f.core.play(1000, 0, 500);
    CHECK_TRUE(isRamp(f.render(0), 24000));
}

void TestZeroFillsWhenTheSegmentsAudioIsShort() {
    Fixture f;
    f.enqueue(1000, {{1, ramp(28800)}});
    f.core.play(1000, 0, 0);
    f.render(0);
    CHECK_TRUE(isConstant(f.render(700), 0));
}

void TestALaterPlaySupersedesAtItsStart() {
    Fixture f;
    f.enqueue(1000, {{1, ramp()}});
    f.enqueue(2000, {{1, constant(2222)}});
    f.core.play(1000, 0, 0);
    f.core.play(2000, 600000, 0);
    CHECK_TRUE(isRamp(f.render(590), 28320));
    CHECK_TRUE(isConstant(f.render(600), 2222));
}

void TestStartsAtTheHostTimeWhenTheDeviceStartsLate() {
    Fixture f;
    f.enqueue(1000, {{1, ramp()}});
    f.core.play(1000, 0, 0);
    CHECK_TRUE(isRamp(f.render(300), 14400));
}

void TestBurstyPullsStayContiguous() {
    Fixture f;
    f.enqueue(1000, {{1, ramp()}});
    f.core.play(1000, 0, 0);
    CHECK_TRUE(isRamp(f.render(0), 0));
    CHECK_TRUE(isRamp(f.render(30), 480));
    CHECK_TRUE(isRamp(f.render(30), 960));
    CHECK_TRUE(isRamp(f.render(30), 1440));
}

void TestResyncsAfterAGapLongerThanTheTolerance() {
    Fixture f;
    f.enqueue(1000, {{1, ramp()}});
    f.core.play(1000, 0, 0);
    f.render(0);
    CHECK_TRUE(isRamp(f.render(200), 9600));
}

void TestALateSegmentPlaysFromItsPosition() {
    Fixture f;
    f.core.play(1000, 0, 0);
    CHECK_TRUE(isConstant(f.render(100), 0));
    f.enqueue(1000, {{1, ramp()}});
    CHECK_TRUE(isRamp(f.render(110), 5280));
}

// Two consecutive segments of one continuing ramp, played back to back: what the controller does every second.
void enqueueContinuingRamp(Fixture &f) {
    f.enqueue(1000, {{1, ramp(48000, 0)}});
    f.enqueue(2000, {{1, ramp(48000, 48000)}});
    f.core.play(1000, 0, 0);
    f.core.play(2000, 1000000, 0);
}

void TestPullsOutOfPhaseStayContiguousAcrossSegments() {
    Fixture f;
    enqueueContinuingRamp(f);
    for (int64_t atMs = 3; atMs <= 1013; atMs += 10) {
        const std::vector<int16_t> block = f.render(atMs);
        if (!isRamp(block, (size_t)atMs * 48)) {
            std::printf("  discontinuity in the block rendered at %lld ms\n", (long long)atMs);
            CHECK_TRUE(false);
            break;
        }
    }
}

void TestABurstStraddlingTheBoundaryStaysContiguous() {
    Fixture f;
    enqueueContinuingRamp(f);
    f.render(0);
    f.render(985);
    // The device pulls three blocks at once just before the boundary; the second straddles it.
    CHECK_TRUE(isRamp(f.render(985), 47760));
    CHECK_TRUE(isRamp(f.render(985), 48240));
    CHECK_TRUE(isRamp(f.render(1015), 48720));
}

void TestALaggingDeviceStaysContiguousAcrossSegments() {
    Fixture f;
    enqueueContinuingRamp(f);
    f.render(0);
    // One late pull: the device then runs 20 ms behind the host clock, within the tolerance.
    size_t expected = 480;
    for (int64_t atUs = 30000; atUs <= 1030000; atUs += 10000) {
        f.now = atUs;
        std::vector<int16_t> block(480, 7);
        f.core.render(block.data(), 480, 1, 48000);
        if (!isRamp(block, expected)) {
            std::printf("  discontinuity at sample %zu\n", expected);
            CHECK_TRUE(false);
            break;
        }
        expected += 480;
    }
}

void TestEveryVolumeApplies() {
    {
        // More ssrcs with a volume than any fixed table holds: the first one's still applies.
        Fixture f;
        for (uint32_t ssrc = 1; ssrc <= 40; ssrc++) {
            f.core.setVolume(ssrc, 0.5f);
        }
        f.enqueue(1000, {{1, constant(1000)}});
        f.core.play(1000, 0, 0);
        CHECK_TRUE(isConstant(f.render(0), 500, 1));
    }
    {
        // Muted for me after the segment is queued: silent from the next block.
        Fixture f;
        f.enqueue(1000, {{1, constant(1000)}});
        f.core.play(1000, 0, 0);
        CHECK_TRUE(isConstant(f.render(0), 1000));
        f.core.setVolume(1, 0.0f);
        CHECK_TRUE(isConstant(f.render(10), 0));
    }
}

void TestCommandsDoNotPileUpWhileInactive() {
    {
        // Volumes that really change, while the device pulls an inactive core: the device still takes them.
        Fixture f;
        f.core.setActive(false);
        std::vector<int16_t> block(480, 7);
        for (int i = 0; i < 400; i++) {
            f.core.setVolume(100 + (uint32_t)(i % 20), 0.25f + 0.001f * (float)i);
            CHECK_TRUE(!f.core.render(block.data(), 480, 1, 48000));
        }
        CHECK_TRUE(isConstant(block, 7));
        CHECK_TRUE(f.enqueue(1000, {{1, ramp()}}));
        CHECK_TRUE(f.core.play(1000, 0, 0));
        f.core.setActive(true);
        CHECK_TRUE(isRamp(f.render(0), 0));
    }
    {
        // The app sets every participant's volume on every update, unchanged or not, and the device may not pull at
        // all: an unchanged volume queues nothing.
        Fixture f;
        f.core.setActive(false);
        for (int update = 0; update < 100; update++) {
            for (uint32_t ssrc = 101; ssrc <= 110; ssrc++) {
                f.core.setVolume(ssrc, 0.5f);
            }
            f.core.setVolume(111, 1.0f);
        }
        CHECK_TRUE(f.enqueue(1000, {{1, ramp()}}));
        CHECK_TRUE(f.core.play(1000, 0, 0));
    }
}

void TestAnEntryStartsAtItsStartSample() {
    Fixture f;
    f.enqueueEntries(1000, {{1, ramp(24000), 24000}});
    f.core.play(1000, 0, 0);
    CHECK_TRUE(isConstant(f.render(0), 0));
    // The entry's first sample is the segment's sample 24 000.
    CHECK_TRUE(isRamp(f.render(500), 0));
}

void TestAnSsrcWithTwoEntriesPlaysBoth() {
    Fixture f;
    f.enqueueEntries(1000, {{1, constant(1000, 9600), 0}, {1, constant(2000, 9600), 24000}});
    f.core.play(1000, 0, 0);
    CHECK_TRUE(isConstant(f.render(0), 1000));
    CHECK_TRUE(isConstant(f.render(300), 0));
    CHECK_TRUE(isConstant(f.render(500), 2000));
}

void TestTwelveSsrcsInOneSegmentAllMix() {
    Fixture f;
    std::vector<Fixture::Entry> entries;
    for (uint32_t ssrc = 1; ssrc <= 12; ssrc++) {
        entries.push_back({ssrc, constant(100), 0});
    }
    CHECK_TRUE(f.enqueueEntries(1000, entries));
    f.core.play(1000, 0, 0);
    CHECK_TRUE(isConstant(f.render(0), 1200, 1));
}

void TestGainAndMix() {
    {
        Fixture f;
        f.core.setVolume(1, 0.5f);
        f.enqueue(1000, {{1, constant(1000)}, {2, constant(2000)}});
        f.core.play(1000, 0, 0);
        CHECK_TRUE(isConstant(f.render(0), 2500, 1));
    }
    {
        Fixture f;
        f.core.setVolume(1, 1.005f);
        f.enqueue(1000, {{1, constant(1000)}});
        f.core.play(1000, 0, 0);
        CHECK_TRUE(isConstant(f.render(0), 1000));
    }
    {
        // A volume set before its ssrc's first segment applies when the ssrc appears.
        Fixture f;
        f.core.setVolume(3, 0.5f);
        f.enqueue(1000, {{3, constant(1000)}});
        f.core.play(1000, 0, 0);
        CHECK_TRUE(isConstant(f.render(0), 500, 1));
    }
}

double mean(std::vector<int16_t> const &block) {
    double sum = 0.0;
    for (int16_t sample : block) {
        sum += sample;
    }
    return sum / (double)block.size();
}

void TestResamplesTo44100StereoAndFollowsRouteChanges() {
    Fixture f;
    f.enqueue(1000, {{1, constant(10000)}});
    f.core.play(1000, 0, 0);
    struct Format {
        size_t channels;
        uint32_t rate;
    };
    int64_t at = 0;
    for (Format format : {Format{1, 48000}, Format{2, 44100}, Format{1, 16000}, Format{2, 48000}}) {
        std::vector<int16_t> block;
        for (int i = 0; i < 8; i++) {
            block = f.render(at, format.channels, format.rate);
            at += 10;
            CHECK_TRUE(block.size() == format.rate / 100 * format.channels);
        }
        if (format.channels == 2) {
            for (size_t i = 0; i + 1 < block.size(); i += 2) {
                CHECK_TRUE(block[i] == block[i + 1]);
            }
        }
        CHECK_TRUE(std::fabs(mean(block) - 10000.0) < 500.0);
    }
}

void TestInactiveLeavesTheBufferUntouched() {
    Fixture f;
    f.enqueue(1000, {{1, ramp()}});
    f.core.play(1000, 0, 0);
    f.core.setActive(false);
    std::vector<int16_t> block(480, 7);
    CHECK_TRUE(!f.core.render(block.data(), 480, 1, 48000));
    CHECK_TRUE(isConstant(block, 7));
    // A block that is not 10 ms is refused too.
    f.core.setActive(true);
    std::vector<int16_t> odd(256, 7);
    CHECK_TRUE(!f.core.render(odd.data(), 256, 1, 48000));
    CHECK_TRUE(isConstant(odd, 7));
}

void TestActiveWithNothingDueWritesSilence() {
    Fixture f;
    CHECK_TRUE(isConstant(f.render(0), 0));
}

void TestEnqueueFailsWhenFullAndRecovers() {
    Fixture f;
    for (int i = 0; i < 64; i++) {
        CHECK_TRUE(f.enqueue(1000 + 1000 * i, {{1, constant(1, 480)}}));
    }
    CHECK_TRUE(!f.enqueue(65000, {{1, constant(1, 480)}}));
    // Playing 11 000 retires the ten segments before it; the next control call frees them.
    f.core.play(11000, 0, 0);
    f.render(0);
    for (int i = 0; i < 10; i++) {
        CHECK_TRUE(f.enqueue(65000 + 1000 * i, {{1, constant(1, 480)}}));
    }
    CHECK_TRUE(!f.enqueue(75000, {{1, constant(1, 480)}}));
}

void TestTheDefaultClockIsCACurrentMediaTimes() {
    double core = (double)broadcast_audio::defaultClockMicroseconds() / 1e6;
    double media = CACurrentMediaTime();
    CHECK_TRUE(std::fabs(core - media) < 0.001);
}

} // namespace

int main() {
    TestPlaysASegmentFromItsStartAtItsHostTime();
    TestStartsAtTheOffset();
    TestZeroFillsWhenTheSegmentsAudioIsShort();
    TestALaterPlaySupersedesAtItsStart();
    TestStartsAtTheHostTimeWhenTheDeviceStartsLate();
    TestBurstyPullsStayContiguous();
    TestResyncsAfterAGapLongerThanTheTolerance();
    TestALateSegmentPlaysFromItsPosition();
    TestAnEntryStartsAtItsStartSample();
    TestAnSsrcWithTwoEntriesPlaysBoth();
    TestTwelveSsrcsInOneSegmentAllMix();
    TestPullsOutOfPhaseStayContiguousAcrossSegments();
    TestABurstStraddlingTheBoundaryStaysContiguous();
    TestALaggingDeviceStaysContiguousAcrossSegments();
    TestEveryVolumeApplies();
    TestCommandsDoNotPileUpWhileInactive();
    TestGainAndMix();
    TestResamplesTo44100StereoAndFollowsRouteChanges();
    TestInactiveLeavesTheBufferUntouched();
    TestActiveWithNothingDueWritesSilence();
    TestEnqueueFailsWhenFullAndRecovers();
    TestTheDefaultClockIsCACurrentMediaTimes();
    if (g_failures != 0) {
        std::printf("%d failure(s)\n", g_failures);
        return 1;
    }
    std::printf("all broadcast audio core tests passed\n");
    return 0;
}
