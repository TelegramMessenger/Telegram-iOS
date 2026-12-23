// The Opus encoder's DRED and fixed loss figure (TGCALLS PATCH: Opus DRED; design
// docs/superpowers/specs/2026-11-26-opus-dred-group-calls-design.md): group-call senders put 1 s of DRED in every
// packet whatever the network reports, because libopus sends DRED only when told about loss and the sender never hears
// about loss on the listeners' legs.
//
//   ./build-input/bazel-9.2.0-darwin-arm64 test //third-party/webrtc:opus_dred_encoder_test --test_output=errors

#include <algorithm>
#include <cstdio>
#include <memory>
#include <vector>

#include "api/audio_codecs/opus/audio_encoder_opus_config.h"
#include "api/environment/environment_factory.h"
#include "api/units/time_delta.h"
#include "api/units/timestamp.h"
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

constexpr int kPacketsPer500Ms = 500 / 60 + 1;

// Share of `packets` (from index `first` on) that carry DRED.
double ShareWithDred(const std::vector<webrtc::Buffer>& packets, size_t first) {
    size_t with = 0;
    size_t total = 0;
    for (size_t i = first; i < packets.size(); i++) {
        total++;
        if (opus_dred_test::DredReach(packets[i]) > 0) {
            with++;
        }
    }
    return total == 0 ? 0.0 : static_cast<double>(with) / total;
}

double MeanSize(const std::vector<webrtc::Buffer>& packets) {
    double sum = 0.0;
    for (const auto& packet : packets) {
        sum += packet.size();
    }
    return packets.empty() ? 0.0 : sum / packets.size();
}

void testDredInEveryPacket() {
    const webrtc::Environment env = webrtc::CreateEnvironment();
    const auto pcm = opus_dred_test::MakeVoicedTestSignal(48000, 4000);
    const auto packets = opus_dred_test::EncodeWithDred(env, opus_dred_test::GroupDredConfig(), pcm);
    CHECK_TRUE(packets.size() >= 60);
    const double share = ShareWithDred(packets, kPacketsPer500Ms);
    std::printf("testDredInEveryPacket: %zu packets, %.0f%% with DRED after 500 ms\n", packets.size(), share * 100);
    CHECK_TRUE(share >= 0.9);
}

void testFixedLossIgnoresReports() {
    const webrtc::Environment env = webrtc::CreateEnvironment();
    auto encoder = opus_dred_test::MakeOpusEncoder(env, opus_dred_test::GroupDredConfig());
    const auto pcm = opus_dred_test::MakeVoicedTestSignal(48000, 2000);
    uint32_t rtp_timestamp = 0;

    // Warm up the encoder's DRED history, then report no loss: the fixed figure must keep DRED on.
    opus_dred_test::EncodePcm(*encoder, pcm, &rtp_timestamp);
    encoder->OnReceivedUplinkPacketLossFraction(0.0f);
    const auto afterNoLoss = opus_dred_test::EncodePcm(*encoder, pcm, &rtp_timestamp);
    encoder->OnReceivedUplinkPacketLossFraction(0.5f);
    const auto afterHeavyLoss = opus_dred_test::EncodePcm(*encoder, pcm, &rtp_timestamp);

    const double noLossShare = ShareWithDred(afterNoLoss, 0);
    const double heavyLossShare = ShareWithDred(afterHeavyLoss, 0);
    const double noLossMean = MeanSize(afterNoLoss);
    const double heavyLossMean = MeanSize(afterHeavyLoss);
    std::printf("testFixedLossIgnoresReports: DRED %.0f%% / %.0f%%, mean %.1f / %.1f bytes\n", noLossShare * 100,
                heavyLossShare * 100, noLossMean, heavyLossMean);
    CHECK_TRUE(noLossShare >= 0.9);
    CHECK_TRUE(heavyLossShare >= 0.9);
    CHECK_TRUE(noLossMean > 0.0 && heavyLossMean >= noLossMean * 0.95 && heavyLossMean <= noLossMean * 1.05);
}

// 1:1 calls (telegram-ios docs/superpowers/specs/2026-11-26-opus-dred-p2p-calls-design.md): DRED's duration and the
// weights, no fixed loss figure, so the amount of DRED follows the loss WebRTC reports, as libopus plans it. WebRTC
// smooths the reports over its clock (a 10 s time constant) and passes the smoothed percentage, capped at 20%, so the
// test runs a simulated clock at the pace of the audio and reports every 500 ms, as RTCP does.
// At the top and the bottom of the call's 48-64 kbit/s (the bottom: where random loss holds the bandwidth estimate).
void testAdaptiveDredFollowsReportedLoss(int bitrate_bps) {
    webrtc::SimulatedClock clock(webrtc::Timestamp::Seconds(1000));
    const webrtc::Environment env = webrtc::CreateEnvironment(&clock);
    webrtc::AudioEncoderOpusConfig config = opus_dred_test::GroupDredConfig();
    config.frame_size_ms = 20;
    config.bitrate_bps = bitrate_bps;
    config.fec_enabled = true;
    config.fixed_packet_loss_percent = 0;
    auto encoder = opus_dred_test::MakeOpusEncoder(env, config);
    const auto pcm = opus_dred_test::MakeVoicedTestSignal(48000, 500);
    uint32_t rtp_timestamp = 0;

    // One report, then 500 ms of audio; returns the packets of each second.
    const auto encodeWithReports = [&](float loss, int seconds) {
        std::vector<std::vector<webrtc::Buffer>> perSecond;
        for (int second = 0; second < seconds; second++) {
            std::vector<webrtc::Buffer> packets;
            for (int half = 0; half < 2; half++) {
                encoder->OnReceivedUplinkPacketLossFraction(loss);
                for (auto& packet : opus_dred_test::EncodePcm(*encoder, pcm, &rtp_timestamp)) {
                    packets.push_back(std::move(packet));
                }
                clock.AdvanceTime(webrtc::TimeDelta::Millis(500));
            }
            perSecond.push_back(std::move(packets));
        }
        return perSecond;
    };
    encodeWithReports(0.0f, 2);
    const auto atNoLoss = encodeWithReports(0.0f, 3);
    const auto atLoss = encodeWithReports(0.2f, 30);

    double noLossShare = 0.0;
    for (const auto& packets : atNoLoss) {
        noLossShare = std::max(noLossShare, ShareWithDred(packets, 0));
    }
    int firstSecondWithDred = -1;
    std::printf("testAdaptiveDredFollowsReportedLoss at %d bps: 0%% loss: DRED in %.0f%% of packets; 20%% reported "
                "from t=0:\n",
                bitrate_bps, noLossShare * 100);
    for (size_t second = 0; second < atLoss.size(); second++) {
        const double share = ShareWithDred(atLoss[second], 0);
        int reach = 0;
        for (const auto& packet : atLoss[second]) {
            reach = std::max(reach, opus_dred_test::DredReach(packet) / 48);
        }
        if (firstSecondWithDred < 0 && share > 0.0) {
            firstSecondWithDred = static_cast<int>(second);
        }
        std::printf("  t=%2zus: DRED in %3.0f%%, reach up to %d ms, mean %.1f bytes\n", second, share * 100, reach,
                    MeanSize(atLoss[second]));
    }
    CHECK_TRUE(noLossShare == 0.0);
    CHECK_TRUE(firstSecondWithDred >= 0);
    CHECK_TRUE(ShareWithDred(atLoss.back(), 0) >= 0.9);
}

void testDefaultsUnchanged() {
    const webrtc::Environment env = webrtc::CreateEnvironment();
    webrtc::AudioEncoderOpusConfig config = opus_dred_test::GroupDredConfig();
    config.dred_duration_10ms = 0;
    config.fixed_packet_loss_percent = 0;
    const auto packets = opus_dred_test::EncodeWithDred(env, config, opus_dred_test::MakeVoicedTestSignal(48000, 2000));
    CHECK_TRUE(!packets.empty());
    CHECK_TRUE(ShareWithDred(packets, 0) == 0.0);
}

bool SamePackets(const std::vector<webrtc::Buffer>& a, const std::vector<webrtc::Buffer>& b) {
    if (a.size() != b.size()) {
        return false;
    }
    for (size_t i = 0; i < a.size(); i++) {
        if (a[i] != b[i]) {
            return false;
        }
    }
    return true;
}

// libopus is built without weights: a sender asked for DRED without a usable blob (none, or malformed: libopus does
// not survive one) sends exactly what a sender without DRED sends, no DRED and no bitrate set aside for it.
void testWithoutUsableWeightsNoDred() {
    const webrtc::Environment env = webrtc::CreateEnvironment();
    const auto pcm = opus_dred_test::MakeVoicedTestSignal(48000, 2000);
    webrtc::AudioEncoderOpusConfig plain = opus_dred_test::GroupDredConfig();
    plain.dred_duration_10ms = 0;
    plain.dnn_weights = nullptr;
    const auto reference = opus_dred_test::EncodeWithDred(env, plain, pcm);

    const auto& good = *opus_dred_test::DnnWeights();
    std::vector<std::shared_ptr<const std::vector<uint8_t>>> unusable = {
        nullptr,
        std::make_shared<std::vector<uint8_t>>(good.begin(), good.begin() + good.size() / 2),
        std::make_shared<std::vector<uint8_t>>(good.size(), 0xA5),
        std::make_shared<std::vector<uint8_t>>(),
    };
    for (const auto& weights : unusable) {
        webrtc::AudioEncoderOpusConfig config = opus_dred_test::GroupDredConfig();
        config.dnn_weights = weights;
        const auto packets = opus_dred_test::EncodeWithDred(env, config, pcm);
        CHECK_TRUE(!packets.empty());
        CHECK_TRUE(ShareWithDred(packets, 0) == 0.0);
        CHECK_TRUE(SamePackets(packets, reference));
    }
}

// The encoder is recreated on a config change (frame length, bitrate, Reset): the weights load again each time.
void testDredSurvivesRecreation() {
    const webrtc::Environment env = webrtc::CreateEnvironment();
    auto encoder = opus_dred_test::MakeOpusEncoder(env, opus_dred_test::GroupDredConfig());
    const auto pcm = opus_dred_test::MakeVoicedTestSignal(48000, 2000);
    uint32_t rtp_timestamp = 0;
    opus_dred_test::EncodePcm(*encoder, pcm, &rtp_timestamp);
    encoder->Reset();
    const auto afterReset = opus_dred_test::EncodePcm(*encoder, pcm, &rtp_timestamp);
    const double share = ShareWithDred(afterReset, kPacketsPer500Ms);
    std::printf("testDredSurvivesRecreation: %.0f%% with DRED after Reset\n", share * 100);
    CHECK_TRUE(share >= 0.9);
}

void testConfigBounds() {
    webrtc::AudioEncoderOpusConfig config = opus_dred_test::GroupDredConfig();
    CHECK_TRUE(config.IsOk());
    config.dred_duration_10ms = 105;
    CHECK_TRUE(!config.IsOk());
    config.dred_duration_10ms = -1;
    CHECK_TRUE(!config.IsOk());
    config = opus_dred_test::GroupDredConfig();
    config.fixed_packet_loss_percent = 101;
    CHECK_TRUE(!config.IsOk());
    config.fixed_packet_loss_percent = -1;
    CHECK_TRUE(!config.IsOk());
}

}  // namespace

int main() {
    testDredInEveryPacket();
    testFixedLossIgnoresReports();
    testAdaptiveDredFollowsReportedLoss(64000);
    testAdaptiveDredFollowsReportedLoss(48000);
    testDefaultsUnchanged();
    testWithoutUsableWeightsNoDred();
    testDredSurvivesRecreation();
    testConfigBounds();
    if (g_failures != 0) {
        std::printf("%d failure(s)\n", g_failures);
        return 1;
    }
    std::printf("OK\n");
    return 0;
}
