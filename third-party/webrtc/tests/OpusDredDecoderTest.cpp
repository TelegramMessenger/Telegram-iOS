// The Opus decoder's DRED recovery frames and capped concealment (TGCALLS PATCH: Opus DRED; design
// docs/superpowers/specs/2026-11-26-opus-dred-group-calls-design.md). With the field trial WebRTC-Audio-OpusDred, a
// packet that follows lost audio yields extra 10 ms frames rebuilt from its DRED, below in-band FEC in priority; with
// WebRTC-Audio-OpusGeneratePlc too, Opus's concealment stops after 1 s of one gap so NetEq can reach its muted state.
//
//   ./build-input/bazel-9.2.0-darwin-arm64 test //third-party/webrtc:opus_dred_decoder_test --test_output=errors

#include <algorithm>
#include <cstdio>
#include <memory>
#include <string>
#include <vector>

#include "api/audio_codecs/audio_decoder.h"
#include "api/audio_codecs/opus/audio_decoder_opus.h"
#include "api/environment/environment_factory.h"
#include "api/field_trials.h"
#include "modules/audio_coding/codecs/opus/opus_interface.h"
#include "rtc_base/buffer.h"
#include "OpusDredTestSignal.h"

namespace {

int g_failures = 0;

#define CHECK_TRUE(cond)                                                  \
    do {                                                                  \
        if (!(cond)) {                                                    \
            std::printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);   \
            g_failures++;                                                 \
        }                                                                 \
    } while (0)

constexpr uint32_t kTimestamp = 1000000;
constexpr int kDredTrialOnly = 1;
constexpr int kDredAndPlcTrials = 2;

webrtc::Environment MakeEnv(int trials) {
    std::string value;
    if (trials >= kDredTrialOnly) {
        value += "WebRTC-Audio-OpusDred/Enabled/";
    }
    if (trials >= kDredAndPlcTrials) {
        value += "WebRTC-Audio-OpusGeneratePlc/Enabled/";
    }
    return webrtc::CreateEnvironment(std::make_unique<webrtc::FieldTrials>(value));
}

std::unique_ptr<webrtc::AudioDecoder> MakeDecoder(
    const webrtc::Environment& env, int channels = 1, int sample_rate_hz = 48000,
    std::shared_ptr<const std::vector<uint8_t>> weights = opus_dred_test::DnnWeights()) {
    webrtc::AudioDecoderOpus::Config config;
    config.sample_rate_hz = sample_rate_hz;
    config.num_channels = channels;
    config.dnn_weights = std::move(weights);
    return webrtc::AudioDecoderOpus::MakeAudioDecoder(env, config);
}

// The group sender's packets over 3 s of the voiced signal.
const std::vector<webrtc::Buffer>& GroupPackets() {
    static const std::vector<webrtc::Buffer> packets = [] {
        const webrtc::Environment env = webrtc::CreateEnvironment();
        return opus_dred_test::EncodeWithDred(env, opus_dred_test::GroupDredConfig(),
                                              opus_dred_test::MakeVoicedTestSignal(48000, 3000));
    }();
    return packets;
}

enum class Fec { kAny, kWith, kWithout };

// The last packet whose DRED reaches at least `minimum` samples beyond its silent tail (and, if asked, that does or
// does not carry in-band FEC: libopus codes FEC only in its SILK layer, so some packets have none).
size_t PacketWithReach(int minimum, Fec fec = Fec::kAny) {
    const auto& packets = GroupPackets();
    for (size_t i = packets.size(); i-- > 0;) {
        int end = 0;
        const int reach = opus_dred_test::DredReach(packets[i], &end);
        const bool hasFec = opus_packet_has_lbrr(packets[i].data(), static_cast<opus_int32>(packets[i].size())) > 0;
        if (reach - end >= minimum && (fec == Fec::kAny || hasFec == (fec == Fec::kWith))) {
            return i;
        }
    }
    return packets.size();
}

webrtc::Buffer Copy(const webrtc::Buffer& b) { return webrtc::Buffer(b.data(), b.size()); }

int CountPriority(const std::vector<webrtc::AudioDecoder::ParseResult>& results, int priority) {
    int n = 0;
    for (const auto& r : results) {
        if (r.priority == priority) {
            n++;
        }
    }
    return n;
}

// In-band FEC duration of `p` (samples), 0 if it carries none.
uint32_t FecDuration(webrtc::AudioDecoder& decoder, const webrtc::Buffer& p) {
    if (!decoder.PacketHasFec(p.data(), p.size())) {
        return 0;
    }
    const int d = decoder.PacketDurationRedundant(p.data(), p.size());
    return d > 0 ? static_cast<uint32_t>(d) : 0;
}

// Decodes the packets before `index` so the decoder state is that of a live stream.
void DecodeHistory(webrtc::AudioDecoder& decoder, size_t index) {
    std::vector<int16_t> out(5760 * 2);
    webrtc::AudioDecoder::SpeechType type;
    const auto& packets = GroupPackets();
    for (size_t i = index >= 10 ? index - 10 : 0; i + 5 < index; i++) {
        decoder.Decode(packets[i].data(), packets[i].size(), 48000, out.size() * sizeof(int16_t), out.data(), &type);
    }
}

void testTrialOffIsParsePayload() {
    const auto env = MakeEnv(0);
    auto decoder = MakeDecoder(env);
    const auto& p = GroupPackets()[PacketWithReach(14400)];
    const auto plain = decoder->ParsePayload(Copy(p), kTimestamp);
    const auto withGap = decoder->ParsePayloadWithGap(Copy(p), kTimestamp, 14400);
    CHECK_TRUE(plain.size() == withGap.size());
    for (size_t i = 0; i < plain.size() && i < withGap.size(); i++) {
        CHECK_TRUE(plain[i].priority == withGap[i].priority);
        CHECK_TRUE(plain[i].timestamp == withGap[i].timestamp);
    }
}

void checkGapFilledEndingAtFec(Fec which) {
    const auto env = MakeEnv(kDredTrialOnly);
    auto decoder = MakeDecoder(env);
    const size_t index = PacketWithReach(14400, which);
    CHECK_TRUE(index < GroupPackets().size());
    if (index >= GroupPackets().size()) {
        return;
    }
    const auto& p = GroupPackets()[index];
    const uint32_t fec = FecDuration(*decoder, p);
    std::printf("testGapFilledEndingAtFec: packet %zu, %zu bytes, FEC %u samples\n", index, p.size(), fec);
    CHECK_TRUE((fec > 0) == (which == Fec::kWith));
    DecodeHistory(*decoder, index);
    auto results = decoder->ParsePayloadWithGap(Copy(p), kTimestamp, 14400);

    CHECK_TRUE(CountPriority(results, 0) == 1);
    CHECK_TRUE(CountPriority(results, 1) == (fec > 0 ? 1 : 0));
    std::vector<uint32_t> dredTimestamps;
    for (auto& r : results) {
        if (r.priority == 0) {
            CHECK_TRUE(r.timestamp == kTimestamp);
        } else if (r.priority == 1) {
            CHECK_TRUE(r.timestamp == kTimestamp - fec);
        } else {
            CHECK_TRUE(r.priority == 2);
            dredTimestamps.push_back(r.timestamp);
            CHECK_TRUE(r.frame->Duration() == 480);
        }
    }
    // Pieces end where in-band FEC begins, or where the DRED's silent tail begins (dred_end), whichever is farther.
    int dredEnd = 0;
    opus_dred_test::DredReach(p, &dredEnd);
    const uint32_t nearest = std::max<uint32_t>(fec, static_cast<uint32_t>(dredEnd));
    const uint32_t expectedCount = (14400 - nearest) / 480;
    CHECK_TRUE(dredTimestamps.size() == expectedCount);
    for (size_t i = 0; i < dredTimestamps.size(); i++) {
        CHECK_TRUE(dredTimestamps[i] == kTimestamp - 14400 + 480 * static_cast<uint32_t>(i));
    }
    // Decode the rebuilt frames oldest first, as NetEq would.
    for (auto& r : results) {
        if (r.priority != 2) {
            continue;
        }
        std::vector<int16_t> out(5760 * 2);
        const auto decoded = r.frame->Decode(std::span<int16_t>(out.data(), out.size()));
        CHECK_TRUE(decoded.has_value() && decoded->num_decoded_samples == 480);
    }
}

void testGapFilledEndingAtFec() {
    checkGapFilledEndingAtFec(Fec::kWith);
    checkGapFilledEndingAtFec(Fec::kWithout);
}

void testGapLongerThanReach() {
    const auto env = MakeEnv(kDredTrialOnly);
    auto decoder = MakeDecoder(env);
    const size_t index = PacketWithReach(14400);
    if (index >= GroupPackets().size()) {
        CHECK_TRUE(false);
        return;
    }
    const auto& p = GroupPackets()[index];
    const int reach = opus_dred_test::DredReach(p);
    CHECK_TRUE(reach > 0 && reach <= 49920);
    const auto results = decoder->ParsePayloadWithGap(Copy(p), kTimestamp, 240000);
    CHECK_TRUE(CountPriority(results, 2) > 0);
    for (const auto& r : results) {
        if (r.priority == 2) {
            CHECK_TRUE(kTimestamp - r.timestamp <= static_cast<uint32_t>(reach));
        }
    }
}

// A packet after a pause: libopus leaves the newest `dred_end` samples of its DRED unencoded (silent latents), so the
// DRED covers offsets (dred_end, reach] before the packet. The pieces must come from there: up to `reach` back for a
// long gap, and none nearer than dred_end (they would hold no DRED, yet count as recovered and play late).
void testWindowWithSilentDredTail() {
    const auto env = MakeEnv(kDredTrialOnly);
    std::vector<int16_t> pcm = opus_dred_test::MakeVoicedTestSignal(48000, 2000);
    pcm.resize(pcm.size() + 48000 * 400 / 1000, 0);  // 400 ms of silence
    const auto packets = opus_dred_test::EncodeWithDred(webrtc::CreateEnvironment(), opus_dred_test::GroupDredConfig(), pcm);
    size_t index = packets.size();
    int reach = 0, dredEnd = 0;
    for (size_t i = 0; i < packets.size(); i++) {
        int end = 0;
        const int r = opus_dred_test::DredReach(packets[i], &end);
        if (end >= 960 && r - end >= 4800) {
            index = i;
            reach = r;
            dredEnd = end;
            break;
        }
    }
    std::printf("testWindowWithSilentDredTail: packet %zu, reach %d, dred_end %d\n", index, reach, dredEnd);
    CHECK_TRUE(index < packets.size());
    if (index >= packets.size()) {
        return;
    }
    auto decoder = MakeDecoder(env);
    const uint32_t fec = FecDuration(*decoder, packets[index]);
    const auto results = decoder->ParsePayloadWithGap(Copy(packets[index]), kTimestamp, static_cast<uint32_t>(reach) + 9600);
    uint32_t farthest = 0;
    bool anyTooNear = false;
    for (const auto& r : results) {
        if (r.priority != 2) {
            continue;
        }
        const uint32_t offset = kTimestamp - r.timestamp;
        farthest = std::max(farthest, offset);
        if (offset < std::max<uint32_t>(fec, static_cast<uint32_t>(dredEnd)) + 480) {
            anyTooNear = true;
        }
    }
    CHECK_TRUE(farthest == static_cast<uint32_t>(reach) / 480 * 480);
    CHECK_TRUE(!anyTooNear);
}

void testGapShorterThanFec() {
    const auto env = MakeEnv(kDredTrialOnly);
    auto decoder = MakeDecoder(env);
    const auto& p = GroupPackets()[PacketWithReach(14400, Fec::kWith)];
    const uint32_t fec = FecDuration(*decoder, p);
    CHECK_TRUE(fec > 0);
    const auto results = decoder->ParsePayloadWithGap(Copy(p), kTimestamp, fec);
    CHECK_TRUE(CountPriority(results, 2) == 0);
}

void testMalformedOrForeignDredIgnored() {
    const auto env = MakeEnv(kDredTrialOnly);
    const auto& p = GroupPackets()[PacketWithReach(14400)];

    // Truncated to half.
    {
        auto decoder = MakeDecoder(env);
        const auto results = decoder->ParsePayloadWithGap(webrtc::Buffer(p.data(), p.size() / 2), kTimestamp, 14400);
        CHECK_TRUE(CountPriority(results, 2) == 0);
    }
    // The padding (where DRED rides) overwritten.
    {
        const unsigned char* frames[48];
        opus_int16 sizes[48];
        unsigned char toc = 0;
        int payloadOffset = 0;
        const int count = opus_packet_parse(p.data(), static_cast<opus_int32>(p.size()), &toc, frames, sizes,
                                            &payloadOffset);
        CHECK_TRUE(count > 0);
        if (count > 0) {
            const size_t paddingStart = static_cast<size_t>(frames[count - 1] + sizes[count - 1] - p.data());
            CHECK_TRUE(paddingStart < p.size());
            webrtc::Buffer corrupted(p.data(), p.size());
            for (size_t i = paddingStart; i < corrupted.size(); i++) {
                corrupted.data()[i] = 0xA5;
            }
            auto decoder = MakeDecoder(env);
            const auto results = decoder->ParsePayloadWithGap(std::move(corrupted), kTimestamp, 14400);
            CHECK_TRUE(CountPriority(results, 2) == 0);
            CHECK_TRUE(CountPriority(results, 0) == 1);
        }
    }
    // A sender without DRED.
    {
        webrtc::AudioEncoderOpusConfig config = opus_dred_test::GroupDredConfig();
        config.dred_duration_10ms = 0;
        const auto plain = opus_dred_test::EncodeWithDred(webrtc::CreateEnvironment(), config,
                                                          opus_dred_test::MakeVoicedTestSignal(48000, 1000));
        auto decoder = MakeDecoder(env);
        const auto results = decoder->ParsePayloadWithGap(Copy(plain.back()), kTimestamp, 14400);
        CHECK_TRUE(CountPriority(results, 2) == 0);
    }
}

void testStereoDecoderDredPiece() {
    const auto env = MakeEnv(kDredTrialOnly);
    auto decoder = MakeDecoder(env, 2);
    const auto& p = GroupPackets()[PacketWithReach(14400)];
    auto results = decoder->ParsePayloadWithGap(Copy(p), kTimestamp, 14400);
    CHECK_TRUE(CountPriority(results, 2) > 0);
    for (auto& r : results) {
        if (r.priority != 2) {
            continue;
        }
        std::vector<int16_t> out(5760 * 2);
        const auto decoded = r.frame->Decode(std::span<int16_t>(out.data(), out.size()));
        CHECK_TRUE(decoded.has_value() && decoded->num_decoded_samples == 960);
    }
}

void testNo48kNoDred() {
    const auto env = MakeEnv(kDredTrialOnly);
    auto decoder = MakeDecoder(env, 1, 16000);
    const auto& p = GroupPackets()[PacketWithReach(14400)];
    const auto results = decoder->ParsePayloadWithGap(Copy(p), kTimestamp, 14400);
    CHECK_TRUE(CountPriority(results, 2) == 0);
}

// The weights blob is libopus's external input: without it a decoder has no DRED (libopus is built without weights).
void testWithoutWeightsNoDred() {
    const auto env = MakeEnv(kDredTrialOnly);
    auto decoder = MakeDecoder(env, 1, 48000, nullptr);
    const auto& p = GroupPackets()[PacketWithReach(14400)];
    const auto results = decoder->ParsePayloadWithGap(Copy(p), kTimestamp, 14400);
    CHECK_TRUE(CountPriority(results, 0) == 1);
    CHECK_TRUE(CountPriority(results, 2) == 0);
}

std::vector<std::shared_ptr<const std::vector<uint8_t>>> MalformedWeights() {
    const auto& good = *opus_dred_test::DnnWeights();
    std::vector<std::shared_ptr<const std::vector<uint8_t>>> bad;
    bad.push_back(std::make_shared<std::vector<uint8_t>>(good.begin(), good.begin() + good.size() / 2));
    bad.push_back(std::make_shared<std::vector<uint8_t>>(good.size(), 0xA5));
    auto longer = std::make_shared<std::vector<uint8_t>>(good);
    longer->push_back(0);
    bad.push_back(longer);
    bad.push_back(std::make_shared<std::vector<uint8_t>>());
    return bad;
}

// libopus dereferences a null model list when a blob does not parse, so a malformed blob must never reach it: such a
// decoder is a decoder without DRED, and still decodes.
void testMalformedWeightsNoDred() {
    const auto env = MakeEnv(kDredAndPlcTrials);
    const auto& p = GroupPackets()[PacketWithReach(14400)];
    for (const auto& weights : MalformedWeights()) {
        auto decoder = MakeDecoder(env, 1, 48000, weights);
        const auto results = decoder->ParsePayloadWithGap(Copy(p), kTimestamp, 14400);
        CHECK_TRUE(CountPriority(results, 0) == 1);
        CHECK_TRUE(CountPriority(results, 2) == 0);
        std::vector<int16_t> out(5760);
        webrtc::AudioDecoder::SpeechType type;
        CHECK_TRUE(decoder->Decode(p.data(), p.size(), 48000, out.size() * sizeof(int16_t), out.data(), &type) ==
                   2880);
    }
}

void testWeightsWellFormedCheck() {
    const auto& good = *opus_dred_test::DnnWeights();
    CHECK_TRUE(WebRtcOpus_DnnWeightsAreWellFormed(good.data(), good.size()) == 1);
    for (const auto& weights : MalformedWeights()) {
        CHECK_TRUE(WebRtcOpus_DnnWeightsAreWellFormed(weights->data(), weights->size()) == 0);
    }
    CHECK_TRUE(WebRtcOpus_DnnWeightsAreWellFormed(nullptr, 0) == 0);
    // libopus reads the records in place: a blob that is not 4-byte aligned is refused.
    std::vector<uint8_t> shifted(good.size() + 1);
    std::copy(good.begin(), good.end(), shifted.begin() + 1);
    CHECK_TRUE(WebRtcOpus_DnnWeightsAreWellFormed(shifted.data() + 1, good.size()) == 0);
}

void testConcealmentStopsAfterOneSecond() {
    const auto env = MakeEnv(kDredAndPlcTrials);
    auto decoder = MakeDecoder(env);
    const auto& packets = GroupPackets();
    std::vector<int16_t> out(5760);
    webrtc::AudioDecoder::SpeechType type;
    decoder->Decode(packets[10].data(), packets[10].size(), 48000, out.size() * sizeof(int16_t), out.data(), &type);

    webrtc::BufferT<int16_t> concealment;
    size_t total = 0;
    for (int call = 0; call < 150; call++) {
        const size_t before = concealment.size();
        decoder->GeneratePlc(480, &concealment);
        total += concealment.size() - before;
    }
    std::printf("testConcealmentStopsAfterOneSecond: %zu samples concealed over 150 calls\n", total);
    CHECK_TRUE(total == 48000);

    decoder->Decode(packets[11].data(), packets[11].size(), 48000, out.size() * sizeof(int16_t), out.data(), &type);
    const size_t before = concealment.size();
    decoder->GeneratePlc(480, &concealment);
    CHECK_TRUE(concealment.size() > before);
}

}  // namespace

int main() {
    testTrialOffIsParsePayload();
    testGapFilledEndingAtFec();
    testGapLongerThanReach();
    testGapShorterThanFec();
    testWindowWithSilentDredTail();
    testMalformedOrForeignDredIgnored();
    testStereoDecoderDredPiece();
    testNo48kNoDred();
    testWithoutWeightsNoDred();
    testMalformedWeightsNoDred();
    testWeightsWellFormedCheck();
    testConcealmentStopsAfterOneSecond();
    if (g_failures != 0) {
        std::printf("%d failure(s)\n", g_failures);
        return 1;
    }
    std::printf("OK\n");
    return 0;
}
