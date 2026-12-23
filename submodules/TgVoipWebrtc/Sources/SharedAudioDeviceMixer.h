#ifndef TGVOIPWEBRTC_SHARED_AUDIO_DEVICE_MIXER_H
#define TGVOIPWEBRTC_SHARED_AUDIO_DEVICE_MIXER_H

#include "modules/audio_device/include/audio_device_defines.h"
#include "rtc_base/synchronization/mutex.h"

#include <cstddef>
#include <cstdint>
#include <vector>

namespace tgcalls_ios {

// The transports of the calls sharing one audio device (WrappedAudioDeviceModuleIOS in
// OngoingCallThreadLocalContext.mm): each call's child module registers its transport here, and playout mixes the
// active ones. Recording goes to every registered transport, active or not, as it always has.
class SharedAudioDeviceMixer {
public:
    // Takes `previous` out of the list and puts `current` in, with its activity. Either may be null.
    void updateTransport(webrtc::AudioTransport *previous, webrtc::AudioTransport *current, bool isActive);
    void setTransportActive(webrtc::AudioTransport *transport, bool isActive);

    // The device's playout callback (webrtc::AudioTransport::NeedMorePlayData's contract: `nBytesPerSample` is the
    // size of one frame, `nSamples` the frames per channel).
    int32_t needMorePlayData(size_t nSamples, size_t nBytesPerSample, size_t nChannels, uint32_t samplesPerSec, void *audioSamples, size_t &nSamplesOut, int64_t *elapsed, int64_t *ntp);

    // Calls `f` with each registered transport, under the list's lock.
    template <typename F>
    void forEachTransport(F &&f) {
        webrtc::MutexLock lock(&_mutex);
        for (auto &entry : _transports) {
            f(entry.transport);
        }
    }

    // Calls `f` with the most recently registered transport, if any, under the list's lock.
    template <typename F>
    void withLastTransport(F &&f) {
        webrtc::MutexLock lock(&_mutex);
        if (!_transports.empty()) {
            f(_transports.back().transport);
        }
    }

private:
    struct Entry {
        webrtc::AudioTransport *transport = nullptr;
        bool isActive = false;
    };

    webrtc::Mutex _mutex;
    std::vector<Entry> _transports;
    std::vector<int16_t> _mixSamples;
};

} // namespace tgcalls_ios

#endif
