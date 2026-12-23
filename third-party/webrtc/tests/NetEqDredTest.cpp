// NetEq hands the Opus decoder the length of a sequence-number gap, so DRED rebuilds lost audio (TGCALLS PATCH: Opus
// DRED; design docs/superpowers/specs/2026-11-26-opus-dred-group-calls-design.md). The gap is measured from the end
// of the newest packet before it, so a stretch NetEq has already concealed is still rebuilt and played late; a
// timestamp jump with contiguous sequence numbers (a muted sender) is not a gap, nor is a loss followed by a sender
// pause (its tail would be stale), and a sender that restarts its sequence numbers is followed. Rebuilt audio is not
// counted as FEC and leaves room in the packet buffer.
//
//   ./build-input/bazel-9.2.0-darwin-arm64 test //third-party/webrtc:neteq_dred_test --test_output=errors

#include <cstdio>
#include <functional>
#include <map>
#include <memory>
#include <set>
#include <string>
#include <vector>

#include "api/audio/audio_frame.h"
#include "api/audio_codecs/audio_decoder_factory_template.h"
#include "api/audio_codecs/audio_format.h"
#include "api/audio_codecs/opus/audio_decoder_opus.h"
#include "api/environment/environment_factory.h"
#include "api/field_trials.h"
#include "api/neteq/default_neteq_factory.h"
#include "api/neteq/neteq.h"
#include "api/rtp_headers.h"
#include "system_wrappers/include/clock.h"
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

constexpr char kDredTrial[] = "WebRTC-Audio-OpusDred/Enabled/";
constexpr char kDredAndPlcTrials[] = "WebRTC-Audio-OpusDred/Enabled/WebRTC-Audio-OpusGeneratePlc/Enabled/";
constexpr uint32_t kPacketSamples = 2880;  // 60 ms at 48 kHz

// The senders' packets: what ships (FEC off), or GroupDredConfig with in-band FEC.
const std::vector<webrtc::Buffer>& Packets(bool fec = false) {
    static const std::vector<webrtc::Buffer> shipped = opus_dred_test::EncodeWithDred(
        webrtc::CreateEnvironment(), opus_dred_test::ShippedGroupDredConfig(),
        opus_dred_test::MakeVoicedTestSignal(48000, 8000));
    static const std::vector<webrtc::Buffer> withFec = opus_dred_test::EncodeWithDred(
        webrtc::CreateEnvironment(), opus_dred_test::GroupDredConfig(), opus_dred_test::MakeVoicedTestSignal(48000, 8000));
    return fec ? withFec : shipped;
}

struct Delivery {
    int at_ms;         // when it reaches NetEq
    size_t index;      // which encoded packet
    uint16_t sequence_number;
    uint32_t timestamp;
    uint8_t payload_type = 111;
};

// Packets `first`..`last` sent every 60 ms from `start_ms`, sequence numbers from `seq0`, timestamps from `ts0`.
std::vector<Delivery> Stream(size_t first, size_t last, int start_ms, uint16_t seq0, uint32_t ts0) {
    std::vector<Delivery> out;
    for (size_t i = first; i <= last && i < Packets().size(); i++) {
        const size_t k = i - first;
        out.push_back({start_ms + static_cast<int>(k) * 60, i, static_cast<uint16_t>(seq0 + k),
                       ts0 + static_cast<uint32_t>(k) * kPacketSamples});
    }
    return out;
}

struct RunOptions {
    std::string trials;
    int duration_ms = 8500;
    int muted_watch_from_ms = -1;
    bool fec = false;
    size_t max_packets_in_buffer = 200;  // WebRTC's default for a receive stream
};

struct RunResult {
    webrtc::NetEqLifetimeStatistics lifetime;
    double secondary_samples = 0.0;  // audio decoded from FEC or DRED
    uint64_t buffer_flushes = 0;
    int failed_get_audio = 0;
    int wrong_frame_size = 0;
    int first_muted_ms = -1;
};

RunResult Run(const RunOptions& options, const std::vector<Delivery>& deliveries) {
    webrtc::SimulatedClock clock(webrtc::Timestamp::Seconds(1000));
    const webrtc::Environment env =
        webrtc::CreateEnvironment(&clock, std::make_unique<webrtc::FieldTrials>(options.trials));
    webrtc::NetEq::Config config;
    config.enable_muted_state = true;
    config.max_packets_in_buffer = options.max_packets_in_buffer;
    // Decoders with the weights blob, as the group engines' (libopus is built without weights).
    std::unique_ptr<webrtc::NetEq> neteq =
        webrtc::DefaultNetEqFactory().Create(env, config, opus_dred_test::MakeWeightedOpusDecoderFactory());
    neteq->RegisterPayloadType(111, webrtc::SdpAudioFormat("opus", 48000, 2));
    neteq->RegisterPayloadType(112, webrtc::SdpAudioFormat("opus", 48000, 2));

    std::multimap<int, Delivery> schedule;
    for (const auto& d : deliveries) {
        schedule.emplace(d.at_ms, d);
    }
    RunResult result;
    webrtc::AudioFrame frame;
    for (int now = 0; now < options.duration_ms; now += 10) {
        for (auto it = schedule.begin(); it != schedule.end() && it->first <= now;) {
            const Delivery& d = it->second;
            webrtc::RTPHeader header;
            header.payloadType = d.payload_type;
            header.sequenceNumber = d.sequence_number;
            header.timestamp = d.timestamp;
            header.ssrc = 0x1234;
            const auto& payload = Packets(options.fec)[d.index];
            neteq->InsertPacket(header, std::span<const uint8_t>(payload.data(), payload.size()),
                                clock.CurrentTime());
            it = schedule.erase(it);
        }
        bool muted = false;
        if (neteq->GetAudio(&frame, &muted) != webrtc::NetEq::kOK) {
            result.failed_get_audio++;
        }
        if (frame.samples_per_channel_ != 480) {
            result.wrong_frame_size++;
        }
        if (muted && result.first_muted_ms < 0 && options.muted_watch_from_ms >= 0 &&
            now >= options.muted_watch_from_ms) {
            result.first_muted_ms = now;
        }
        clock.AdvanceTimeMilliseconds(10);
    }
    webrtc::NetEqNetworkStatistics network;
    neteq->NetworkStatistics(&network);
    result.lifetime = neteq->GetLifetimeStatistics();
    result.buffer_flushes = neteq->GetOperationsAndState().packet_buffer_flushes;
    result.secondary_samples = network.secondary_decoded_rate / 16384.0 * (options.duration_ms / 10) * 480.0;
    return result;
}

RunOptions Plain() { return RunOptions{}; }
RunOptions Dred() { RunOptions o; o.trials = kDredTrial; return o; }

std::vector<Delivery> Without(std::vector<Delivery> deliveries, const std::set<size_t>& lost) {
    std::vector<Delivery> out;
    for (size_t k = 0; k < deliveries.size(); k++) {
        if (!lost.count(k)) {
            out.push_back(deliveries[k]);
        }
    }
    return out;
}

void checkBurstRecovered(bool fec) {
    const auto deliveries = Without(Stream(0, 132, 0, 1000, 90000), {50, 51, 52, 53, 54});
    RunOptions plainOptions = Plain(), dredOptions = Dred();
    plainOptions.fec = dredOptions.fec = fec;
    const RunResult plain = Run(plainOptions, deliveries);
    const RunResult dred = Run(dredOptions, deliveries);
    std::printf("testBurstRecovered (FEC %s): secondary %.0f -> %.0f samples, concealed %llu -> %llu\n", fec ? "on" : "off",
                plain.secondary_samples, dred.secondary_samples,
                (unsigned long long)plain.lifetime.concealed_samples, (unsigned long long)dred.lifetime.concealed_samples);
    CHECK_TRUE(dred.secondary_samples >= plain.secondary_samples + 9600);
    // Not more concealment than without DRED, within one 10 ms frame (where NetEq merges shifts by a few samples).
    CHECK_TRUE(dred.lifetime.concealed_samples <= plain.lifetime.concealed_samples + 480);
    CHECK_TRUE(dred.failed_get_audio == 0);
}

void testBurstRecovered() {
    checkBurstRecovered(false);
    checkBurstRecovered(true);
}

// getStats' fecPacketsReceived / fecPacketsDiscarded keep meaning in-band FEC: audio rebuilt from DRED is not counted.
void testRebuiltAudioIsNotCountedAsFec() {
    const auto deliveries = Without(Stream(0, 132, 0, 1000, 90000), {50, 51, 52, 53, 54});
    for (bool fec : {false, true}) {
        RunOptions plainOptions = Plain(), dredOptions = Dred();
        plainOptions.fec = dredOptions.fec = fec;
        const RunResult plain = Run(plainOptions, deliveries);
        const RunResult dred = Run(dredOptions, deliveries);
        std::printf("testRebuiltAudioIsNotCountedAsFec (FEC %s): fec received %llu / %llu, discarded %llu / %llu\n",
                    fec ? "on" : "off", (unsigned long long)plain.lifetime.fec_packets_received,
                    (unsigned long long)dred.lifetime.fec_packets_received,
                    (unsigned long long)plain.lifetime.fec_packets_discarded,
                    (unsigned long long)dred.lifetime.fec_packets_discarded);
        CHECK_TRUE(dred.lifetime.fec_packets_received == plain.lifetime.fec_packets_received);
        CHECK_TRUE(dred.lifetime.fec_packets_discarded == plain.lifetime.fec_packets_discarded);
        CHECK_TRUE(dred.secondary_samples >= plain.secondary_samples + 9600);
    }
}

double MeanTargetDelayMs(const RunResult& r) {
    return r.lifetime.jitter_buffer_emitted_count
               ? static_cast<double>(r.lifetime.jitter_buffer_target_delay_ms) / r.lifetime.jitter_buffer_emitted_count
               : 0.0;
}

// Rebuilt pieces carry old timestamps; reported to NetEq's delay estimator as arrivals they look up to 1 s late and
// raise the target delay for good (measured: 20 ms -> 340 ms at 12% burst loss). Only the delay of playing the
// rebuilt audio late may remain, and accelerate removes it.
void testDredDoesNotRaiseTargetDelay() {
    std::set<size_t> lost;
    for (size_t burst = 20; burst + 3 < 133; burst += 17) {  // three packets (180 ms) about every second
        lost.insert(burst);
        lost.insert(burst + 1);
        lost.insert(burst + 2);
    }
    const auto deliveries = Without(Stream(0, 132, 0, 1000, 90000), lost);
    const RunResult plain = Run(Plain(), deliveries);
    const RunResult dred = Run(Dred(), deliveries);
    std::printf("testDredDoesNotRaiseTargetDelay: mean target delay %.0f -> %.0f ms, secondary %.0f -> %.0f\n",
                MeanTargetDelayMs(plain), MeanTargetDelayMs(dred), plain.secondary_samples, dred.secondary_samples);
    CHECK_TRUE(MeanTargetDelayMs(dred) <= MeanTargetDelayMs(plain) + 20.0);
    CHECK_TRUE(dred.secondary_samples >= plain.secondary_samples + 9600);
}

void testMuteIsNotAGap() {
    // 50 packets, then the sender is muted for 3 s: sequence numbers continue, timestamps jump by 3 s.
    std::vector<Delivery> deliveries = Stream(0, 49, 0, 1000, 90000);
    const auto after = Stream(50, 99, 50 * 60 + 3000, 1050, 90000 + 50 * kPacketSamples + 144000);
    deliveries.insert(deliveries.end(), after.begin(), after.end());
    RunOptions plainOptions = Plain(), dredOptions = Dred();
    plainOptions.duration_ms = dredOptions.duration_ms = 9000;
    const RunResult plain = Run(plainOptions, deliveries);
    const RunResult dred = Run(dredOptions, deliveries);
    std::printf("testMuteIsNotAGap: secondary %.0f / %.0f samples\n", plain.secondary_samples, dred.secondary_samples);
    CHECK_TRUE(dred.secondary_samples <= plain.secondary_samples + 1.0);
}

// The first packet after an unmute is lost (speech onset on a lossy downlink): the next packet's DRED rebuilds it. The
// pause shows in the timestamps as well as in the arrival times, so nothing about it is stale.
void testLossRightAfterAMuteIsRebuilt() {
    std::vector<Delivery> deliveries = Stream(0, 49, 0, 1000, 90000);
    const auto after = Stream(51, 99, 51 * 60 + 3000, 1051, 90000 + 51 * kPacketSamples + 144000);  // 50 lost
    deliveries.insert(deliveries.end(), after.begin(), after.end());
    RunOptions plainOptions = Plain(), dredOptions = Dred();
    plainOptions.duration_ms = dredOptions.duration_ms = 9000;
    const RunResult plain = Run(plainOptions, deliveries);
    const RunResult dred = Run(dredOptions, deliveries);
    std::printf("testLossRightAfterAMuteIsRebuilt: secondary %.0f -> %.0f samples\n", plain.secondary_samples,
                dred.secondary_samples);
    CHECK_TRUE(dred.secondary_samples >= plain.secondary_samples + 960);
    CHECK_TRUE(dred.failed_get_audio == 0);
}

// A loss right before the sender pauses (an interruption that keeps its send stream: sequence numbers and timestamps
// stay contiguous): the lost tail would be rebuilt seconds late, after the pause; it is not.
void testStaleTailAfterPauseIsNotReplayed() {
    std::vector<Delivery> deliveries = Stream(0, 39, 0, 1000, 90000);
    const auto after = Stream(43, 100, 43 * 60 + 3000, 1043, 90000 + 43 * kPacketSamples);  // 40-42 lost, then 3 s
    deliveries.insert(deliveries.end(), after.begin(), after.end());
    RunOptions plainOptions = Plain(), dredOptions = Dred();
    plainOptions.duration_ms = dredOptions.duration_ms = 9500;
    const RunResult plain = Run(plainOptions, deliveries);
    const RunResult dred = Run(dredOptions, deliveries);
    std::printf("testStaleTailAfterPauseIsNotReplayed: secondary %.0f / %.0f samples\n", plain.secondary_samples,
                dred.secondary_samples);
    CHECK_TRUE(dred.secondary_samples <= plain.secondary_samples + 1.0);
}

void testSequenceWrap() {
    // Sequence numbers from 65530 (the encoder already has DRED history: delivery starts at packet 30); the packets
    // numbered 65535 and 0 are lost.
    const auto deliveries = Without(Stream(30, 110, 0, 65530, 90000), {5, 6});
    RunOptions plainOptions = Plain(), dredOptions = Dred();
    plainOptions.duration_ms = dredOptions.duration_ms = 5500;
    const RunResult plain = Run(plainOptions, deliveries);
    const RunResult dred = Run(dredOptions, deliveries);
    std::printf("testSequenceWrap: secondary %.0f -> %.0f samples\n", plain.secondary_samples, dred.secondary_samples);
    CHECK_TRUE(dred.secondary_samples >= plain.secondary_samples + 2400);
}

// A sender whose sequence numbers restart lower (by less than half their space, so they read as older) with its
// timestamps going on: NetEq follows the new numbering, so a later loss is still rebuilt.
void testSequenceRestartIsFollowed() {
    std::vector<Delivery> deliveries = Stream(0, 59, 0, 30000, 90000);
    const auto after = Without(Stream(60, 132, 60 * 60, 10000, 90000 + 60 * kPacketSamples), {30, 31, 32, 33});
    deliveries.insert(deliveries.end(), after.begin(), after.end());
    const RunResult plain = Run(Plain(), deliveries);
    const RunResult dred = Run(Dred(), deliveries);
    std::printf("testSequenceRestartIsFollowed: secondary %.0f -> %.0f samples\n", plain.secondary_samples,
                dred.secondary_samples);
    CHECK_TRUE(dred.secondary_samples >= plain.secondary_samples + 7200);
}

void testReorderAndDuplicates() {
    std::vector<Delivery> deliveries = Stream(0, 80, 0, 1000, 90000);
    std::swap(deliveries[40].at_ms, deliveries[41].at_ms);  // n + 1 before n
    deliveries.push_back(deliveries[42]);                    // n + 2 twice
    deliveries.back().at_ms += 5;
    RunOptions options = Dred();
    options.duration_ms = 5000;
    const RunResult dred = Run(options, deliveries);
    CHECK_TRUE(dred.failed_get_audio == 0);
    CHECK_TRUE(dred.wrong_frame_size == 0);
}

void testFlushForgetsNewestPacket() {
    // Payload type 111 up to packet 39; 40 and 41 lost; from 42 on the stream switches to payload type 112.
    std::vector<Delivery> deliveries = Without(Stream(0, 80, 0, 1000, 90000), {40, 41});
    for (auto& d : deliveries) {
        if (d.sequence_number >= 1042) {
            d.payload_type = 112;
        }
    }
    RunOptions plainOptions = Plain(), dredOptions = Dred();
    plainOptions.duration_ms = dredOptions.duration_ms = 5000;
    const RunResult plain = Run(plainOptions, deliveries);
    const RunResult dred = Run(dredOptions, deliveries);
    std::printf("testFlushForgetsNewestPacket: secondary %.0f / %.0f samples\n", plain.secondary_samples,
                dred.secondary_samples);
    CHECK_TRUE(dred.secondary_samples <= plain.secondary_samples + 1.0);
}

// A full packet buffer is flushed whole, the primary with it: a gap's rebuilt pieces (up to ~104) must leave room.
void testDredLeavesRoomInThePacketBuffer() {
    std::set<size_t> lost;
    for (size_t k = 40; k < 55; k++) {
        lost.insert(k);  // 900 ms
    }
    const auto deliveries = Without(Stream(0, 132, 0, 1000, 90000), lost);
    RunOptions plainOptions = Plain(), dredOptions = Dred();
    plainOptions.max_packets_in_buffer = dredOptions.max_packets_in_buffer = 40;
    const RunResult plain = Run(plainOptions, deliveries);
    const RunResult dred = Run(dredOptions, deliveries);
    std::printf("testDredLeavesRoomInThePacketBuffer: flushes %llu / %llu, secondary %.0f -> %.0f\n",
                (unsigned long long)plain.buffer_flushes, (unsigned long long)dred.buffer_flushes,
                plain.secondary_samples, dred.secondary_samples);
    CHECK_TRUE(dred.buffer_flushes == plain.buffer_flushes);
    CHECK_TRUE(dred.secondary_samples >= plain.secondary_samples + 4800);
}

void testMutedAfterConcealment() {
    const auto deliveries = Stream(0, 33, 0, 1000, 90000);  // ~2 s, then nothing
    const int last_ms = 33 * 60;
    RunOptions options;
    options.trials = kDredAndPlcTrials;
    options.duration_ms = last_ms + 3000;
    options.muted_watch_from_ms = last_ms;
    const RunResult dred = Run(options, deliveries);
    std::printf("testMutedAfterConcealment: muted %d ms after the last packet\n",
                dred.first_muted_ms < 0 ? -1 : dred.first_muted_ms - last_ms);
    CHECK_TRUE(dred.first_muted_ms >= 0 && dred.first_muted_ms - last_ms <= 1500);
}

}  // namespace

int main() {
    testBurstRecovered();
    testRebuiltAudioIsNotCountedAsFec();
    testDredDoesNotRaiseTargetDelay();
    testMuteIsNotAGap();
    testLossRightAfterAMuteIsRebuilt();
    testStaleTailAfterPauseIsNotReplayed();
    testSequenceWrap();
    testSequenceRestartIsFollowed();
    testReorderAndDuplicates();
    testFlushForgetsNewestPacket();
    testDredLeavesRoomInThePacketBuffer();
    testMutedAfterConcealment();
    if (g_failures != 0) {
        std::printf("%d failure(s)\n", g_failures);
        return 1;
    }
    std::printf("OK\n");
    return 0;
}
