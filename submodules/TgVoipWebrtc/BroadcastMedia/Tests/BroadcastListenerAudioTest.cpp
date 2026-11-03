// Host test for the listener-audio decoder: the same bytes through the engine's own AudioStreamingPart (its test-only
// copy, Tests/EngineReference/) and through broadcast_media must give the same audio per ssrc.
// Run: ./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TgVoipWebrtc:broadcast_listener_audio_test --test_output=errors

#include "BroadcastListenerAudio.h"
#include "OggOpusTestWriter.h"

#include "BroadcastAudioCore.h"
#include "BroadcastAudioCoreBridge.h"

#include <TgVoipWebrtc/BroadcastAudioCoreC.h>
#include <TgVoipWebrtc/BroadcastMediaC.h>

#include "EngineReference/AudioStreamingPart.h"
#include "EngineReference/AudioStreamingPartPersistentDecoder.h"

#include <cmath>
#include <cstdio>
#include <map>
#include <string>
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

using broadcast_media_test::ChannelUpdate;
using broadcast_media_test::OggOpusPartSpec;
using broadcast_media_test::writeOggOpusPart;

using PerSsrc = std::map<uint32_t, std::vector<int16_t>>;

double toneFrequency(int channel) {
    return 300.0 + 170.0 * (double)channel;
}

std::vector<int16_t> tone(double frequency, size_t offset = 0) {
    std::vector<int16_t> result(48000);
    for (size_t i = 0; i < result.size(); i++) {
        result[i] = (int16_t)(8000.0 * std::sin(2.0 * M_PI * frequency * (double)(offset + i) / 48000.0));
    }
    return result;
}

// `channels` channels of distinct tones, channel c mapped to ssrc 100 + c from frame 0.
OggOpusPartSpec tonesSpec(int channels, size_t offset = 0) {
    OggOpusPartSpec spec;
    for (int c = 0; c < channels; c++) {
        spec.channels.push_back(tone(toneFrequency(c), offset));
        spec.updates.push_back(ChannelUpdate{0, c, (uint32_t)(100 + c)});
    }
    return spec;
}

// The engine: AudioStreamingPart(bytes, "ogg", false), its 10 ms outputs concatenated per ssrc.
PerSsrc engineDecode(engine_reference::AudioStreamingPartPersistentDecoder &decoder, std::vector<uint8_t> bytes, int *durationMs = nullptr) {
    engine_reference::AudioStreamingPart part(std::move(bytes), "ogg", false);
    if (durationMs) {
        *durationMs = part.getRemainingMilliseconds();
    }
    PerSsrc result;
    while (true) {
        const auto channels = part.get10msPerChannel(decoder);
        if (channels.empty()) {
            break;
        }
        for (auto const &channel : channels) {
            auto &samples = result[channel.ssrc];
            samples.insert(samples.end(), channel.pcmData.begin(), channel.pcmData.end());
        }
    }
    return result;
}

// Ours, each span expanded to the engine's length with zeros (an ssrc the engine lists but never mapped is all zeros,
// and ours omits it).
bool sameAsEngine(PerSsrc const &engine, std::optional<broadcast_media::DecodedListenerAudio> const &ours, bool verbose = true) {
    PerSsrc expanded;
    for (auto const &it : engine) {
        expanded[it.first] = std::vector<int16_t>(it.second.size(), 0);
    }
    if (ours) {
        for (auto const &ssrc : ours->ssrcs) {
            auto it = expanded.find(ssrc.ssrc);
            if (it == expanded.end()) {
                if (verbose) {
                    std::printf("  ssrc %u is ours only\n", ssrc.ssrc);
                }
                return false;
            }
            if (ssrc.startSample + ssrc.samples.size() > it->second.size()) {
                if (verbose) {
                    std::printf("  ssrc %u: span [%zu, %zu) beyond the engine's %zu samples\n", ssrc.ssrc, ssrc.startSample, ssrc.startSample + ssrc.samples.size(), it->second.size());
                }
                return false;
            }
            std::copy(ssrc.samples.begin(), ssrc.samples.end(), it->second.begin() + (long)ssrc.startSample);
        }
    }
    for (auto const &it : engine) {
        auto const &mine = expanded[it.first];
        if (mine != it.second) {
            if (verbose) {
                size_t first = 0;
                while (first < mine.size() && mine[first] == it.second[first]) {
                    first++;
                }
                std::printf("  ssrc %u differs from sample %zu of %zu\n", it.first, first, mine.size());
            }
            return false;
        }
    }
    return true;
}

double goertzelPower(std::vector<int16_t> const &samples, size_t from, size_t count, double frequency) {
    const double coefficient = 2.0 * std::cos(2.0 * M_PI * frequency / 48000.0);
    double s1 = 0.0;
    double s2 = 0.0;
    for (size_t i = from; i < from + count && i < samples.size(); i++) {
        const double s0 = (double)samples[i] + coefficient * s1 - s2;
        s2 = s1;
        s1 = s0;
    }
    return s1 * s1 + s2 * s2 - coefficient * s1 * s2;
}

broadcast_media::SsrcAudio const *findSsrc(broadcast_media::DecodedListenerAudio const &audio, uint32_t ssrc) {
    for (auto const &entry : audio.ssrcs) {
        if (entry.ssrc == ssrc) {
            return &entry;
        }
    }
    return nullptr;
}

void TestMatchesTheEngineOnEveryChannelCount() {
    for (int channels : {1, 2, 3, 5, 6, 8}) {
        const auto part = writeOggOpusPart(tonesSpec(channels));
        CHECK_TRUE(!part.empty());
        engine_reference::AudioStreamingPartPersistentDecoder engineDecoder;
        const auto engine = engineDecode(engineDecoder, part);
        const auto ours = broadcast_media::decodeListenerAudio(part.data(), part.size());
        CHECK_TRUE(ours.has_value());
        CHECK_TRUE(engine.size() == (size_t)channels);
        if (!sameAsEngine(engine, ours)) {
            std::printf("  with %d channels\n", channels);
            CHECK_TRUE(false);
        }
    }
}

void TestMatchesTheEngineAcrossMidPartUpdates() {
    OggOpusPartSpec spec = tonesSpec(8);
    // Frame 30: channel 1 gets a new speaker, evicting ssrc 101.
    spec.updates.push_back(ChannelUpdate{30, 1, 201});
    // Frame 60: ssrc 105 moves to channel 3, evicting channel 3's ssrc 103 and its own entry on channel 5.
    spec.updates.push_back(ChannelUpdate{60, 3, 105});
    // Frame 70: two more new speakers.
    spec.updates.push_back(ChannelUpdate{70, 5, 202});
    spec.updates.push_back(ChannelUpdate{70, 6, 203});
    const auto part = writeOggOpusPart(spec);
    engine_reference::AudioStreamingPartPersistentDecoder engineDecoder;
    const auto engine = engineDecode(engineDecoder, part);
    const auto ours = broadcast_media::decodeListenerAudio(part.data(), part.size());
    CHECK_TRUE(ours.has_value());
    CHECK_TRUE(sameAsEngine(engine, ours));
    CHECK_TRUE(engine.size() == 11);
    if (ours) {
        CHECK_TRUE(ours->ssrcs.size() == 11);
        const auto evicted = findSsrc(*ours, 101);
        CHECK_TRUE(evicted && evicted->startSample == 0 && evicted->samples.size() == 14400);
        const auto replacement = findSsrc(*ours, 201);
        CHECK_TRUE(replacement && replacement->startSample == 14400);
    }
}

// The engine decodes each listener part with a fresh Opus decoder: every MediaSegment of the old engine's
// StreamingMediaContext carried its own (the persistent one serves only unified AAC).
void TestMatchesTheEngineAcrossConsecutiveParts() {
    for (int index = 0; index < 3; index++) {
        const auto part = writeOggOpusPart(tonesSpec(3, (size_t)index * 48000));
        engine_reference::AudioStreamingPartPersistentDecoder engineDecoder;
        const auto engine = engineDecode(engineDecoder, part);
        const auto ours = broadcast_media::decodeListenerAudio(part.data(), part.size());
        if (!sameAsEngine(engine, ours)) {
            std::printf("  part %d of a sequence\n", index);
            CHECK_TRUE(false);
        }
    }
}

void TestInfoMatchesTheEngine() {
    {
        OggOpusPartSpec spec = tonesSpec(2);
        spec.videoEndpoints = {{1, "a"}, {4, "b"}};
        const auto part = writeOggOpusPart(spec);
        engine_reference::AudioStreamingPart enginePart(std::vector<uint8_t>(part), "ogg", false);
        const auto info = broadcast_media::readListenerAudioInfo(part.data(), part.size());
        CHECK_TRUE(info.has_value());
        if (info) {
            CHECK_TRUE(info->durationMs == enginePart.getRemainingMilliseconds());
            CHECK_TRUE(info->durationMs > 900 && info->durationMs <= 1000);
            auto videoChannels = info->videoChannels;
            CHECK_TRUE(videoChannels.size() == 2);
            CHECK_TRUE(videoChannels["a"] == 2);
            CHECK_TRUE(videoChannels["b"] == 5);
            for (auto const &it : enginePart.getEndpointMapping()) {
                CHECK_TRUE(videoChannels[it.first] == it.second + 1);
            }
        }
        BroadcastListenerAudioInfo cInfo = {};
        CHECK_TRUE(BroadcastListenerAudioReadInfo(part.data(), part.size(), &cInfo));
        CHECK_TRUE(cInfo.endpointCount == 2);
        CHECK_TRUE(std::string(cInfo.endpoints[0].endpointId) == "a" && cInfo.endpoints[0].channelId == 2);
        CHECK_TRUE(std::string(cInfo.endpoints[1].endpointId) == "b" && cInfo.endpoints[1].channelId == 5);
    }
    {
        // Three endpoints for two mask bits: no mapping at all, as the engine.
        OggOpusPartSpec spec = tonesSpec(2);
        spec.videoEndpoints = {{1, "a"}, {4, "b"}};
        spec.overrideEndpoints = true;
        spec.endpointsOverride = "a b c";
        const auto part = writeOggOpusPart(spec);
        const auto info = broadcast_media::readListenerAudioInfo(part.data(), part.size());
        CHECK_TRUE(info.has_value() && info->videoChannels.empty());
    }
    {
        // No speakers (an empty map, as the testbench server sends) or no map at all: the engine reports no audio
        // length, so the controller moves on as soon as the next segment is ready.
        OggOpusPartSpec emptyMap = tonesSpec(2);
        emptyMap.updates.clear();
        OggOpusPartSpec noMap = tonesSpec(2);
        noMap.writeChannelMap = false;
        for (auto const &spec : {emptyMap, noMap}) {
            const auto part = writeOggOpusPart(spec);
            engine_reference::AudioStreamingPart enginePart(std::vector<uint8_t>(part), "ogg", false);
            const auto info = broadcast_media::readListenerAudioInfo(part.data(), part.size());
            CHECK_TRUE(info.has_value());
            if (info) {
                CHECK_TRUE(info->durationMs == enginePart.getRemainingMilliseconds());
                CHECK_TRUE(info->durationMs == 0);
            }
        }
    }
    {
        const std::vector<uint8_t> garbage(500, 0x42);
        CHECK_TRUE(!broadcast_media::readListenerAudioInfo(garbage.data(), garbage.size()).has_value());
    }
}

void TestTonesLandOnTheirSsrcs() {
    const auto part = writeOggOpusPart(tonesSpec(6));
    const auto ours = broadcast_media::decodeListenerAudio(part.data(), part.size());
    CHECK_TRUE(ours.has_value());
    if (!ours) {
        return;
    }
    for (int c = 0; c < 6; c++) {
        const auto entry = findSsrc(*ours, (uint32_t)(100 + c));
        CHECK_TRUE(entry != nullptr);
        if (!entry) {
            continue;
        }
        int dominant = -1;
        double best = 0.0;
        for (int candidate = 0; candidate < 6; candidate++) {
            const double power = goertzelPower(entry->samples, 4800, 24000, toneFrequency(candidate));
            if (power > best) {
                best = power;
                dominant = candidate;
            }
        }
        if (dominant != c) {
            std::printf("  ssrc %d carries channel %d's tone\n", 100 + c, dominant);
            CHECK_TRUE(false);
        }
    }
}

void TestNoMetadataGivesNoAudio() {
    OggOpusPartSpec spec = tonesSpec(2);
    spec.writeChannelMap = false;
    const auto part = writeOggOpusPart(spec);
    const auto ours = broadcast_media::decodeListenerAudio(part.data(), part.size());
    CHECK_TRUE(ours.has_value() && ours->ssrcs.empty());
    engine_reference::AudioStreamingPartPersistentDecoder engineDecoder;
    CHECK_TRUE(engineDecode(engineDecoder, part).empty());
}

void TestCorruptPartsMatchTheEngine() {
    const auto part = writeOggOpusPart(tonesSpec(3));
    std::vector<std::vector<uint8_t>> variants;
    for (double fraction : {0.25, 0.5, 0.99}) {
        variants.emplace_back(part.begin(), part.begin() + (long)((double)part.size() * fraction));
    }
    for (int i = 0; i < 20; i++) {
        auto flipped = part;
        flipped[(size_t)(i * 7919 + 31) % flipped.size()] ^= 0x5a;
        variants.push_back(flipped);
    }
    int index = 0;
    for (auto const &bytes : variants) {
        engine_reference::AudioStreamingPartPersistentDecoder engineDecoder;
        const auto engine = engineDecode(engineDecoder, bytes);
        const auto ours = broadcast_media::decodeListenerAudio(bytes.data(), bytes.size());
        if (!sameAsEngine(engine, ours)) {
            std::printf("  corrupt variant %d\n", index);
            CHECK_TRUE(false);
        }
        index++;
    }
}

void TestDecodeIntoTheCore() {
    const auto part = writeOggOpusPart(tonesSpec(2));
    const auto reference = broadcast_media::decodeListenerAudio(part.data(), part.size());
    CHECK_TRUE(reference.has_value() && reference->ssrcs.size() == 2);
    if (!reference) {
        return;
    }
    // Through the C API: decoded on another thread, handed to the core on this one.
    BroadcastAudioCoreRef core = BroadcastAudioCoreCreate();
    BroadcastListenerAudioPartRef decoded = nullptr;
    std::thread decodeThread([&] {
        decoded = BroadcastListenerAudioDecode(part.data(), part.size());
    });
    decodeThread.join();
    CHECK_TRUE(decoded != nullptr);
    if (!decoded) {
        BroadcastAudioCoreRelease(core);
        return;
    }
    CHECK_TRUE(BroadcastListenerAudioPartEnqueue(decoded, core, 1000));
    // Played from 100 ms ago: the next block is well inside the tones.
    CHECK_TRUE(BroadcastAudioCorePlay(core, 1000, BroadcastAudioCoreNow(core) - 0.1, 0));
    BroadcastAudioCoreSetActive(core, true);
    {
        std::vector<int16_t> block(480, 0);
        CHECK_TRUE(BroadcastAudioCoreShared(core)->render(block.data(), 480, 1, 48000));
        int peak = 0;
        for (int16_t sample : block) {
            peak = std::max(peak, std::abs((int)sample));
        }
        CHECK_TRUE(peak > 1000);
    }
    // On a fixed clock, the first block is the part's first 10 ms, mixed: within one sample of the sum.
    auto shared = std::make_shared<broadcast_audio::Core>([] { return (int64_t)0; });
    CHECK_TRUE(broadcast_media::enqueueListenerAudio(*shared, 1000, *reference));
    shared->play(1000, 0, 0);
    shared->setActive(true);
    std::vector<int16_t> block(480, 7);
    CHECK_TRUE(shared->render(block.data(), 480, 1, 48000));
    bool mixed = true;
    for (size_t i = 0; i < 480; i++) {
        const int sum = (int)reference->ssrcs[0].samples[i] + (int)reference->ssrcs[1].samples[i];
        if (std::abs((int)block[i] - sum) > 1) {
            mixed = false;
        }
    }
    CHECK_TRUE(mixed);
    BroadcastListenerAudioPartRelease(decoded);
    BroadcastAudioCoreRelease(core);
    // Bytes the decoder cannot read give no part.
    const std::vector<uint8_t> garbage(500, 0x42);
    CHECK_TRUE(BroadcastListenerAudioDecode(garbage.data(), garbage.size()) == nullptr);
}

} // namespace

int main() {
    TestMatchesTheEngineOnEveryChannelCount();
    TestMatchesTheEngineAcrossMidPartUpdates();
    TestMatchesTheEngineAcrossConsecutiveParts();
    TestInfoMatchesTheEngine();
    TestTonesLandOnTheirSsrcs();
    TestNoMetadataGivesNoAudio();
    TestCorruptPartsMatchTheEngine();
    TestDecodeIntoTheCore();
    if (g_failures != 0) {
        std::printf("%d failure(s)\n", g_failures);
        return 1;
    }
    std::printf("all broadcast listener audio tests passed\n");
    return 0;
}
