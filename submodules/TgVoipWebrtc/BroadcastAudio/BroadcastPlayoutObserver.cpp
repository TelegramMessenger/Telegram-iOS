#include "BroadcastPlayoutObserver.h"

namespace broadcast_audio {

PlayoutObserver::PlayoutObserver(std::shared_ptr<Core> core) :
_core(std::move(core)) {
}

void PlayoutObserver::OnCaptureData(const void *, size_t, size_t, size_t, uint32_t) {
}

void PlayoutObserver::OnRenderData(const void *audio_samples, size_t num_samples, size_t bytes_per_sample, size_t num_channels, uint32_t samples_per_sec) {
    // The engine's checks: interleaved 16-bit, one 10 ms block.
    if (bytes_per_sample != num_channels * 2) {
        return;
    }
    if (samples_per_sec == 0 || samples_per_sec % 100 != 0 || num_samples != samples_per_sec / 100) {
        return;
    }
    if (_core) {
        // The block is the device's playout buffer, which this observer is allowed to rewrite.
        _core->render((int16_t *)audio_samples, num_samples, num_channels, samples_per_sec);
    }
}

webrtc::scoped_refptr<webrtc::AudioDeviceModule> wrapWithBroadcastAudio(webrtc::scoped_refptr<webrtc::AudioDeviceModule> module, std::shared_ptr<Core> core) {
    return webrtc::CreateAudioDeviceWithDataObserver(module, std::make_unique<PlayoutObserver>(std::move(core)));
}

} // namespace broadcast_audio
