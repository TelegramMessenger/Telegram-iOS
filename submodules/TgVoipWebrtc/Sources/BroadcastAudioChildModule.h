#ifndef TGVOIPWEBRTC_BROADCAST_AUDIO_CHILD_MODULE_H
#define TGVOIPWEBRTC_BROADCAST_AUDIO_CHILD_MODULE_H

#include "BroadcastAudioCore.h"
#include "BroadcastPlayoutObserver.h"

#include "platform/PlatformInterface.h"

#include <memory>

namespace tgcalls_ios {

// A group call's child of the shared device with broadcast audio attached (broadcast_audio::wrapWithBroadcastAudio).
// The shared device keeps pulling after this call's engine has gone, and webrtc's data-observer wrapper never
// unregisters itself from the module it wraps: its RegisterAudioCallback(nullptr) only clears its own pointer,
// unsynchronized with the device thread, and its destructor does nothing. So this takes the wrapper out of the child's
// transport list on RegisterAudioCallback(nullptr) (what ~WebRtcVoiceEngine calls before its transport dies) and
// before the wrapper is destroyed. The mixer's removal waits for a pull in progress.
class BroadcastAudioChildModule : public tgcalls::DefaultWrappedAudioDeviceModule {
public:
    BroadcastAudioChildModule(webrtc::scoped_refptr<tgcalls::WrappedAudioDeviceModule> child, std::shared_ptr<broadcast_audio::Core> core) :
    tgcalls::DefaultWrappedAudioDeviceModule(broadcast_audio::wrapWithBroadcastAudio(child, std::move(core))),
    _child(child) {
    }

    virtual ~BroadcastAudioChildModule() {
        _child->RegisterAudioCallback(nullptr);
    }

    // The wrapper registers itself with the child here.
    virtual int32_t Init() override {
        const int32_t result = tgcalls::DefaultWrappedAudioDeviceModule::Init();
        if (result == 0) {
            _isInMix = true;
        }
        return result;
    }

    virtual int32_t RegisterAudioCallback(webrtc::AudioTransport *audioCallback) override {
        if (!audioCallback) {
            // Out of the mix first, so no pull can reach the transport being unregistered.
            _child->RegisterAudioCallback(nullptr);
            _isInMix = false;
            return tgcalls::DefaultWrappedAudioDeviceModule::RegisterAudioCallback(nullptr);
        }
        const int32_t result = tgcalls::DefaultWrappedAudioDeviceModule::RegisterAudioCallback(audioCallback);
        if (!_isInMix) {
            // Back into the mix: the wrapper's Init registers it with the child again (the shared device's Init has
            // no other effect).
            Init();
        }
        return result;
    }

    virtual void Stop() override {
        _child->Stop();
    }

    virtual void setIsActive(bool isActive) override {
        _child->setIsActive(isActive);
    }

private:
    webrtc::scoped_refptr<tgcalls::WrappedAudioDeviceModule> _child;
    bool _isInMix = false;
};

} // namespace tgcalls_ios

#endif
