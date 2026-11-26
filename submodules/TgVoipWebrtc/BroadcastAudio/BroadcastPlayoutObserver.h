#ifndef BROADCAST_AUDIO_PLAYOUT_OBSERVER_H
#define BROADCAST_AUDIO_PLAYOUT_OBSERVER_H

#include "BroadcastAudioCore.h"

#include "api/scoped_refptr.h"
#include "modules/audio_device/include/audio_device.h"
#include "modules/audio_device/include/audio_device_data_observer.h"

#include <memory>

namespace broadcast_audio {

// Attaches a core to an audio device: webrtc calls OnRenderData with each playout block after the call's own WebRTC
// playout filled it, and while the core is active the core overwrites the block (the engine's own technique,
// GroupInstanceCustomImpl's AudioDeviceDataObserverImpl). Other calls on a shared device are not touched: the observer
// wraps one call's device.
class PlayoutObserver : public webrtc::AudioDeviceDataObserver {
public:
    explicit PlayoutObserver(std::shared_ptr<Core> core);

    void OnCaptureData(const void *audio_samples, size_t num_samples, size_t bytes_per_sample, size_t num_channels, uint32_t samples_per_sec) override;
    void OnRenderData(const void *audio_samples, size_t num_samples, size_t bytes_per_sample, size_t num_channels, uint32_t samples_per_sec) override;

private:
    std::shared_ptr<Core> _core;
};

// `module` with the core attached to its playout.
webrtc::scoped_refptr<webrtc::AudioDeviceModule> wrapWithBroadcastAudio(webrtc::scoped_refptr<webrtc::AudioDeviceModule> module, std::shared_ptr<Core> core);

} // namespace broadcast_audio

#endif
