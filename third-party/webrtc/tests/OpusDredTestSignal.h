// Shared by the Opus DRED host tests (design: docs/superpowers/specs/2026-11-26-opus-dred-group-calls-design.md).

#ifndef THIRD_PARTY_WEBRTC_TESTS_OPUS_DRED_TEST_SIGNAL_H_
#define THIRD_PARTY_WEBRTC_TESTS_OPUS_DRED_TEST_SIGNAL_H_

#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <memory>
#include <optional>
#include <span>
#include <utility>
#include <vector>

#include "api/audio_codecs/audio_decoder_factory.h"
#include "api/audio_codecs/audio_encoder.h"
#include "api/audio_codecs/opus/audio_decoder_opus.h"
#include "api/audio_codecs/opus/audio_encoder_opus.h"
#include "api/audio_codecs/opus/audio_encoder_opus_config.h"
#include "api/environment/environment.h"
#include "api/make_ref_counted.h"
#include "rtc_base/buffer.h"
#include "third_party/opus/src/include/opus.h"

namespace opus_dred_test {

// libopus's DNN weights blob (//third-party/opus:opus_dnn_weights), from the path the test's BUILD rule puts in
// OPUS_DNN_WEIGHTS; null when there is none. libopus is built without weights: DRED needs this blob.
inline std::shared_ptr<const std::vector<uint8_t>> DnnWeights() {
    static const std::shared_ptr<const std::vector<uint8_t>> weights = []() -> std::shared_ptr<const std::vector<uint8_t>> {
        const char* path = std::getenv("OPUS_DNN_WEIGHTS");
        FILE* file = path ? std::fopen(path, "rb") : nullptr;
        if (!file) {
            std::printf("OPUS_DNN_WEIGHTS: no weights blob at %s\n", path ? path : "(unset)");
            return nullptr;
        }
        auto data = std::make_shared<std::vector<uint8_t>>();
        uint8_t buffer[65536];
        size_t count = 0;
        while ((count = std::fread(buffer, 1, sizeof(buffer), file)) > 0) {
            data->insert(data->end(), buffer, buffer + count);
        }
        std::fclose(file);
        return data;
    }();
    return weights;
}

// A decoder factory like CreateAudioDecoderFactory<AudioDecoderOpus>() whose Opus decoders get `weights` (tgcalls'
// group engines have their own, CreateGroupAudioDecoderFactory).
class WeightedOpusDecoderFactory : public webrtc::AudioDecoderFactory {
public:
    explicit WeightedOpusDecoderFactory(std::shared_ptr<const std::vector<uint8_t>> weights) :
    weights_(std::move(weights)) {}

    std::vector<webrtc::AudioCodecSpec> GetSupportedDecoders() override {
        std::vector<webrtc::AudioCodecSpec> specs;
        webrtc::AudioDecoderOpus::AppendSupportedDecoders(&specs);
        return specs;
    }

    bool IsSupportedDecoder(const webrtc::SdpAudioFormat& format) override {
        return webrtc::AudioDecoderOpus::SdpToConfig(format).has_value();
    }

    std::unique_ptr<webrtc::AudioDecoder> Create(const webrtc::Environment& env,
                                                 const webrtc::SdpAudioFormat& format) override {
        std::optional<webrtc::AudioDecoderOpus::Config> config = webrtc::AudioDecoderOpus::SdpToConfig(format);
        if (!config) {
            return nullptr;
        }
        config->dnn_weights = weights_;
        return webrtc::AudioDecoderOpus::MakeAudioDecoder(env, *config);
    }

private:
    const std::shared_ptr<const std::vector<uint8_t>> weights_;
};

inline webrtc::scoped_refptr<webrtc::AudioDecoderFactory> MakeWeightedOpusDecoderFactory(
    std::shared_ptr<const std::vector<uint8_t>> weights = DnnWeights()) {
    return webrtc::make_ref_counted<WeightedOpusDecoderFactory>(std::move(weights));
}

// A voiced test signal: a 120 Hz pulse train through a 2-pole resonator at 700 Hz (r = 0.97), scaled by 900 and
// amplitude-modulated at 4 Hz. libopus 1.6.1 puts DRED in 99% of its 60 ms packets (a pure tone gets it in few).
inline std::vector<int16_t> MakeVoicedTestSignal(int sample_rate_hz, int milliseconds) {
    const double pi = 3.14159265358979323846;
    const double r = 0.97;
    const double w = 2.0 * pi * 700.0 / sample_rate_hz;
    std::vector<int16_t> out(static_cast<size_t>(sample_rate_hz) * milliseconds / 1000);
    double y1 = 0.0;
    double y2 = 0.0;
    for (size_t i = 0; i < out.size(); i++) {
        const double t = static_cast<double>(i) / sample_rate_hz;
        const double x = (i % static_cast<size_t>(sample_rate_hz / 120) == 0) ? 1.0 : 0.0;
        const double y = x + 2.0 * r * std::cos(w) * y1 - r * r * y2;
        y2 = y1;
        y1 = y;
        double s = y * 900.0 * (0.55 + 0.45 * std::sin(2.0 * pi * 4.0 * t));
        s = std::fmax(-32768.0, std::fmin(32767.0, s));
        out[i] = static_cast<int16_t>(s);
    }
    return out;
}

// Feeds `pcm` (mono) to `encoder` in 10 ms chunks and returns the packets it emits, in order.
inline std::vector<webrtc::Buffer> EncodePcm(webrtc::AudioEncoder& encoder, const std::vector<int16_t>& pcm,
                                             uint32_t* rtp_timestamp) {
    std::vector<webrtc::Buffer> packets;
    const size_t chunk = static_cast<size_t>(encoder.SampleRateHz() / 100);
    for (size_t offset = 0; offset + chunk <= pcm.size(); offset += chunk) {
        webrtc::Buffer encoded;
        encoder.Encode(*rtp_timestamp, std::span<const int16_t>(pcm.data() + offset, chunk), &encoded);
        *rtp_timestamp += static_cast<uint32_t>(chunk);
        if (encoded.size() > 0) {
            packets.push_back(std::move(encoded));
        }
    }
    return packets;
}

inline std::unique_ptr<webrtc::AudioEncoder> MakeOpusEncoder(const webrtc::Environment& env,
                                                             const webrtc::AudioEncoderOpusConfig& config) {
    return webrtc::AudioEncoderOpus::MakeAudioEncoder(env, config, {.payload_type = 111});
}

// One payload per packet of `pcm` encoded with `config` from a fresh encoder.
inline std::vector<webrtc::Buffer> EncodeWithDred(const webrtc::Environment& env, webrtc::AudioEncoderOpusConfig config,
                                                  const std::vector<int16_t>& pcm) {
    std::unique_ptr<webrtc::AudioEncoder> encoder = MakeOpusEncoder(env, config);
    uint32_t rtp_timestamp = 0;
    return EncodePcm(*encoder, pcm, &rtp_timestamp);
}

// The group-call sender's settings with DRED (design): 60 ms, 40000 bps, in-band FEC, mono 48 kHz, complexity 5 as on
// iOS (the host build would default to 9), 1 s of DRED, the loss figure fixed at 25%.
inline webrtc::AudioEncoderOpusConfig GroupDredConfig() {
    webrtc::AudioEncoderOpusConfig config;
    config.frame_size_ms = 60;
    config.bitrate_bps = 40000;
    config.fec_enabled = true;
    config.num_channels = 1;
    config.sample_rate_hz = 48000;
    config.complexity = 5;
    config.low_rate_complexity = 5;
    config.dred_duration_10ms = 100;
    config.fixed_packet_loss_percent = 25;
    config.dnn_weights = DnnWeights();
    return config;
}

// What group-call senders ship (owner's decision 7): GroupDredConfig with in-band FEC off.
inline webrtc::AudioEncoderOpusConfig ShippedGroupDredConfig() {
    webrtc::AudioEncoderOpusConfig config = GroupDredConfig();
    config.fec_enabled = false;
    return config;
}

// Samples (48 kHz) of DRED the packet reaches back, 0 when it carries none.
inline int DredReach(const webrtc::Buffer& payload, int* dred_end = nullptr) {
    int error = 0;
    OpusDREDDecoder* decoder = opus_dred_decoder_create(&error);
    OpusDRED* dred = opus_dred_alloc(&error);
    int end = 0;
    int reach = 0;
    const std::shared_ptr<const std::vector<uint8_t>> weights = DnnWeights();
    if (decoder && dred && weights &&
        opus_dred_decoder_ctl(decoder, OPUS_SET_DNN_BLOB(weights->data(), static_cast<opus_int32>(weights->size()))) ==
            OPUS_OK) {
        reach = opus_dred_parse(decoder, dred, payload.data(), static_cast<opus_int32>(payload.size()), 48000, 48000,
                                &end, 1);
    }
    if (dred) {
        opus_dred_free(dred);
    }
    if (decoder) {
        opus_dred_decoder_destroy(decoder);
    }
    if (dred_end) {
        *dred_end = end;
    }
    return reach > 0 ? reach : 0;
}

}  // namespace opus_dred_test

#endif  // THIRD_PARTY_WEBRTC_TESTS_OPUS_DRED_TEST_SIGNAL_H_
