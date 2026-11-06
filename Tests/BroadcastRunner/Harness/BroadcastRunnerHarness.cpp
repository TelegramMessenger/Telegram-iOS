#include "BroadcastRunnerHarness.h"

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <cstdlib>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <thread>
#include <unistd.h>
#include <vector>

#include "BroadcastAudioCoreBridge.h"
#include "BroadcastPlayoutObserver.h"

#include "broadcast_metrics.h"
#include "broadcast_report.h"
#include "broadcast_signals.h"
#include "group_participant.h"

#include "FakeAudioDeviceModule.h"
#include "StaticThreads.h"
#include "group/GroupInstanceCustomImpl.h"
#include "platform/PlatformInterface.h"

#include "modules/audio_device/include/audio_device.h"

#include "submodules/TgVoipWebrtc/tgcalls/tools/go_sfu/go_sfu.h"

// The host webrtc build leaves out audio_device_impl.cc; audio_device_data_observer.cc references its factory. Every
// host binary supplies the stub (tgcalls_cli's main.cpp does the same).
namespace webrtc {
rtc::scoped_refptr<AudioDeviceModule> AudioDeviceModule::Create(AudioDeviceModule::AudioLayer, TaskQueueFactory *) {
    return nullptr;
}
} // namespace webrtc

namespace {

// tools/cli/broadcast_mode.cpp's constants (here and below, the CLI's broadcast sources at tgcalls 66a4591).
constexpr int kListenerId = 100;
constexpr int kClientId = 1;
constexpr int kSpeakers = 3;
constexpr int kRetainMs = 30000;

// tools/cli/broadcast_mode.cpp's profileRoundTripMs: the round trip of a link profile.
int profileRoundTripMs(const std::string &profile) {
    if (profile == "wifi") return 20;
    if (profile == "lte") return 60;
    if (profile == "poor-lte") return 150;
    if (profile == "3g") return 300;
    if (profile == "step-down") return 80;
    auto comma = profile.find(',');
    if (comma != std::string::npos) {
        return std::atoi(profile.c_str() + comma + 1);
    }
    return 100;
}

void sleepMs(int ms) {
    std::this_thread::sleep_for(std::chrono::milliseconds(ms));
}

// tools/cli/broadcast_listener.cpp's SilentRecorder: a muted listener's microphone, paced in real time.
class SilentRecorder : public tgcalls::FakeAudioDeviceModule::Recorder {
public:
    SilentRecorder() : _buffer(480 * 2, 0) {
    }

    tgcalls::AudioFrame Record() override {
        tgcalls::AudioFrame frame;
        frame.audio_samples = _buffer.data();
        frame.num_samples = 480;
        frame.bytes_per_sample = sizeof(int16_t);
        frame.num_channels = 2;
        frame.samples_per_sec = 48000;
        frame.elapsed_time_ms = 0;
        frame.ntp_time_ms = 0;
        return frame;
    }

    int32_t WaitForUs() override {
        return _pacer.nextWaitUs();
    }

private:
    std::vector<int16_t> _buffer;
    broadcast::RealTimePacer _pacer;
};

// The listener's share of the shared call device, as the iOS child module gives an engine (Sources/
// OngoingCallThreadLocalContext.mm): the device plays from the call's start, so the engine's playout start and stop
// do not reach it. Everything else is the device's.
class SharedDeviceChild : public tgcalls::DefaultWrappedAudioDeviceModule {
public:
    explicit SharedDeviceChild(rtc::scoped_refptr<webrtc::AudioDeviceModule> device) :
    tgcalls::DefaultWrappedAudioDeviceModule(device) {
    }

    int32_t InitPlayout() override {
        return 0;
    }

    bool PlayoutIsInitialized() const override {
        return true;
    }

    int32_t StartPlayout() override {
        return 0;
    }

    int32_t StopPlayout() override {
        return 0;
    }

    bool Playing() const override {
        return true;
    }
};

struct RtcCallback {
    std::mutex mutex;
    void (*function)(void *, bool) = nullptr;
    void *context = nullptr;
    bool lastConnected = false;
};

} // namespace

struct BroadcastRunnerHarness {
    std::string scenario;
    std::string profile;
    std::string events;
    int availabilityDelayMs = 0;
    bool quiet = false;
    bool unified = false;
    GoInt sfu = 0;
    std::shared_ptr<tgcalls::Threads> threads;
    std::vector<std::unique_ptr<ParticipantState>> speakers;
    std::map<uint32_t, std::string> speakerNames;
    std::shared_ptr<broadcast::RecordingRenderer> renderer;
    std::shared_ptr<broadcast::LevelRecorder> levels = std::make_shared<broadcast::LevelRecorder>();
    std::mutex sinksMutex;
    std::map<std::string, std::shared_ptr<broadcast::CodedFrameSink>> sinks;
    std::unique_ptr<ParticipantState> listener;
    BroadcastAudioCoreRef core = nullptr;
    std::shared_ptr<RtcCallback> rtcCallback = std::make_shared<RtcCallback>();
    std::optional<broadcast::ControllerPlayback> unifiedController;
    int64_t startMs = 0;
};

int32_t BroadcastRunnerHarnessSelfCheck(void) {
    GoSfu_Init();
    GoInt sfu = GoSfu_Create();
    if (sfu <= 0) {
        return 1;
    }
    GoSfu_Destroy(sfu);
    return 0;
}

BroadcastRunnerHarnessRef BroadcastRunnerHarnessCreate(const BroadcastRunnerConfig *config) {
    auto harness = std::make_unique<BroadcastRunnerHarness>();
    harness->scenario = config->scenario;
    harness->profile = config->profile;
    harness->events = config->events;
    harness->availabilityDelayMs = config->availabilityDelayMs;
    harness->quiet = config->quiet;
    const std::string &scenario = harness->scenario;
    if (scenario != "audio" && scenario != "tiles" && scenario != "unified" && scenario != "handoff") {
        fprintf(stderr, "Error: --broadcast-scenario must be audio, tiles, unified or handoff\n");
        return nullptr;
    }
    harness->unified = scenario == "unified";
    gGroupQuiet = config->quiet;
    gGroupStartTime = std::chrono::steady_clock::now();

    GoSfu_Init();
    harness->sfu = GoSfu_Create();
    if (harness->sfu <= 0) {
        fprintf(stderr, "Error: GoSfu_Create failed\n");
        return nullptr;
    }
    if (GoSfu_BroadcastConfigure(harness->sfu, const_cast<char *>(config->fixtureDir), config->availabilityDelayMs, kRetainMs) != 0) {
        fprintf(stderr, "Error: no broadcast fixtures in %s (run from the repository root, or pass --broadcast-fixtures)\n", config->fixtureDir);
        return nullptr;
    }
    std::string endpoints = "[";
    for (int i = 0; i < kSpeakers; i++) {
        endpoints += (i ? "," : "") + std::string("{\"participant\":") + std::to_string(i) + ",\"endpoint\":\"ep-" + std::to_string(i) + "\"}";
    }
    endpoints += "]";
    GoSfu_BroadcastSetVideoEndpoints(harness->sfu, const_cast<char *>(endpoints.c_str()));

    harness->threads = tgcalls::StaticThreads::getThreads();
    if (!harness->unified) {
        for (int i = 0; i < kSpeakers; i++) {
            broadcast::SpeakerTone tone = i == 0 ? broadcast::SpeakerTone::marker()
                                                 : broadcast::SpeakerTone::fixed(broadcast::kSpeakerFrequencies[i - 1]);
            auto speaker = createParticipant(i, false, harness->sfu, harness->threads, config->quiet, false, &harness->speakers,
                                             false, false, false, VideoFeed::Source, false, tone);
            if (!speaker) {
                fprintf(stderr, "Error: speaker %d failed to join\n", i);
                return nullptr;
            }
            harness->speakerNames[speaker->audioSsrc] = "speaker" + std::to_string(i);
            harness->speakers.push_back(std::move(speaker));
        }
        // As the CLI: the listener joins a call already under way, every speaker's audio reaching the SFU, plus 3 s.
        auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(15);
        bool flowing = false;
        while (std::chrono::steady_clock::now() < deadline) {
            flowing = true;
            for (const auto &speaker : harness->speakers) {
                flowing = flowing && speaker->connected.load() && GoSfu_QuerySsrcPackets(harness->sfu, (GoUint)speaker->audioSsrc) > 0;
            }
            if (flowing) {
                break;
            }
            sleepMs(50);
        }
        if (!flowing) {
            fprintf(stderr, "Error: the speakers' audio never reached the SFU\n");
            return nullptr;
        }
        sleepMs(3000);
    }
    if (GoSfu_BroadcastAddClient(harness->sfu, kClientId, const_cast<char *>(harness->profile.c_str()), const_cast<char *>(harness->events.c_str())) != 0) {
        fprintf(stderr, "Error: bad --broadcast-profile %s or --broadcast-events %s\n", harness->profile.c_str(), harness->events.c_str());
        return nullptr;
    }
    harness->renderer = std::make_shared<broadcast::RecordingRenderer>(harness->unified);
    if (scenario == "tiles") {
        for (int i = 0; i < kSpeakers; i++) {
            harness->sinks["ep-" + std::to_string(i)] = std::make_shared<broadcast::CodedFrameSink>();
        }
    }
    return harness.release();
}

int64_t BroadcastRunnerHarnessStart(BroadcastRunnerHarnessRef harness) {
    if (!harness->unified) {
        harness->core = BroadcastAudioCoreCreate();
        auto core = BroadcastAudioCoreShared(harness->core);
        auto state = std::make_unique<ParticipantState>();
        state->id = kListenerId;
        state->isReference = false;
        state->muted = true;
        state->broadcastAlive = std::make_shared<std::atomic<bool>>(true);
        state->logPath = "/tmp/tgcalls_broadcast_runner_p" + std::to_string(kListenerId) + "_" + std::to_string(getpid()) + ".log";
        ParticipantState *statePtr = state.get();
        auto rtcCallback = harness->rtcCallback;
        auto levels = harness->levels;
        auto renderer = harness->renderer;
        GoInt sfu = harness->sfu;

        tgcalls::GroupInstanceDescriptor descriptor;
        descriptor.threads = harness->threads;
        descriptor.config.need_log = true;
        descriptor.config.logPath = {state->logPath};
        descriptor.networkStateUpdated = [statePtr, rtcCallback](tgcalls::GroupNetworkState networkState) {
            statePtr->connected.store(networkState.isConnected);
            if (networkState.isConnected) {
                statePtr->wasConnected.store(true);
            }
            std::lock_guard<std::mutex> lock(rtcCallback->mutex);
            if (rtcCallback->function && rtcCallback->lastConnected != networkState.isConnected) {
                rtcCallback->lastConnected = networkState.isConnected;
                rtcCallback->function(rtcCallback->context, networkState.isConnected);
            }
        };
        // After the promotion, the speakers' levels come from the engine's RTP path, as the old engine's did.
        descriptor.audioLevelsUpdated = [levels](tgcalls::GroupLevelsUpdate const &update) {
            levels->record(update);
        };
        // The call's audio device: started with the call, carrying the audio core, shared with the engine.
        auto fakeCreator = tgcalls::FakeAudioDeviceModule::Creator(
            renderer, std::make_shared<SilentRecorder>(),
            tgcalls::FakeAudioDeviceModule::Options{.samples_per_sec = 48000, .num_channels = 2});
        descriptor.createAudioDeviceModule = [fakeCreator, core](webrtc::TaskQueueFactory *factory) -> rtc::scoped_refptr<webrtc::AudioDeviceModule> {
            auto device = broadcast_audio::wrapWithBroadcastAudio(fakeCreator(factory), core);
            if (!device) {
                return nullptr;
            }
            device->Init();
            device->InitPlayout();
            device->StartPlayout();
            return rtc::make_ref_counted<SharedDeviceChild>(device);
        };
        descriptor.requestMediaChannelDescriptions = [sfu](std::vector<uint32_t> const &ssrcs,
            std::function<void(std::vector<tgcalls::MediaChannelDescription> &&)> callback) -> std::shared_ptr<tgcalls::RequestMediaChannelDescriptionTask> {
            std::vector<tgcalls::MediaChannelDescription> descriptions;
            for (uint32_t ssrc : ssrcs) {
                tgcalls::MediaChannelDescription description;
                description.type = tgcalls::MediaChannelDescription::Type::Audio;
                description.audioSsrc = ssrc;
                description.userId = cliUserId((int)GoSfu_QuerySsrc(sfu, (GoUint)ssrc));
                descriptions.push_back(std::move(description));
            }
            callback(std::move(descriptions));
            return std::make_shared<SimpleRequestMediaChannelDescriptionTask>();
        };
        descriptor.outgoingAudioBitrateKbit = 32;
        descriptor.disableAudioInput = false;
        descriptor.disableIncomingChannels = false;
        descriptor.useDummyChannel = true;
        descriptor.videoContentType = tgcalls::VideoContentType::None;
        state->instance = std::make_unique<tgcalls::GroupInstanceCustomImpl>(std::move(descriptor));
        state->instance->setIsMuted(true);
        harness->listener = std::move(state);
    }
    harness->startMs = broadcast::wallClockMs();
    return harness->startMs;
}

BroadcastAudioCoreRef BroadcastRunnerHarnessAudioCore(BroadcastRunnerHarnessRef harness) {
    return harness->core;
}

int64_t BroadcastRunnerHarnessServerTimeMs(BroadcastRunnerHarnessRef harness) {
    return GoSfu_BroadcastServerTimeMs(harness->sfu);
}

int64_t BroadcastRunnerHarnessLastPartMs(BroadcastRunnerHarnessRef harness) {
    return GoSfu_BroadcastLastPartMs(harness->sfu);
}

int32_t BroadcastRunnerHarnessRejoinDelayMs(BroadcastRunnerHarnessRef harness) {
    return 2 * profileRoundTripMs(harness->profile);
}

uint8_t *BroadcastRunnerHarnessFetch(BroadcastRunnerHarnessRef harness, int32_t kind, int64_t timestampMs, int32_t channelId, int32_t quality, int32_t *status, int64_t *responseMs, size_t *length) {
    int outStatus = 2;
    long long outResponseMs = 0;
    int outLength = 0;
    char *data = GoSfu_BroadcastFetch(harness->sfu, kClientId, kind, timestampMs, channelId, quality, &outStatus, &outResponseMs, &outLength);
    *status = outStatus;
    *responseMs = outResponseMs;
    *length = data ? (size_t)outLength : 0;
    return (uint8_t *)data;
}

void BroadcastRunnerHarnessFree(void *bytes) {
    if (bytes) {
        GoSfu_Free((char *)bytes);
    }
}

void BroadcastRunnerHarnessRecordFrame(BroadcastRunnerHarnessRef harness, const char *endpointId, CVPixelBufferRef pixelBuffer, const uint8_t *y, int32_t strideY, int32_t width, int32_t height) {
    const int64_t arrivalMs = broadcast::wallClockMs();
    int counter = -1;
    int frameWidth = width;
    if (pixelBuffer) {
        frameWidth = (int)CVPixelBufferGetWidth(pixelBuffer);
        const int frameHeight = (int)CVPixelBufferGetHeight(pixelBuffer);
        if (CVPixelBufferLockBaseAddress(pixelBuffer, kCVPixelBufferLock_ReadOnly) == kCVReturnSuccess) {
            const bool planar = CVPixelBufferIsPlanar(pixelBuffer);
            const uint8_t *luma = (const uint8_t *)(planar ? CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0) : CVPixelBufferGetBaseAddress(pixelBuffer));
            const int stride = (int)(planar ? CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0) : CVPixelBufferGetBytesPerRow(pixelBuffer));
            counter = broadcast::readFrameCounter(luma, stride, frameWidth, frameHeight);
            CVPixelBufferUnlockBaseAddress(pixelBuffer, kCVPixelBufferLock_ReadOnly);
        }
    } else if (y) {
        counter = broadcast::readFrameCounter(y, strideY, width, height);
    }
    std::shared_ptr<broadcast::CodedFrameSink> sink;
    {
        std::lock_guard<std::mutex> lock(harness->sinksMutex);
        auto &slot = harness->sinks[endpointId];
        if (!slot) {
            slot = std::make_shared<broadcast::CodedFrameSink>();
        }
        sink = slot;
    }
    sink->onFrameAt(frameWidth, counter, arrivalMs);
}

void BroadcastRunnerHarnessRecordLevels(BroadcastRunnerHarnessRef harness, const BroadcastAudioLevel *levels, size_t count) {
    tgcalls::GroupLevelsUpdate update;
    for (size_t i = 0; i < count; i++) {
        tgcalls::GroupLevelUpdate entry;
        entry.ssrc = levels[i].ssrc;
        entry.value.level = levels[i].level;
        entry.value.voice = levels[i].voice;
        update.updates.push_back(entry);
    }
    harness->levels->record(update);
}

bool BroadcastRunnerHarnessPromote(BroadcastRunnerHarnessRef harness, void (*rtcConnected)(void *, bool), void *context) {
    ParticipantState *listener = harness->listener.get();
    if (!listener) {
        return false;
    }
    {
        std::lock_guard<std::mutex> lock(harness->rtcCallback->mutex);
        harness->rtcCallback->function = rtcConnected;
        harness->rtcCallback->context = context;
        harness->rtcCallback->lastConnected = false;
    }
    // tgcalls_cli's promoteListenerToSpeaker, with the engine never in broadcast: nothing for it to keep.
    listener->instance->setConnectionMode(tgcalls::GroupConnectionMode::GroupConnectionModeNone);
    std::mutex mutex;
    std::condition_variable cv;
    bool ready = false;
    std::string json;
    uint32_t ssrc = 0;
    listener->instance->emitJoinPayload([&](tgcalls::GroupJoinPayload const &payload) {
        std::lock_guard<std::mutex> lock(mutex);
        json = payload.json;
        ssrc = payload.audioSsrc;
        ready = true;
        cv.notify_one();
    });
    {
        std::unique_lock<std::mutex> lock(mutex);
        if (!cv.wait_for(lock, std::chrono::seconds(5), [&] { return ready; })) {
            fprintf(stderr, "Error: emitJoinPayload timed out promoting the listener\n");
            return false;
        }
    }
    listener->audioSsrc = ssrc;
    char *responseRaw = GoSfu_Join(harness->sfu, (GoInt)listener->id, const_cast<char *>(json.c_str()), 1);
    if (!responseRaw) {
        fprintf(stderr, "Error: GoSfu_Join returned null promoting the listener\n");
        return false;
    }
    std::string response(responseRaw);
    GoSfu_Free(responseRaw);
    if (response.find("\"error\"") != std::string::npos) {
        fprintf(stderr, "Error: GoSfu_Join failed promoting the listener: %s\n", response.c_str());
        return false;
    }
    listener->instance->setConnectionMode(tgcalls::GroupConnectionMode::GroupConnectionModeRtc);
    listener->instance->setJoinResponsePayload(response);
    listener->instance->setIsMuted(true);
    return true;
}

void BroadcastRunnerHarnessSetUnifiedController(BroadcastRunnerHarnessRef harness, const BroadcastRunnerControllerPlayback *playback) {
    broadcast::ControllerPlayback value;
    if (playback->hasStart) {
        value.startMs = playback->startMs;
    }
    value.stallCount = playback->stallCount;
    value.stallMs = playback->stallMs;
    if (playback->hasLatency) {
        value.latencyMedianMs = playback->latencyMedianMs;
    }
    harness->unifiedController = value;
}

int32_t BroadcastRunnerHarnessHeardBlocks(BroadcastRunnerHarnessRef harness, const char *tone) {
    auto report = harness->renderer->audioReport(harness->startMs, std::nullopt);
    return report.heardBlocks[tone];
}

uint8_t *BroadcastRunnerHarnessTestAudioPart(const uint32_t *ssrcs, int32_t count, const char *endpointsJSON, size_t *length) {
    *length = 0;
    if (count <= 0) {
        return nullptr;
    }
    std::vector<unsigned int> channelSsrcs(ssrcs, ssrcs + count);
    // Every slot empty: a silent part (the server fills empty slots with a CELT silence frame).
    std::vector<int> offsets((size_t)(50 * count + 1), 0);
    unsigned char unused = 0;
    int outLength = 0;
    char *part = GoSfu_TestBuildOpusPart(channelSsrcs.data(), count, const_cast<char *>(endpointsJSON), &unused, offsets.data(), &outLength);
    if (!part) {
        return nullptr;
    }
    *length = (size_t)outLength;
    return (uint8_t *)part;
}

bool BroadcastRunnerHarnessFinish(BroadcastRunnerHarnessRef harness, const char *reportPath, int32_t durationS, int32_t repetition, int32_t rejoins, int64_t promotedAtMs) {
    std::unique_ptr<BroadcastRunnerHarness> owned(harness);
    char *statsRaw = GoSfu_BroadcastStats(owned->sfu, kClientId);
    const std::string serverStats = statsRaw ? statsRaw : "{}";
    if (statsRaw) {
        GoSfu_Free(statsRaw);
    }
    if (owned->listener) {
        stopParticipant(owned->listener.get(), owned->sfu);
        if (getenv("BROADCAST_RUNNER_TRACE")) {
            // From here the device records nothing: the core's last chance to be heard (CLAUDE.md, "Diagnosing a run").
            printf("TRACE %lld listener stopped\n", (long long)(broadcast::wallClockMs() - owned->startMs));
        }
    }
    for (auto &speaker : owned->speakers) {
        stopParticipant(speaker.get(), owned->sfu);
    }

    std::optional<int64_t> promotedAt;
    if (promotedAtMs >= 0) {
        promotedAt = owned->startMs + promotedAtMs;
    }
    broadcast::BroadcastReportInput input;
    input.scenario = owned->scenario;
    input.profile = owned->profile;
    input.events = owned->events;
    input.implementation = "player";
    input.availabilityDelayMs = owned->availabilityDelayMs;
    input.durationS = durationS;
    input.repetition = repetition;
    input.rejoins = rejoins;
    input.audio = owned->renderer->audioReport(owned->startMs, promotedAt);
    if (getenv("BROADCAST_RUNNER_STALL_TRACE")) {
        // The stalls counted from each 250 ms offset on (no handoff window), so differences locate them in time.
        // See CLAUDE.md, "Diagnosing a run".
        // The last line, from the run's end on, is what the teardown alone recorded.
        for (int64_t offset = 0; offset <= (int64_t)durationS * 1000; offset += 250) {
            auto report = owned->renderer->audioReport(owned->startMs + offset, std::nullopt);
            printf("STALLTRACE %lld %d %lld\n", (long long)offset, report.stallCount, (long long)report.stallMs);
        }
    }
    {
        std::lock_guard<std::mutex> lock(owned->sinksMutex);
        for (const auto &[endpoint, sink] : owned->sinks) {
            input.video[endpoint] = sink->report(owned->startMs);
        }
    }
    input.levels = owned->levels->stats(owned->speakerNames);
    if (promotedAt) {
        input.handoff = owned->renderer->handoffReport(owned->startMs, *promotedAt);
    }
    input.serverStatsJson = serverStats;
    input.unifiedController = owned->unifiedController;
    const std::string text = broadcast::broadcastReportJson(input);

    bool written = true;
    if (reportPath && reportPath[0]) {
        FILE *file = fopen(reportPath, "w");
        if (file) {
            fwrite(text.data(), 1, text.size(), file);
            fputc('\n', file);
            fclose(file);
        } else {
            fprintf(stderr, "Error: cannot write %s\n", reportPath);
            written = false;
        }
    }
    printf("Broadcast %s on %s (player): audio start %s ms, latency %s ms, stalls %d (%lld ms), heard marker %d / 2300 %d / 2900 %d\n",
           owned->scenario.c_str(), owned->profile.c_str(),
           input.audio.startMs ? std::to_string(*input.audio.startMs).c_str() : "-",
           input.audio.latencyMedianMs ? std::to_string(*input.audio.latencyMedianMs).c_str() : "-",
           input.audio.stallCount, (long long)input.audio.stallMs, input.audio.heardBlocks["marker"],
           input.audio.heardBlocks["2300"], input.audio.heardBlocks["2900"]);
    fflush(stdout);

    owned->listener.reset();
    owned->speakers.clear();
    GoInt sfu = owned->sfu;
    BroadcastAudioCoreRef core = owned->core;
    owned.reset();
    if (core) {
        BroadcastAudioCoreRelease(core);
    }
    GoSfu_Destroy(sfu);
    GoSfu_Shutdown();
    return written;
}
