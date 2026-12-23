// Quality report for Opus DRED in group calls, before senders go live (design
// docs/superpowers/specs/2026-11-26-opus-dred-group-calls-design.md, plan Task 5).
//
//   ./build-input/bazel-9.2.0-darwin-arm64 run //third-party/webrtc:opus_dred_quality -- \
//     --input speech48k.pcm --out-dir out --seed 1
//
// Senders: A = today's iOS group sender (60 ms, 32768 bps, FEC, loss figure 0, no DRED); B = with DRED (60 ms, 40000
// bps, FEC, DRED 1 s, loss figure fixed at 25%); B' = B with FEC off; C = Android/desktop today (120 ms, 32768 bps,
// FEC, loss figure 0; raw libopus, since our WebRTC has no 120 ms frames). Receivers: 1 = NetEq's own concealment;
// 2 = WebRTC-Audio-OpusDred + WebRTC-Audio-OpusGeneratePlc. Packets reach NetEq at their send times; losses are
// Gilbert-Elliott (mean burst 3 packets) or a Wi-Fi stall (one 300-800 ms burst every 5 s). Rebuilt audio plays late,
// so the listener still hears concealment during an outage: the measure of success is lost audio recovered.

#include <cmath>
#include <cstdio>
#include <cstring>
#include <map>
#include <memory>
#include <random>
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
#include "modules/audio_processing/utility/pffft_wrapper.h"
#include "system_wrappers/include/clock.h"
#include "OpusDredTestSignal.h"

namespace {

constexpr int kRate = 48000;

struct Sender {
    std::string name;
    int frame_ms;
    int bitrate;
    bool fec;
    int dred_10ms;
    int fixed_loss;
    bool raw_libopus;  // 120 ms frames: our WebRTC encoder has none
};

struct Receiver {
    std::string name;
    std::string trials;
};

std::vector<webrtc::Buffer> Encode(const Sender& s, const std::vector<int16_t>& pcm) {
    if (!s.raw_libopus) {
        webrtc::AudioEncoderOpusConfig config = opus_dred_test::GroupDredConfig();
        config.frame_size_ms = s.frame_ms;
        config.bitrate_bps = s.bitrate;
        config.fec_enabled = s.fec;
        config.dred_duration_10ms = s.dred_10ms;
        config.fixed_packet_loss_percent = s.fixed_loss;
        return opus_dred_test::EncodeWithDred(webrtc::CreateEnvironment(), config, pcm);
    }
    int error = 0;
    OpusEncoder* encoder = opus_encoder_create(kRate, 1, OPUS_APPLICATION_VOIP, &error);
    opus_encoder_ctl(encoder, OPUS_SET_BITRATE(s.bitrate));
    opus_encoder_ctl(encoder, OPUS_SET_INBAND_FEC(s.fec ? 1 : 0));
    opus_encoder_ctl(encoder, OPUS_SET_PACKET_LOSS_PERC(s.fixed_loss));
    opus_encoder_ctl(encoder, OPUS_SET_COMPLEXITY(5));
    opus_encoder_ctl(encoder, OPUS_SET_MAX_BANDWIDTH(OPUS_BANDWIDTH_FULLBAND));
    opus_encoder_ctl(encoder, OPUS_SET_DRED_DURATION(s.dred_10ms));
    const size_t frame = static_cast<size_t>(kRate / 1000 * s.frame_ms);
    std::vector<webrtc::Buffer> packets;
    for (size_t offset = 0; offset + frame <= pcm.size(); offset += frame) {
        unsigned char out[4000];
        const int len = opus_encode(encoder, pcm.data() + offset, static_cast<int>(frame), out, sizeof(out));
        packets.emplace_back(out, len > 0 ? static_cast<size_t>(len) : 0);
    }
    opus_encoder_destroy(encoder);
    return packets;
}

// Which packets are lost, for a stream of `count` packets of `frame_ms`.
std::vector<bool> LossPattern(const std::string& kind, size_t count, int frame_ms, unsigned seed) {
    std::mt19937 rng(seed);
    std::uniform_real_distribution<double> unit(0.0, 1.0);
    std::vector<bool> lost(count, false);
    if (kind == "stall") {
        // One 300-800 ms burst every 5 s, starting at a random point of each 5 s.
        const int per5s = 5000 / frame_ms;
        for (size_t block = 0; block * per5s < count; block++) {
            const int length_ms = 300 + static_cast<int>(unit(rng) * 500);
            const int length = (length_ms + frame_ms - 1) / frame_ms;
            const int start = static_cast<int>(block * per5s) + static_cast<int>(unit(rng) * (per5s - length));
            for (int i = start; i < start + length && i < static_cast<int>(count); i++) {
                lost[i] = true;
            }
        }
        return lost;
    }
    // Gilbert-Elliott, mean burst 3 packets (p_bad->good = 1/3), average loss L.
    const double average = kind == "ge5" ? 0.05 : kind == "ge10" ? 0.10 : 0.20;
    const double badToGood = 1.0 / 3.0;
    const double goodToBad = average * badToGood / (1.0 - average);
    bool bad = false;
    for (size_t i = 0; i < count; i++) {
        bad = bad ? unit(rng) >= badToGood : unit(rng) < goodToBad;
        lost[i] = bad;
    }
    // Keep the first second clean: NetEq settles and the encoder builds DRED history.
    for (size_t i = 0; i < count && static_cast<int>(i) * frame_ms < 1000; i++) {
        lost[i] = false;
    }
    return lost;
}

struct Outcome {
    std::vector<int16_t> output;
    webrtc::NetEqLifetimeStatistics lifetime;
    double secondary_samples = 0.0;
    double lost_samples = 0.0;
};

Outcome RunNetEq(const std::vector<webrtc::Buffer>& packets, int frame_ms, const std::vector<bool>& lost,
                 const std::string& trials) {
    webrtc::SimulatedClock clock(webrtc::Timestamp::Seconds(1000));
    const webrtc::Environment env = webrtc::CreateEnvironment(&clock, std::make_unique<webrtc::FieldTrials>(trials));
    webrtc::NetEq::Config config;
    config.enable_muted_state = true;
    config.enable_fast_accelerate = true;  // as both group engines
    auto neteq = webrtc::DefaultNetEqFactory().Create(env, config, opus_dred_test::MakeWeightedOpusDecoderFactory());
    neteq->RegisterPayloadType(111, webrtc::SdpAudioFormat("opus", 48000, 2));
    Outcome outcome;
    const uint32_t frame_samples = static_cast<uint32_t>(kRate / 1000 * frame_ms);
    const int duration_ms = static_cast<int>(packets.size()) * frame_ms + 1000;
    size_t next = 0;
    webrtc::AudioFrame frame;
    for (int now = 0; now < duration_ms; now += 10) {
        while (next < packets.size() && static_cast<int>(next) * frame_ms <= now) {
            if (lost[next]) {
                outcome.lost_samples += frame_samples;
            } else {
                webrtc::RTPHeader header;
                header.payloadType = 111;
                header.sequenceNumber = static_cast<uint16_t>(1000 + next);
                header.timestamp = 90000 + static_cast<uint32_t>(next) * frame_samples;
                header.ssrc = 0x1234;
                neteq->InsertPacket(header, std::span<const uint8_t>(packets[next].data(), packets[next].size()),
                                    clock.CurrentTime());
            }
            next++;
        }
        bool muted = false;
        neteq->GetAudio(&frame, &muted);
        const int16_t* data = frame.data();
        for (size_t i = 0; i < frame.samples_per_channel_; i++) {
            outcome.output.push_back(muted ? 0 : data[i * frame.num_channels_]);
        }
        clock.AdvanceTimeMilliseconds(10);
    }
    webrtc::NetEqNetworkStatistics network;
    neteq->NetworkStatistics(&network);
    outcome.lifetime = neteq->GetLifetimeStatistics();
    outcome.secondary_samples = network.secondary_decoded_rate / 16384.0 * outcome.output.size();
    return outcome;
}

void WriteWav(const std::string& path, const std::vector<int16_t>& pcm) {
    FILE* f = std::fopen(path.c_str(), "wb");
    if (!f) {
        return;
    }
    const uint32_t dataBytes = static_cast<uint32_t>(pcm.size() * 2);
    const uint32_t riffSize = 36 + dataBytes;
    const uint16_t pcmFormat = 1, channels = 1, bits = 16, blockAlign = 2;
    const uint32_t fmtSize = 16, rate = kRate, byteRate = kRate * 2;
    std::fwrite("RIFF", 1, 4, f);
    std::fwrite(&riffSize, 4, 1, f);
    std::fwrite("WAVEfmt ", 1, 8, f);
    std::fwrite(&fmtSize, 4, 1, f);
    std::fwrite(&pcmFormat, 2, 1, f);
    std::fwrite(&channels, 2, 1, f);
    std::fwrite(&rate, 4, 1, f);
    std::fwrite(&byteRate, 4, 1, f);
    std::fwrite(&blockAlign, 2, 1, f);
    std::fwrite(&bits, 2, 1, f);
    std::fwrite("data", 1, 4, f);
    std::fwrite(&dataBytes, 4, 1, f);
    std::fwrite(pcm.data(), 2, pcm.size(), f);
    std::fclose(f);
}

// Lag (samples) of `output` behind `input`, by cross-correlation over the first 5 s.
int Align(const std::vector<int16_t>& input, const std::vector<int16_t>& output) {
    const size_t n = std::min<size_t>(input.size(), kRate * 5);
    int best = 0;
    double bestScore = -1e300;
    for (int lag = 0; lag < 9600; lag += 1) {
        double score = 0.0;
        for (size_t i = 0; i + lag < output.size() && i < n; i += 4) {
            score += static_cast<double>(input[i]) * output[i + lag];
        }
        if (score > bestScore) {
            bestScore = score;
            best = lag;
        }
    }
    return best;
}

// Mean log-spectral distance (dB), 1024-point Hann frames, hop 512, 50 Hz-20 kHz, speech frames only.
double LogSpectralDistance(const std::vector<int16_t>& input, const std::vector<int16_t>& output, int lag) {
    constexpr size_t kN = 1024;
    webrtc::Pffft fft(kN, webrtc::Pffft::FftType::kReal);
    auto in = fft.CreateBuffer();
    auto out = fft.CreateBuffer();
    std::vector<double> window(kN);
    for (size_t i = 0; i < kN; i++) {
        window[i] = 0.5 - 0.5 * std::cos(2.0 * M_PI * i / kN);
    }
    auto spectrum = [&](const std::vector<int16_t>& x, size_t start, std::vector<double>* db) {
        auto view = in->GetView();
        for (size_t i = 0; i < kN; i++) {
            view[i] = static_cast<float>(x[start + i] * window[i]);
        }
        fft.ForwardTransform(*in, out.get(), /*ordered=*/true);
        const auto o = out->GetConstView();
        db->assign(kN / 2, 0.0);
        for (size_t k = 1; k < kN / 2; k++) {
            const double re = o[2 * k], im = o[2 * k + 1];
            (*db)[k] = 10.0 * std::log10(re * re + im * im + 1e-3);
        }
    };
    const size_t first = 50 * kN / kRate + 1, last = 20000 * kN / kRate;
    double sum = 0.0;
    int frames = 0;
    std::vector<double> a, b;
    for (size_t start = 0; start + kN < input.size() && start + lag + kN < output.size(); start += kN / 2) {
        double energy = 0.0;
        for (size_t i = 0; i < kN; i++) {
            energy += static_cast<double>(input[start + i]) * input[start + i];
        }
        if (std::sqrt(energy / kN) < 300.0) {
            continue;  // pauses
        }
        spectrum(input, start, &a);
        spectrum(output, start + lag, &b);
        double d = 0.0;
        for (size_t k = first; k <= last; k++) {
            d += (a[k] - b[k]) * (a[k] - b[k]);
        }
        sum += std::sqrt(d / (last - first + 1));
        frames++;
    }
    return frames ? sum / frames : 0.0;
}

}  // namespace

int main(int argc, char** argv) {
    std::string inputPath, outDir = ".";
    unsigned seed = 1;
    for (int i = 1; i + 1 < argc; i += 2) {
        if (!std::strcmp(argv[i], "--input")) inputPath = argv[i + 1];
        else if (!std::strcmp(argv[i], "--out-dir")) outDir = argv[i + 1];
        else if (!std::strcmp(argv[i], "--seed")) seed = static_cast<unsigned>(std::atoi(argv[i + 1]));
    }
    FILE* f = std::fopen(inputPath.c_str(), "rb");
    if (!f) {
        std::fprintf(stderr, "cannot read --input %s\n", inputPath.c_str());
        return 1;
    }
    std::vector<int16_t> pcm;
    int16_t sample;
    while (std::fread(&sample, 2, 1, f) == 1) pcm.push_back(sample);
    std::fclose(f);

    const Sender A{"A", 60, 32768, true, 0, 0, false};
    const Sender B{"B", 60, 40000, true, 100, 25, false};
    const Sender Bp{"B'", 60, 40000, false, 100, 25, false};
    const Sender C{"C", 120, 32768, true, 0, 0, true};
    const Receiver R1{"1", ""};
    const Receiver R2{"2", "WebRTC-Audio-OpusDred/Enabled/WebRTC-Audio-OpusGeneratePlc/Enabled/"};
    const std::vector<std::pair<Sender, Receiver>> rows = {{A, R1}, {A, R2}, {B, R1}, {B, R2}, {Bp, R2}, {C, R1}, {C, R2}};
    std::map<std::string, std::vector<webrtc::Buffer>> encoded;
    for (const Sender& s : {A, B, Bp, C}) {
        encoded[s.name] = Encode(s, pcm);
    }

    std::printf("Input %.1f s. Recovered = lost audio decoded from FEC or DRED; concealed = concealment samples / lost "
                "samples; delay = mean jitter-buffer delay; target = NetEq's mean target delay.\n\n",
                pcm.size() / static_cast<double>(kRate));
    std::printf("| loss | row | lost | recovered | concealed | delay ms | target ms |\n|---|---|---|---|---|---|---|\n");
    for (const std::string kind : {"ge5", "ge10", "ge20", "stall"}) {
        for (const auto& [s, r] : rows) {
            const auto& packets = encoded[s.name];
            const auto lost = LossPattern(kind, packets.size(), s.frame_ms, seed);
            const Outcome o = RunNetEq(packets, s.frame_ms, lost, r.trials);
            const double delay = o.lifetime.jitter_buffer_emitted_count
                                     ? static_cast<double>(o.lifetime.jitter_buffer_delay_ms) /
                                           o.lifetime.jitter_buffer_emitted_count
                                     : 0.0;
            const double target = o.lifetime.jitter_buffer_emitted_count
                                      ? static_cast<double>(o.lifetime.jitter_buffer_target_delay_ms) /
                                            o.lifetime.jitter_buffer_emitted_count
                                      : 0.0;
            std::printf("| %s | %s·%s | %.1f%% | %.0f%% | %.0f%% | %.0f | %.0f |\n", kind.c_str(), s.name.c_str(),
                        r.name.c_str(), 100.0 * o.lost_samples / (packets.size() * kRate / 1000.0 * s.frame_ms),
                        o.lost_samples ? 100.0 * o.secondary_samples / o.lost_samples : 0.0,
                        o.lost_samples ? 100.0 * o.lifetime.concealed_samples / o.lost_samples : 0.0, delay, target);
            std::string name = kind + "_" + s.name + r.name;
            for (auto& ch : name) {
                if (ch == '\'') ch = 'p';
            }
            WriteWav(outDir + "/" + name + ".wav", o.output);
        }
    }

    std::printf("\nClean channel, receiver 1 (log-spectral distance to the input, lower is closer):\n\n");
    std::printf("| sender | total kbit/s | LSD dB |\n|---|---|---|\n");
    for (const Sender& s : {A, B, Bp}) {
        const auto& packets = encoded[s.name];
        const std::vector<bool> none(packets.size(), false);
        const Outcome o = RunNetEq(packets, s.frame_ms, none, "");
        const int lag = Align(pcm, o.output);
        double bytes = 0.0;
        for (const auto& p : packets) bytes += p.size();
        std::printf("| %s | %.1f | %.2f |\n", s.name.c_str(), bytes * 8 / (packets.size() * s.frame_ms / 1000.0) / 1000.0,
                    LogSpectralDistance(pcm, o.output, lag));
        std::string name = "clean_" + s.name;
        for (auto& ch : name) {
            if (ch == '\'') ch = 'p';
        }
        WriteWav(outDir + "/" + name + ".wav", o.output);
    }
    return 0;
}
