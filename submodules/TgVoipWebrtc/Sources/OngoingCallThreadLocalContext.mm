#import <TgVoipWebrtc/OngoingCallThreadLocalContext.h>
#include <cstdint>

#import "MediaUtils.h"

#import "Instance.h"
#import "v2/InstanceV2Impl.h"
#import "v2/InstanceV2ReferenceImpl.h"
#import "v2/InstanceV2CompatImpl.h"
#import "v2wasm/InstanceV2PumpImpl.h"
#include "StaticThreads.h"

#import "VideoCaptureInterface.h"
#import "platform/darwin/VideoCameraCapturer.h"

#ifndef WEBRTC_IOS
#import "platform/darwin/VideoMetalViewMac.h"
#import "platform/darwin/GLVideoViewMac.h"
#import "platform/darwin/VideoSampleBufferViewMac.h"
#define UIViewContentModeScaleAspectFill kCAGravityResizeAspectFill
#define UIViewContentModeScaleAspect kCAGravityResizeAspect

#else
#import "platform/darwin/VideoMetalView.h"
#import "platform/darwin/VideoSampleBufferView.h"
#import "platform/darwin/VideoCaptureView.h"
#import "platform/darwin/CustomExternalCapturer.h"

#include "platform/darwin/iOS/tgcalls_audio_device_module_ios.h"
#include "platform/darwin/iOS/tgcalls_voice_processing_audio_unit.h"
#include "SharedAudioDeviceMixer.h"
#include "BroadcastAudioCoreBridge.h"
#include "CaptionAudioTap.h"
#include "AudioFrame.h"
#include "BroadcastPlayoutObserver.h"
#include "BroadcastAudioChildModule.h"

#include "platform/darwin/iOS/RTCAudioSession.h"
#include "platform/darwin/iOS/RTCAudioSessionConfiguration.h"

#endif

#import "group/GroupInstanceImpl.h"
#import "group/GroupInstanceCustomImpl.h"
#import "group/GroupInstanceReferenceImpl.h"

#import "VideoCaptureInterfaceImpl.h"

#include "sdk/objc/native/src/objc_frame_buffer.h"
#import "components/video_frame_buffer/RTCCVPixelBuffer.h"
#import "platform/darwin/TGRTCCVPixelBuffer.h"
#include "rtc_base/logging.h"
#include "api/task_queue/pending_task_safety_flag.h"
#include "api/units/time_delta.h"
#include <atomic>

#import <TdBinding/TdBinding.h>

@implementation OngoingCallConnectionDescription

- (instancetype _Nonnull)initWithConnectionId:(int64_t)connectionId ip:(NSString * _Nonnull)ip ipv6:(NSString * _Nonnull)ipv6 port:(int32_t)port peerTag:(NSData * _Nonnull)peerTag {
    self = [super init];
    if (self != nil) {
        _connectionId = connectionId;
        _ip = ip;
        _ipv6 = ipv6;
        _port = port;
        _peerTag = peerTag;
    }
    return self;
}

@end

@implementation VoipProxyServer

- (instancetype _Nonnull)initWithHost:(NSString * _Nonnull)host port:(int32_t)port username:(NSString * _Nullable)username password:(NSString * _Nullable)password {
    self = [super init];
    if (self != nil) {
        _host = host;
        _port = port;
        _username = username;
        _password = password;
    }
    return self;
}

@end


@implementation CallAudioTone

- (instancetype _Nonnull)initWithSamples:(NSData * _Nonnull)samples sampleRate:(NSInteger)sampleRate loopCount:(NSInteger)loopCount {
    self = [super init];
    if (self != nil) {
        _samples = samples;
        _sampleRate = sampleRate;
        _loopCount = loopCount;
    }
    return self;
}

- (std::shared_ptr<tgcalls::CallAudioTone>)asTone {
    std::vector<int16_t> data;
    data.resize(_samples.length / 2);
    memcpy(data.data(), _samples.bytes, _samples.length);
    
    return std::make_shared<tgcalls::CallAudioTone>(std::move(data), (int)_sampleRate, (int)_loopCount);
}

@end

namespace tgcalls {

class WrappedChildAudioDeviceModuleControl {
public:
    WrappedChildAudioDeviceModuleControl() {
    }
    
    virtual ~WrappedChildAudioDeviceModuleControl() {
        _mutex.Lock();
        _mutex.Unlock();
    }
    
public:
    void setActive() {
        _mutex.Lock();
        
        
        
        _mutex.Unlock();
    }
    
private:
    webrtc::Mutex _mutex;
};

class SharedAudioDeviceModule {
public:
    virtual ~SharedAudioDeviceModule() = default;
    
public:
    virtual webrtc::scoped_refptr<tgcalls::WrappedAudioDeviceModule> audioDeviceModule() = 0;
    virtual webrtc::scoped_refptr<tgcalls::WrappedAudioDeviceModule> makeChildAudioDeviceModule(bool isActive) = 0;
    // Starts the real device, retrying a bounded number of times on failure. Idempotent once running.
    virtual void start() = 0;
    // Stops the real device for good; later start() calls are ignored.
    virtual void stop() = 0;
};

}

class WrappedAudioDeviceModuleIOS : public tgcalls::DefaultWrappedAudioDeviceModule, public webrtc::AudioTransport {
public:
    WrappedAudioDeviceModuleIOS(webrtc::scoped_refptr<webrtc::AudioDeviceModule> impl) :
    tgcalls::DefaultWrappedAudioDeviceModule(impl) {
    }

    virtual ~WrappedAudioDeviceModuleIOS() {
        ActualStop();
    }

    virtual int32_t ActiveAudioLayer(AudioLayer *audioLayer) const override {
        return 0;
    }
    
    void UpdateAudioCallback(webrtc::AudioTransport *previousAudioCallback, webrtc::AudioTransport *audioCallback, bool isActive) {
        _mixer.updateTransport(previousAudioCallback, audioCallback, isActive);
    }

    void UpdateAudioCallbackIsActive(webrtc::AudioTransport *audioCallback, bool isActive) {
        _mixer.setTransportActive(audioCallback, isActive);
    }

    virtual int32_t RegisterAudioCallback(webrtc::AudioTransport *audioCallback) override {
        return 0;
    }

    virtual int32_t Init() override {
        return 0;
    }

    virtual int32_t Terminate() override {
        return 0;
    }

    virtual bool Initialized() const override {
        return true;
    }

    virtual int16_t PlayoutDevices() override {
        return 0;
    }

    virtual int16_t RecordingDevices() override {
        return 0;
    }

    virtual int32_t PlayoutDeviceName(uint16_t index, char name[webrtc::kAdmMaxDeviceNameSize], char guid[webrtc::kAdmMaxGuidSize]) override {
        return -1;
    }

    virtual int32_t RecordingDeviceName(uint16_t index, char name[webrtc::kAdmMaxDeviceNameSize], char guid[webrtc::kAdmMaxGuidSize]) override {
        return -1;
    }

    virtual int32_t SetPlayoutDevice(uint16_t index) override {
        return 0;
    }

    virtual int32_t SetPlayoutDevice(WindowsDeviceType device) override {
        return 0;
    }

    virtual int32_t SetRecordingDevice(uint16_t index) override {
        return 0;
    }

    virtual int32_t SetRecordingDevice(WindowsDeviceType device) override {
        return 0;
    }

    virtual int32_t PlayoutIsAvailable(bool *available) override {
        return 0;
    }

    virtual int32_t InitPlayout() override {
        return 0;
    }

    virtual bool PlayoutIsInitialized() const override {
        return true;
    }

    virtual int32_t RecordingIsAvailable(bool *available) override {
        if (available) {
            *available = true;
        }
        return 0;
    }

    virtual int32_t InitRecording() override {
        return 0;
    }

    virtual bool RecordingIsInitialized() const override {
        return true;
    }

    virtual int32_t StartPlayout() override {
        return 0;
    }

    virtual int32_t StopPlayout() override {
        return 0;
    }

    virtual bool Playing() const override {
        return true;
    }

    virtual int32_t StartRecording() override {
        return 0;
    }

    virtual int32_t StopRecording() override {
        return 0;
    }

    virtual bool Recording() const override {
        return true;
    }

    virtual int32_t InitSpeaker() override {
        return 0;
    }

    virtual bool SpeakerIsInitialized() const override {
        return true;
    }

    virtual int32_t InitMicrophone() override {
        return 0;
    }

    virtual bool MicrophoneIsInitialized() const override {
        return true;
    }

    virtual int32_t SpeakerVolumeIsAvailable(bool *available) override {
        if (available) {
            *available = false;
        }
        return 0;
    }

    virtual int32_t SetSpeakerVolume(uint32_t volume) override {
        return 0;
    }

    virtual int32_t SpeakerVolume(uint32_t* volume) const override {
        if (volume) {
            *volume = 0;
        }
        return 0;
    }

    virtual int32_t MaxSpeakerVolume(uint32_t *maxVolume) const override {
        if (maxVolume) {
            *maxVolume = 0;
        }
        return 0;
    }

    virtual int32_t MinSpeakerVolume(uint32_t *minVolume) const override {
        if (minVolume) {
            *minVolume = 0;
        }
        return 0;
    }

    virtual int32_t MicrophoneVolumeIsAvailable(bool *available) override {
        if (available) {
            *available = false;
        }
        return 0;
    }

    virtual int32_t SetMicrophoneVolume(uint32_t volume) override {
        return 0;
    }

    virtual int32_t MicrophoneVolume(uint32_t *volume) const override {
        if (volume) {
            *volume = 0;
        }
        return 0;
    }

    virtual int32_t MaxMicrophoneVolume(uint32_t *maxVolume) const override {
        if (maxVolume) {
            *maxVolume = 0;
        }
        return 0;
    }

    virtual int32_t MinMicrophoneVolume(uint32_t *minVolume) const override {
        if (minVolume) {
            *minVolume = 0;
        }
        return 0;
    }

    virtual int32_t SpeakerMuteIsAvailable(bool *available) override {
        if (available) {
            *available = false;
        }
        return 0;
    }

    virtual int32_t SetSpeakerMute(bool enable) override {
        return 0;
    }

    virtual int32_t SpeakerMute(bool *enabled) const override {
        if (enabled) {
            *enabled = false;
        }
        return 0;
    }

    virtual int32_t MicrophoneMuteIsAvailable(bool *available) override {
        if (available) {
            *available = false;
        }
        return 0;
    }

    virtual int32_t SetMicrophoneMute(bool enable) override {
        return 0;
    }

    virtual int32_t MicrophoneMute(bool *enabled) const override {
        if (enabled) {
            *enabled = false;
        }
        return 0;
    }

    virtual int32_t StereoPlayoutIsAvailable(bool *available) const override {
        if (available) {
            *available = false;
        }
        return 0;
    }

    virtual int32_t SetStereoPlayout(bool enable) override {
        return 0;
    }

    virtual int32_t StereoPlayout(bool *enabled) const override {
        if (enabled) {
            *enabled = false;
        }
        return 0;
    }

    virtual int32_t StereoRecordingIsAvailable(bool *available) const override {
        if (available) {
            *available = false;
        }
        return 0;
    }

    virtual int32_t SetStereoRecording(bool enable) override {
        return 0;
    }

    virtual int32_t StereoRecording(bool *enabled) const override {
        if (enabled) {
            *enabled = false;
        }
        return 0;
    }

    virtual int32_t PlayoutDelay(uint16_t* delayMS) const override {
        if (delayMS) {
            *delayMS = 0;
        }
        return 0;
    }

    virtual bool BuiltInAECIsAvailable() const override {
        return true;
    }

    virtual bool BuiltInAGCIsAvailable() const override {
        return true;
    }

    virtual bool BuiltInNSIsAvailable() const override {
        return true;
    }

    virtual int32_t EnableBuiltInAEC(bool enable) override {
        return 0;
    }

    virtual int32_t EnableBuiltInAGC(bool enable) override {
        return 0;
    }

    virtual int32_t EnableBuiltInNS(bool enable) override {
        return 0;
    }

    virtual int32_t GetPlayoutUnderrunCount() const override {
        return 0;
    }
    
    virtual int GetPlayoutAudioParameters(webrtc::AudioParameters *params) const override {
        return WrappedInstance()->GetPlayoutAudioParameters(params);
    }
    
    virtual int GetRecordAudioParameters(webrtc::AudioParameters *params) const override {
        return WrappedInstance()->GetRecordAudioParameters(params);
    }
    
public:
    virtual int32_t RecordedDataIsAvailable(
        const void* audioSamples,
        size_t nSamples,
        size_t nBytesPerSample,
        size_t nChannels,
        uint32_t samplesPerSec,
        uint32_t totalDelayMS,
        int32_t clockDrift,
        uint32_t currentMicLevel,
        bool keyPressed,
        uint32_t& newMicLevel
    ) override {
        writeCaptionMicrophone(audioSamples, nSamples, nBytesPerSample, nChannels, samplesPerSec);
        _mixer.forEachTransport([&](webrtc::AudioTransport *transport) {
            transport->RecordedDataIsAvailable(
                audioSamples,
                nSamples,
                nBytesPerSample,
                nChannels,
                samplesPerSec,
                totalDelayMS,
                clockDrift,
                currentMicLevel,
                keyPressed,
                newMicLevel
            );
        });
        return 0;
    }
    
    virtual int32_t RecordedDataIsAvailable(
        const void *audioSamples,
        size_t nSamples,
        size_t nBytesPerSample,
        size_t nChannels,
        uint32_t samplesPerSec,
        uint32_t totalDelayMS,
        int32_t clockDrift,
        uint32_t currentMicLevel,
        bool keyPressed,
        uint32_t& newMicLevel,
        std::optional<int64_t> estimatedCaptureTimeNS
    ) override {
        writeCaptionMicrophone(audioSamples, nSamples, nBytesPerSample, nChannels, samplesPerSec);
        _mixer.forEachTransport([&](webrtc::AudioTransport *transport) {
            transport->RecordedDataIsAvailable(
                audioSamples,
                nSamples,
                nBytesPerSample,
                nChannels,
                samplesPerSec,
                totalDelayMS,
                clockDrift,
                currentMicLevel,
                keyPressed,
                newMicLevel,
                estimatedCaptureTimeNS
            );
        });
        return 0;
    }

    // Implementation has to setup safe values for all specified out parameters.
    virtual int32_t NeedMorePlayData(
        size_t nSamples,
        size_t nBytesPerSample,
        size_t nChannels,
        uint32_t samplesPerSec,
        void* audioSamples,
        size_t& nSamplesOut,
        int64_t* elapsed_time_ms,
        int64_t* ntp_time_ms
    ) override {
        return _mixer.needMorePlayData(nSamples, nBytesPerSample, nChannels, samplesPerSec, audioSamples, nSamplesOut, elapsed_time_ms, ntp_time_ms);
    }

    virtual void PullRenderData(
        int bits_per_sample,
        int sample_rate,
        size_t number_of_channels,
        size_t number_of_frames,
        void* audio_data,
        int64_t* elapsed_time_ms,
        int64_t* ntp_time_ms
    ) override {
        _mixer.withLastTransport([&](webrtc::AudioTransport *transport) {
            transport->PullRenderData(
                bits_per_sample,
                sample_rate,
                number_of_channels,
                number_of_frames,
                audio_data,
                elapsed_time_ms,
                ntp_time_ms
            );
        });
    }
    
public:
    // Starts the real device. Returns true only when playout and recording are both running.
    //
    // Every step is checked and a failure is rolled back with Terminate(), so the next call
    // retries from a fresh AudioDeviceIOS instead of inheriting half-initialized state. The
    // previous version latched _isStarted before knowing the outcome, ignored the results of
    // StartPlayout/StartRecording and slept for up to 3 s on the worker thread: one failed
    // AudioOutputUnitStart left the whole call silent, with no retry and no log.
    virtual bool Start(std::string &failureDescription) {
        if (_isStarted) {
            return true;
        }
        auto instance = WrappedInstance();
        const auto fail = [&](const char *step, int32_t result) {
            failureDescription = std::string(step) + " failed with " + std::to_string(result);
            instance->StopPlayout();
            instance->StopRecording();
            instance->Terminate();
            return false;
        };
        
        int32_t result = instance->Init();
        if (result != 0) {
            return fail("Init", result);
        }
        // Init() may have created a fresh AudioDeviceBuffer, so re-register every attempt.
        instance->RegisterAudioCallback(this);
        
        if (!instance->Playing()) {
            result = instance->InitPlayout();
            if (result != 0) {
                return fail("InitPlayout", result);
            }
            result = instance->StartPlayout();
            if (result != 0) {
                return fail("StartPlayout", result);
            }
        }
        if (!instance->Recording()) {
            result = instance->InitRecording();
            if (result != 0) {
                return fail("InitRecording", result);
            }
            result = instance->StartRecording();
            if (result != 0) {
                return fail("StartRecording", result);
            }
        }
        
        _isStarted = true;
        RTC_LOG(LS_WARNING) << "SharedAudioDeviceModule: audio device started";
        return true;
    }
    
    bool isStarted() const {
        return _isStarted;
    }
    
    // The pre-2026-09-05 start, kept verbatim behind ios_killswitch_disable_call_audio_device_fixes:
    // latches _isStarted first, ignores the StartPlayout/StartRecording results and blocks the worker
    // thread for up to 3 s while InitPlayout keeps failing.
    virtual void StartLegacy() {
        if (!_isStarted) {
            _isStarted = true;
            WrappedInstance()->Init();
            
            WrappedInstance()->RegisterAudioCallback(this);
            
            if (!WrappedInstance()->Playing()) {
                WrappedInstance()->InitPlayout();
                for (int i = 0; i < 3; i++) {
                    if (!WrappedInstance()->PlayoutIsInitialized()) {
                        sleep(1);
                        WrappedInstance()->InitPlayout();
                    } else {
                        break;
                    }
                }
                if (!WrappedInstance()->PlayoutIsInitialized()) {
                    return;
                }
                WrappedInstance()->StartPlayout();
                WrappedInstance()->InitRecording();
                WrappedInstance()->StartRecording();
            }
        }
    }

    virtual void Stop() override {
    }
    
    virtual void setIsActive(bool isActive) override {
    }
    
    virtual void ActualStop() {
        RTC_LOG(LS_WARNING) << "SharedAudioDeviceModule: stopping the audio device (wasStarted=" << _isStarted << ")";
        _isStarted = false;
        WrappedInstance()->StopPlayout();
        WrappedInstance()->StopRecording();
        WrappedInstance()->Terminate();
    }
    
public:
    // Live captions in a group call: the raw microphone goes to this tap under its key 0 (the user's own speech). Set
    // by the group call that uses this device; the last one set wins, nullptr detaches. Any thread but the audio one.
    void setCaptionAudioTap(std::shared_ptr<tgcalls_captions::CaptionAudioTap> tap) {
        std::lock_guard<std::mutex> lock(_captionTapMutex);
        _captionTap = std::move(tap);
    }

    // The group call that set `tap` is going away: detached only if no later call set its own.
    void clearCaptionAudioTap(const tgcalls_captions::CaptionAudioTap *tap) {
        std::lock_guard<std::mutex> lock(_captionTapMutex);
        if (_captionTap.get() == tap) {
            _captionTap = nullptr;
        }
    }

private:
    // The capture thread: only tries the lock (a setter holding it costs this frame), writes, never allocates.
    void writeCaptionMicrophone(const void *audioSamples, size_t nSamples, size_t nBytesPerSample, size_t nChannels, uint32_t samplesPerSec) {
        std::unique_lock<std::mutex> lock(_captionTapMutex, std::try_to_lock);
        if (!lock.owns_lock() || !_captionTap || !audioSamples || nChannels == 0) {
            return;
        }
        // `nBytesPerSample` is a frame's size (`AudioDeviceBuffer` passes channels × 2): 16-bit samples only.
        if (nBytesPerSample != nChannels * 2) {
            return;
        }
        _captionTap->write(tgcalls_captions::CaptionAudioTap::kMicrophoneKey, (const int16_t *)audioSamples, nSamples, nChannels, samplesPerSec);
    }

    bool _isStarted = false;
    tgcalls_ios::SharedAudioDeviceMixer _mixer;
    std::mutex _captionTapMutex;
    std::shared_ptr<tgcalls_captions::CaptionAudioTap> _captionTap;
};

class WrappedChildAudioDeviceModule : public tgcalls::DefaultWrappedAudioDeviceModule {
public:
    WrappedChildAudioDeviceModule(webrtc::scoped_refptr<WrappedAudioDeviceModuleIOS> impl, bool isActive) :
    tgcalls::DefaultWrappedAudioDeviceModule(impl),
    _isActive(isActive) {
    }
    
    virtual ~WrappedChildAudioDeviceModule() {
        if (_audioCallback) {
            auto previousAudioCallback = _audioCallback;
            _audioCallback = nullptr;
            ((WrappedAudioDeviceModuleIOS *)WrappedInstance().get())->UpdateAudioCallback(previousAudioCallback, nullptr, false);
        }
    }
    
    virtual int32_t RegisterAudioCallback(webrtc::AudioTransport *audioCallback) override {
        auto previousAudioCallback = _audioCallback;
        _audioCallback = audioCallback;

        // Registered whether active or not: an inactive child joins the mix when setIsActive(true) arrives.
        ((WrappedAudioDeviceModuleIOS *)WrappedInstance().get())->UpdateAudioCallback(previousAudioCallback, audioCallback, _isActive);

        return 0;
    }
    
    void setIsActive(bool isActive) override {
        if (_isActive == isActive) {
            return;
        }
        _isActive = isActive;
        
        if (_audioCallback) {
            ((WrappedAudioDeviceModuleIOS *)WrappedInstance().get())->UpdateAudioCallbackIsActive(_audioCallback, isActive);
        }
    }
    
private:
    webrtc::AudioTransport *_audioCallback = nullptr;
    bool _isActive = false;
};

class SharedAudioDeviceModuleImpl: public tgcalls::SharedAudioDeviceModule {
public:
    // Consecutive failed attempts before giving up until the next start() request. Together with
    // the retry interval this covers the same ~3 s window the old blocking sleep loop covered.
    static constexpr int kMaxConsecutiveStartAttempts = 6;
    static constexpr int kStartRetryIntervalMs = 500;
    
    SharedAudioDeviceModuleImpl(bool disableAudioInput, bool enableSystemMute, bool legacyBehavior, std::function<void(bool started, std::string const &failure, int failedAttempts)> onStartResult) :
    _legacyBehavior(legacyBehavior),
    _onStartResult(std::move(onStartResult)) {
        RTC_DCHECK(tgcalls::StaticThreads::getThreads()->getWorkerThread()->IsCurrent());
        _safety = webrtc::PendingTaskSafetyFlag::Create();
        auto sourceDeviceModule = webrtc::make_ref_counted<webrtc::tgcalls_ios_adm::AudioDeviceModuleIOS>(false, disableAudioInput, enableSystemMute, disableAudioInput ? 2 : 1);
        _audioDeviceModule = webrtc::make_ref_counted<WrappedAudioDeviceModuleIOS>(sourceDeviceModule);
    }
    
    virtual ~SharedAudioDeviceModuleImpl() override {
        if (tgcalls::StaticThreads::getThreads()->getWorkerThread()->IsCurrent()) {
            _safety->SetNotAlive();
            _audioDeviceModule->ActualStop();
            _audioDeviceModule = nullptr;
        } else {
            tgcalls::StaticThreads::getThreads()->getWorkerThread()->BlockingCall([&]() {
                _safety->SetNotAlive();
                _audioDeviceModule->ActualStop();
                _audioDeviceModule = nullptr;
            });
        }
    }
    
public:
    virtual webrtc::scoped_refptr<tgcalls::WrappedAudioDeviceModule> audioDeviceModule() override {
        return _audioDeviceModule;
    }
    
    webrtc::scoped_refptr<tgcalls::WrappedAudioDeviceModule> makeChildAudioDeviceModule(bool isActive) override {
        return webrtc::make_ref_counted<WrappedChildAudioDeviceModule>(_audioDeviceModule, isActive);
    }
    
    virtual void start() override {
        RTC_DCHECK(tgcalls::StaticThreads::getThreads()->getWorkerThread()->IsCurrent());
        if (_legacyBehavior) {
            _audioDeviceModule->StartLegacy();
            return;
        }
        if (_isStopped || _isRetryScheduled) {
            // _isStopped is permanent: a device stopped once can never serve another call.
            RTC_LOG(LS_WARNING) << "SharedAudioDeviceModule: start ignored (stopped=" << _isStopped
                                << " retryScheduled=" << _isRetryScheduled << ")";
            return;
        }
        // A new activation re-arms an exhausted budget: this is the retry path for a device that
        // failed to come up while the audio session was in the wrong state.
        if (_failedStartAttempts >= kMaxConsecutiveStartAttempts) {
            _failedStartAttempts = 0;
        }
        attemptStart();
    }
    
    virtual void stop() override {
        RTC_DCHECK(tgcalls::StaticThreads::getThreads()->getWorkerThread()->IsCurrent());
        if (_isStopped) {
            return;
        }
        _isStopped = true;
        _safety->SetNotAlive();
        _audioDeviceModule->ActualStop();
    }
    
private:
    void attemptStart() {
        _isRetryScheduled = false;
        if (_isStopped || _audioDeviceModule->isStarted()) {
            return;
        }
        std::string failure;
        if (_audioDeviceModule->Start(failure)) {
            if (_onStartResult) {
                _onStartResult(true, std::string(), _failedStartAttempts);
            }
            _failedStartAttempts = 0;
            return;
        }
        _failedStartAttempts += 1;
        RTC_LOG(LS_ERROR) << "SharedAudioDeviceModule: start attempt " << _failedStartAttempts << " failed: " << failure;
        if (_onStartResult) {
            _onStartResult(false, failure, _failedStartAttempts);
        }
        if (_failedStartAttempts < kMaxConsecutiveStartAttempts) {
            _isRetryScheduled = true;
            tgcalls::StaticThreads::getThreads()->getWorkerThread()->PostDelayedTask(webrtc::SafeTask(_safety, [this]() {
                attemptStart();
            }), webrtc::TimeDelta::Millis(kStartRetryIntervalMs));
        }
    }
    
private:
    webrtc::scoped_refptr<WrappedAudioDeviceModuleIOS> _audioDeviceModule;
    bool _legacyBehavior = false;
    std::function<void(bool started, std::string const &failure, int failedAttempts)> _onStartResult;
    webrtc::scoped_refptr<webrtc::PendingTaskSafetyFlag> _safety;
    int _failedStartAttempts = 0;
    bool _isRetryScheduled = false;
    bool _isStopped = false;
};

static std::atomic<bool> sharedCallAudioDeviceLegacyBehavior{false};

@implementation SharedCallAudioDevice {
    std::shared_ptr<tgcalls::ThreadLocalObject<tgcalls::SharedAudioDeviceModule>> _audioDeviceModule;
    bool _legacyBehavior;
    bool _didReceiveAudioSessionState;
    bool _isAudioSessionActive;
    bool _isStopped;
}

+ (void)setLegacyBehaviorEnabled:(bool)enabled {
    sharedCallAudioDeviceLegacyBehavior.store(enabled);
    [RTCAudioSession setLegacyDeactivationEnabled:enabled];
}

+ (bool)legacyBehaviorEnabled {
    return sharedCallAudioDeviceLegacyBehavior.load();
}

+ (void)setReducesOtherAudioDucking:(bool)reduces {
    webrtc::tgcalls_ios_adm::SetReducesOtherAudioDucking(reduces);
}

- (instancetype _Nonnull)initWithDisableRecording:(bool)disableRecording enableSystemMute:(bool)enableSystemMute {
    self = [super init];
    if (self != nil) {
        _legacyBehavior = sharedCallAudioDeviceLegacyBehavior.load();
        bool legacyBehavior = _legacyBehavior;
        __weak SharedCallAudioDevice *weakSelf = self;
        std::function<void(bool, std::string const &, int)> onStartResult = [weakSelf](bool started, std::string const &failure, int failedAttempts) {
            __strong SharedCallAudioDevice *strongSelf = weakSelf;
            if (strongSelf == nil) {
                return;
            }
            void (^handler)(bool, NSString * _Nullable, int) = strongSelf.startResultHandler;
            if (handler) {
                handler(started, failure.empty() ? nil : [NSString stringWithUTF8String:failure.c_str()], failedAttempts);
            }
        };
        _audioDeviceModule.reset(new tgcalls::ThreadLocalObject<tgcalls::SharedAudioDeviceModule>(tgcalls::StaticThreads::getThreads()->getWorkerThread(), [disableRecording, enableSystemMute, legacyBehavior, onStartResult]() mutable {
            return std::static_pointer_cast<tgcalls::SharedAudioDeviceModule>(std::make_shared<SharedAudioDeviceModuleImpl>(disableRecording, enableSystemMute, legacyBehavior, onStartResult));
        }));
    }
    return self;
}

- (void)dealloc {
    if (!_legacyBehavior && _isAudioSessionActive && !_isStopped) {
        // Balance the activation this device reported; see setManualAudioSessionIsActive:.
        [[RTCAudioSession sharedInstance] audioSessionDidDeactivate:[AVAudioSession sharedInstance]];
    }
    _audioDeviceModule.reset();
}

- (void)setTone:(CallAudioTone * _Nullable)tone {
    _audioDeviceModule->perform([tone](tgcalls::SharedAudioDeviceModule *audioDeviceModule) {
        #ifdef WEBRTC_IOS
        WrappedAudioDeviceModuleIOS *deviceModule = (WrappedAudioDeviceModuleIOS *)audioDeviceModule->audioDeviceModule().get();
        webrtc::tgcalls_ios_adm::AudioDeviceModuleIOS *deviceModule_iOS = (webrtc::tgcalls_ios_adm::AudioDeviceModuleIOS *)deviceModule->WrappedInstance().get();
        deviceModule_iOS->setTone([tone asTone]);
        #endif
    });
}

- (std::shared_ptr<tgcalls::ThreadLocalObject<tgcalls::SharedAudioDeviceModule>>)getAudioDeviceModule {
    return _audioDeviceModule;
}

+ (void)setupAudioSession {
    RTCAudioSessionConfiguration *sharedConfiguration = [RTCAudioSessionConfiguration webRTCConfiguration];
    sharedConfiguration.mode = AVAudioSessionModeVoiceChat;
    sharedConfiguration.categoryOptions |= AVAudioSessionCategoryOptionMixWithOthers;
    sharedConfiguration.categoryOptions |= AVAudioSessionCategoryOptionAllowBluetoothA2DP;
    sharedConfiguration.outputNumberOfChannels = 1;
    [RTCAudioSessionConfiguration setWebRTCConfiguration:sharedConfiguration];
    
    [[RTCAudioSession sharedInstance] lockForConfiguration];
    [[RTCAudioSession sharedInstance] setConfiguration:sharedConfiguration active:false error:nil disableRecording:false];
    [[RTCAudioSession sharedInstance] unlockForConfiguration];
}

- (void)setManualAudioSessionIsActive:(bool)isAudioSessionActive {
    if (_isStopped) {
        return;
    }
    if (_legacyBehavior) {
        // Pre-2026-09-05 behaviour, kept verbatim behind the killswitch.
        if (isAudioSessionActive) {
            [[RTCAudioSession sharedInstance] audioSessionDidActivate:[AVAudioSession sharedInstance]];
        } else {
            [[RTCAudioSession sharedInstance] audioSessionDidDeactivate:[AVAudioSession sharedInstance]];
        }
        [RTCAudioSession sharedInstance].isAudioEnabled = isAudioSessionActive;
        
        if (isAudioSessionActive) {
            _audioDeviceModule->perform([](tgcalls::SharedAudioDeviceModule *audioDeviceModule) {
                audioDeviceModule->start();
            });
        }
        return;
    }
    // Forward only transitions to RTCAudioSession. The signal feeding this re-emits the same value
    // several times per call, and every unconditional audioSessionDidDeactivate decremented the
    // shared activation count without a matching activation (the count went negative within the
    // first call and drifted further with each one). The start request below is deliberately not
    // deduplicated: it is idempotent once the device runs and re-arms a failed start otherwise.
    bool wasActive = _didReceiveAudioSessionState && _isAudioSessionActive;
    bool isTransition = !_didReceiveAudioSessionState || _isAudioSessionActive != isAudioSessionActive;
    _didReceiveAudioSessionState = true;
    _isAudioSessionActive = isAudioSessionActive;
    
    if (isTransition) {
        RTC_LOG(LS_WARNING) << "SharedCallAudioDevice: audio session active -> " << isAudioSessionActive;
        if (isAudioSessionActive) {
            [[RTCAudioSession sharedInstance] audioSessionDidActivate:[AVAudioSession sharedInstance]];
        } else if (wasActive) {
            [[RTCAudioSession sharedInstance] audioSessionDidDeactivate:[AVAudioSession sharedInstance]];
        }
    }
    [RTCAudioSession sharedInstance].isAudioEnabled = isAudioSessionActive;
    
    if (isAudioSessionActive) {
        _audioDeviceModule->perform([](tgcalls::SharedAudioDeviceModule *audioDeviceModule) {
            audioDeviceModule->start();
        });
    }
}

- (void)stop {
    if (_isStopped) {
        return;
    }
    _isStopped = true;
    if (!_legacyBehavior && _isAudioSessionActive) {
        // Balance the activation this device reported. isAudioEnabled is left alone: it is
        // process-wide and now belongs to the device that replaces this one.
        [[RTCAudioSession sharedInstance] audioSessionDidDeactivate:[AVAudioSession sharedInstance]];
    }
    _audioDeviceModule->perform([](tgcalls::SharedAudioDeviceModule *audioDeviceModule) {
        audioDeviceModule->stop();
    });
}

@end

@implementation OngoingCallConnectionDescriptionWebrtc

- (instancetype _Nonnull)initWithReflectorId:(uint8_t)reflectorId hasStun:(bool)hasStun hasTurn:(bool)hasTurn hasTcp:(bool)hasTcp ip:(NSString * _Nonnull)ip port:(int32_t)port username:(NSString * _Nonnull)username password:(NSString * _Nonnull)password {
    self = [super init];
    if (self != nil) {
        _reflectorId = reflectorId;
        _hasStun = hasStun;
        _hasTurn = hasTurn;
        _hasTcp = hasTcp;
        _ip = ip;
        _port = port;
        _username = username;
        _password = password;
    }
    return self;
}

@end

@interface OngoingCallThreadLocalContextVideoCapturer () {
    std::shared_ptr<tgcalls::VideoCaptureInterface> _interface;
}

@end

@protocol OngoingCallThreadLocalContextWebrtcVideoViewImpl <NSObject>

@property (nonatomic, readwrite) OngoingCallVideoOrientationWebrtc orientation;
@property (nonatomic, readonly) CGFloat aspect;

@end

@interface VideoMetalView (VideoViewImpl) <OngoingCallThreadLocalContextWebrtcVideoView, OngoingCallThreadLocalContextWebrtcVideoViewImpl>

@property (nonatomic, readwrite) OngoingCallVideoOrientationWebrtc orientation;
@property (nonatomic, readonly) CGFloat aspect;

@end

@implementation VideoMetalView (VideoViewImpl)

- (OngoingCallVideoOrientationWebrtc)orientation {
    return (OngoingCallVideoOrientationWebrtc)self.internalOrientation;
}

- (CGFloat)aspect {
    return self.internalAspect;
}

- (void)setOrientation:(OngoingCallVideoOrientationWebrtc)orientation {
    [self setInternalOrientation:(int)orientation];
}

- (void)setOnOrientationUpdated:(void (^ _Nullable)(OngoingCallVideoOrientationWebrtc, CGFloat))onOrientationUpdated {
    if (onOrientationUpdated) {
        [self internalSetOnOrientationUpdated:^(int value, CGFloat aspect) {
            onOrientationUpdated((OngoingCallVideoOrientationWebrtc)value, aspect);
        }];
    } else {
        [self internalSetOnOrientationUpdated:nil];
    }
}

- (void)setOnIsMirroredUpdated:(void (^ _Nullable)(bool))onIsMirroredUpdated {
    if (onIsMirroredUpdated) {
        [self internalSetOnIsMirroredUpdated:^(bool value) {
            onIsMirroredUpdated(value);
        }];
    } else {
        [self internalSetOnIsMirroredUpdated:nil];
    }
}

- (void)updateIsEnabled:(bool)isEnabled {
    [self setEnabled:isEnabled];
}

@end

@interface VideoSampleBufferView (VideoViewImpl) <OngoingCallThreadLocalContextWebrtcVideoView, OngoingCallThreadLocalContextWebrtcVideoViewImpl>

@property (nonatomic, readwrite) OngoingCallVideoOrientationWebrtc orientation;
@property (nonatomic, readonly) CGFloat aspect;

@end

@implementation VideoSampleBufferView (VideoViewImpl)

- (OngoingCallVideoOrientationWebrtc)orientation {
    return (OngoingCallVideoOrientationWebrtc)self.internalOrientation;
}

- (CGFloat)aspect {
    return self.internalAspect;
}

- (void)setOrientation:(OngoingCallVideoOrientationWebrtc)orientation {
    [self setInternalOrientation:(int)orientation];
}

- (void)setOnOrientationUpdated:(void (^ _Nullable)(OngoingCallVideoOrientationWebrtc, CGFloat))onOrientationUpdated {
    if (onOrientationUpdated) {
        [self internalSetOnOrientationUpdated:^(int value, CGFloat aspect) {
            onOrientationUpdated((OngoingCallVideoOrientationWebrtc)value, aspect);
        }];
    } else {
        [self internalSetOnOrientationUpdated:nil];
    }
}

- (void)setOnIsMirroredUpdated:(void (^ _Nullable)(bool))onIsMirroredUpdated {
    if (onIsMirroredUpdated) {
        [self internalSetOnIsMirroredUpdated:^(bool value) {
            onIsMirroredUpdated(value);
        }];
    } else {
        [self internalSetOnIsMirroredUpdated:nil];
    }
}

- (void)updateIsEnabled:(bool)isEnabled {
    [self setEnabled:isEnabled];
}

@end

@interface GroupCallDisposable () {
    dispatch_block_t _block;
}

@end

@implementation GroupCallDisposable

- (instancetype)initWithBlock:(dispatch_block_t _Nonnull)block {
    self = [super init];
    if (self != nil) {
        _block = [block copy];
    }
    return self;
}

- (void)dispose {
    if (_block) {
        _block();
    }
}

@end

@implementation CallVideoFrameNativePixelBuffer

- (instancetype)initWithPixelBuffer:(CVPixelBufferRef)pixelBuffer {
    self = [super init];
    if (self != nil) {
        assert(pixelBuffer != nil);

        _pixelBuffer = CVPixelBufferRetain(pixelBuffer);
    }
    return self;
}

- (void)dealloc {
    CVPixelBufferRelease(_pixelBuffer);
}

@end

@implementation CallVideoFrameNV12Buffer

- (instancetype)initWithBuffer:(webrtc::scoped_refptr<webrtc::NV12BufferInterface>)nv12Buffer {
    self = [super init];
    if (self != nil) {
        _width = nv12Buffer->width();
        _height = nv12Buffer->height();

        _strideY = nv12Buffer->StrideY();
        _strideUV = nv12Buffer->StrideUV();

        _y = [[NSData alloc] initWithBytesNoCopy:(void *)nv12Buffer->DataY() length:nv12Buffer->StrideY() * _height deallocator:^(__unused void * _Nonnull bytes, __unused NSUInteger length) {
            nv12Buffer.get();
        }];

        _uv = [[NSData alloc] initWithBytesNoCopy:(void *)nv12Buffer->DataUV() length:nv12Buffer->StrideUV() * _height deallocator:^(__unused void * _Nonnull bytes, __unused NSUInteger length) {
            nv12Buffer.get();
        }];
    }
    return self;
}

@end

@implementation CallVideoFrameI420Buffer

- (instancetype)initWithBuffer:(webrtc::scoped_refptr<webrtc::I420BufferInterface>)i420Buffer {
    self = [super init];
    if (self != nil) {
        _width = i420Buffer->width();
        _height = i420Buffer->height();

        _strideY = i420Buffer->StrideY();
        _strideU = i420Buffer->StrideU();
        _strideV = i420Buffer->StrideV();

        _y = [[NSData alloc] initWithBytesNoCopy:(void *)i420Buffer->DataY() length:i420Buffer->StrideY() * _height deallocator:^(__unused void * _Nonnull bytes, __unused NSUInteger length) {
            i420Buffer.get();
        }];

        _u = [[NSData alloc] initWithBytesNoCopy:(void *)i420Buffer->DataU() length:i420Buffer->StrideU() * _height deallocator:^(__unused void * _Nonnull bytes, __unused NSUInteger length) {
            i420Buffer.get();
        }];

        _v = [[NSData alloc] initWithBytesNoCopy:(void *)i420Buffer->DataV() length:i420Buffer->StrideV() * _height deallocator:^(__unused void * _Nonnull bytes, __unused NSUInteger length) {
            i420Buffer.get();
        }];
    }
    return self;
}

@end

@interface CallVideoFrameData () {
}

@end

@implementation CallVideoFrameData

- (instancetype)initWithBuffer:(id<CallVideoFrameBuffer>)buffer frame:(webrtc::VideoFrame const &)frame mirrorHorizontally:(bool)mirrorHorizontally mirrorVertically:(bool)mirrorVertically hasDeviceRelativeVideoRotation:(bool)hasDeviceRelativeVideoRotation deviceRelativeVideoRotation:(OngoingCallVideoOrientationWebrtc)deviceRelativeVideoRotation {
    self = [super init];
    if (self != nil) {
        _buffer = buffer;

        _width = frame.width();
        _height = frame.height();

        switch (frame.rotation()) {
            case webrtc::kVideoRotation_0: {
                _orientation = OngoingCallVideoOrientation0;
                break;
            }
            case webrtc::kVideoRotation_90: {
                _orientation = OngoingCallVideoOrientation90;
                break;
            }
            case webrtc::kVideoRotation_180: {
                _orientation = OngoingCallVideoOrientation180;
                break;
            }
            case webrtc::kVideoRotation_270: {
                _orientation = OngoingCallVideoOrientation270;
                break;
            }
            default: {
                _orientation = OngoingCallVideoOrientation0;
                break;
            }
        }
        
        _hasDeviceRelativeOrientation = hasDeviceRelativeVideoRotation;
        _deviceRelativeOrientation = deviceRelativeVideoRotation;

        _mirrorHorizontally = mirrorHorizontally;
        _mirrorVertically = mirrorVertically;

        _rtpTimestamp = frame.rtp_timestamp();
    }
    return self;
}

@end

namespace {

class GroupCallVideoSinkAdapter : public webrtc::VideoSinkInterface<webrtc::VideoFrame> {
public:
    GroupCallVideoSinkAdapter(void (^frameReceived)(webrtc::VideoFrame const &)) {
        _frameReceived = [frameReceived copy];
    }

    void OnFrame(const webrtc::VideoFrame& nativeVideoFrame) override {
        @autoreleasepool {
            if (_frameReceived) {
                _frameReceived(nativeVideoFrame);
            }
        }
    }

private:
    void (^_frameReceived)(webrtc::VideoFrame const &);
};

class DirectConnectionChannelImpl : public tgcalls::DirectConnectionChannel {
public:
    DirectConnectionChannelImpl(id<OngoingCallDirectConnection> _Nonnull impl) {
        _impl = impl;
    }
    
    virtual ~DirectConnectionChannelImpl() {
    }
    
    virtual std::vector<uint8_t> addOnIncomingPacket(std::function<void(std::shared_ptr<std::vector<uint8_t>>)> &&handler) override {
        __block auto localHandler = std::move(handler);
        
        NSData *token = [_impl addOnIncomingPacket:^(NSData * _Nonnull data) {
            std::shared_ptr<std::vector<uint8_t>> mappedData = std::make_shared<std::vector<uint8_t>>((uint8_t const *)data.bytes, (uint8_t const *)data.bytes + data.length);
            localHandler(mappedData);
        }];
        return std::vector<uint8_t>((uint8_t * const)token.bytes, (uint8_t * const)token.bytes + token.length);
    }
    
    virtual void removeOnIncomingPacket(std::vector<uint8_t> &token) override {
        [_impl removeOnIncomingPacket:[[NSData alloc] initWithBytes:token.data() length:token.size()]];
    }
    
    virtual void sendPacket(std::unique_ptr<std::vector<uint8_t>> &&packet) override {
        [_impl sendPacket:[[NSData alloc] initWithBytes:packet->data() length:packet->size()]];
    }
    
private:
    id<OngoingCallDirectConnection> _impl;
};

}

@interface GroupCallVideoSink : NSObject {
    std::shared_ptr<GroupCallVideoSinkAdapter> _adapter;
}

@end

@implementation GroupCallVideoSink

- (instancetype)initWithSink:(void (^_Nonnull)(CallVideoFrameData * _Nonnull))sink {
    self = [super init];
    if (self != nil) {
        void (^storedSink)(CallVideoFrameData * _Nonnull) = [sink copy];

        _adapter.reset(new GroupCallVideoSinkAdapter(^(webrtc::VideoFrame const &videoFrame) {
            id<CallVideoFrameBuffer> mappedBuffer = nil;

            bool mirrorHorizontally = false;
            bool mirrorVertically = false;
            
            bool hasDeviceRelativeVideoRotation = false;
            OngoingCallVideoOrientationWebrtc deviceRelativeVideoRotation = OngoingCallVideoOrientation0;

            if (videoFrame.video_frame_buffer()->type() == webrtc::VideoFrameBuffer::Type::kNative) {
                id<RTC_OBJC_TYPE(RTCVideoFrameBuffer)> nativeBuffer = static_cast<webrtc::ObjCFrameBuffer *>(videoFrame.video_frame_buffer().get())->wrapped_frame_buffer();
                if ([nativeBuffer isKindOfClass:[RTC_OBJC_TYPE(RTCCVPixelBuffer) class]]) {
                    RTCCVPixelBuffer *pixelBuffer = (RTCCVPixelBuffer *)nativeBuffer;
                    mappedBuffer = [[CallVideoFrameNativePixelBuffer alloc] initWithPixelBuffer:pixelBuffer.pixelBuffer];
                }
                if ([nativeBuffer isKindOfClass:[TGRTCCVPixelBuffer class]]) {
                    TGRTCCVPixelBuffer *tgNativeBuffer = (TGRTCCVPixelBuffer *)nativeBuffer;
                    if (tgNativeBuffer.shouldBeMirrored) {
                        switch (videoFrame.rotation()) {
                            case webrtc::kVideoRotation_0:
                            case webrtc::kVideoRotation_180:
                                mirrorHorizontally = true;
                                break;
                            case webrtc::kVideoRotation_90:
                            case webrtc::kVideoRotation_270:
                                mirrorVertically = true;
                                break;
                            default:
                                break;
                        }
                    }
                    if (tgNativeBuffer.deviceRelativeVideoRotation != -1) {
                        hasDeviceRelativeVideoRotation = true;
                        switch (tgNativeBuffer.deviceRelativeVideoRotation) {
                            case webrtc::kVideoRotation_0:
                                deviceRelativeVideoRotation = OngoingCallVideoOrientation0;
                                break;
                            case webrtc::kVideoRotation_90:
                                deviceRelativeVideoRotation = OngoingCallVideoOrientation90;
                                break;
                            case webrtc::kVideoRotation_180:
                                deviceRelativeVideoRotation = OngoingCallVideoOrientation180;
                                break;
                            case webrtc::kVideoRotation_270:
                                deviceRelativeVideoRotation = OngoingCallVideoOrientation270;
                                break;
                            default:
                                deviceRelativeVideoRotation = OngoingCallVideoOrientation0;
                                break;
                        }
                    }
                }
            } else if (videoFrame.video_frame_buffer()->type() == webrtc::VideoFrameBuffer::Type::kNV12) {
                webrtc::scoped_refptr<webrtc::NV12BufferInterface> nv12Buffer(static_cast<webrtc::NV12BufferInterface *>(videoFrame.video_frame_buffer().get()));
                mappedBuffer = [[CallVideoFrameNV12Buffer alloc] initWithBuffer:nv12Buffer];
            } else if (videoFrame.video_frame_buffer()->type() == webrtc::VideoFrameBuffer::Type::kI420) {
                webrtc::scoped_refptr<webrtc::I420BufferInterface> i420Buffer(static_cast<webrtc::I420BufferInterface *>(videoFrame.video_frame_buffer().get()));
                mappedBuffer = [[CallVideoFrameI420Buffer alloc] initWithBuffer:i420Buffer];
            }

            if (storedSink && mappedBuffer) {
                storedSink([[CallVideoFrameData alloc] initWithBuffer:mappedBuffer frame:videoFrame mirrorHorizontally:mirrorHorizontally mirrorVertically:mirrorVertically hasDeviceRelativeVideoRotation:hasDeviceRelativeVideoRotation deviceRelativeVideoRotation:deviceRelativeVideoRotation]);
            }
        }));
    }
    return self;
}

- (std::shared_ptr<webrtc::VideoSinkInterface<webrtc::VideoFrame>>)sink {
    return _adapter;
}

@end

@interface OngoingCallThreadLocalContextVideoCapturer () {
    bool _keepLandscape;
    std::shared_ptr<std::vector<uint8_t>> _croppingBuffer;

    int _nextSinkId;
    NSMutableDictionary<NSNumber *, GroupCallVideoSink *> *_sinks;
}

@end

@implementation OngoingCallThreadLocalContextVideoCapturer

- (instancetype _Nonnull)initWithInterface:(std::shared_ptr<tgcalls::VideoCaptureInterface>)interface {
    self = [super init];
    if (self != nil) {
        _interface = interface;
        _croppingBuffer = std::make_shared<std::vector<uint8_t>>();
        _sinks = [[NSMutableDictionary alloc] init];
    }
    return self;
}

- (instancetype _Nonnull)initWithDeviceId:(NSString * _Nonnull)deviceId keepLandscape:(bool)keepLandscape {
    self = [super init];
    if (self != nil) {
        _keepLandscape = keepLandscape;
        
        std::string resolvedId = deviceId.UTF8String;
        if (keepLandscape) {
            resolvedId += std::string(":landscape");
        }
        _interface = tgcalls::VideoCaptureInterface::Create(tgcalls::StaticThreads::getThreads(), resolvedId);
        _sinks = [[NSMutableDictionary alloc] init];
    }
    return self;
}

#if TARGET_OS_IOS

tgcalls::VideoCaptureInterfaceObject *GetVideoCaptureAssumingSameThread(tgcalls::VideoCaptureInterface *videoCapture) {
    return videoCapture
        ? static_cast<tgcalls::VideoCaptureInterfaceImpl*>(videoCapture)->object()->getSyncAssumingSameThread()
        : nullptr;
}

+ (instancetype _Nonnull)capturerWithExternalSampleBufferProvider {
    std::shared_ptr<tgcalls::VideoCaptureInterface> interface = tgcalls::VideoCaptureInterface::Create(tgcalls::StaticThreads::getThreads(), ":ios_custom", true);
    return [[OngoingCallThreadLocalContextVideoCapturer alloc] initWithInterface:interface];
}
#endif

- (void)dealloc {
}

#if TARGET_OS_IOS
- (void)submitSampleBuffer:(CMSampleBufferRef _Nonnull)sampleBuffer rotation:(OngoingCallVideoOrientationWebrtc)rotation completion:(void (^_Nonnull)())completion {
    if (!sampleBuffer) {
        if (completion) {
            completion();
        }
        return;
    }
    
    RTCVideoRotation videoRotation = RTCVideoRotation_0;
    switch (rotation) {
    case OngoingCallVideoOrientation0:
        videoRotation = RTCVideoRotation_0;
        break;
    case OngoingCallVideoOrientation90:
        videoRotation = RTCVideoRotation_90;
        break;
    case OngoingCallVideoOrientation180:
        videoRotation = RTCVideoRotation_180;
        break;
    case OngoingCallVideoOrientation270:
        videoRotation = RTCVideoRotation_270;
        break;
    }

    // `completion` runs once the frame has been converted; holding the next frame back until then is the
    // caller's choice (the in-app screen capture does).
    void (^capturedCompletion)() = [completion copy];

    tgcalls::StaticThreads::getThreads()->getMediaThread()->PostTask([interface = _interface, sampleBuffer = CFRetain(sampleBuffer), croppingBuffer = _croppingBuffer, videoRotation = videoRotation, capturedCompletion]() {
        auto capture = GetVideoCaptureAssumingSameThread(interface.get());
        auto source = capture->source();
        if (source) {
            CVImageBufferRef pixelBuffer = CMSampleBufferGetImageBuffer((CMSampleBufferRef)sampleBuffer);
            
            [CustomExternalCapturer passPixelBuffer:pixelBuffer sampleBufferReference:(CMSampleBufferRef)sampleBuffer rotation:videoRotation toSource:source croppingBuffer:*croppingBuffer];
        }
        CFRelease(sampleBuffer);

        if (capturedCompletion) {
            capturedCompletion();
        }
    });
}

#endif

- (GroupCallDisposable * _Nonnull)addVideoOutput:(void (^_Nonnull)(CallVideoFrameData * _Nonnull))sink {
    int sinkId = _nextSinkId;
    _nextSinkId += 1;

    GroupCallVideoSink *storedSink = [[GroupCallVideoSink alloc] initWithSink:sink];
    _sinks[@(sinkId)] = storedSink;

    auto sinkReference = [storedSink sink];

    tgcalls::StaticThreads::getThreads()->getMediaThread()->PostTask([interface = _interface, sinkReference]() {
        interface->setOutput(sinkReference);
    });

    __weak OngoingCallThreadLocalContextVideoCapturer *weakSelf = self;
    return [[GroupCallDisposable alloc] initWithBlock:^{
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong OngoingCallThreadLocalContextVideoCapturer *strongSelf = weakSelf;
            if (!strongSelf) {
                return;
            }

            [strongSelf->_sinks removeObjectForKey:@(sinkId)];
        });
    }];
}

- (void)switchVideoInput:(NSString * _Nonnull)deviceId {
    std::string resolvedId = deviceId.UTF8String;
    if (_keepLandscape) {
        resolvedId += std::string(":landscape");
    }
    _interface->switchToDevice(resolvedId, false);
}

- (void)setIsVideoEnabled:(bool)isVideoEnabled {
    _interface->setState(isVideoEnabled ? tgcalls::VideoState::Active : tgcalls::VideoState::Paused);
}

- (std::shared_ptr<tgcalls::VideoCaptureInterface>)getInterface {
    return _interface;
}

-(void)setOnFatalError:(dispatch_block_t _Nullable)onError {
#if TARGET_OS_IOS
#else
    _interface->setOnFatalError(onError);
#endif
}

-(void)setOnPause:(void (^)(bool))onPause {
#if TARGET_OS_IOS
#else
    _interface->setOnPause(onPause);
#endif
}

- (void)setOnIsActiveUpdated:(void (^)(bool))onIsActiveUpdated {
    _interface->setOnIsActiveUpdated([onIsActiveUpdated](bool isActive) {
        if (onIsActiveUpdated) {
            onIsActiveUpdated(isActive);
        }
    });
}

- (void)makeOutgoingVideoView:(bool)requestClone completion:(void (^_Nonnull)(UIView<OngoingCallThreadLocalContextWebrtcVideoView> * _Nullable, UIView<OngoingCallThreadLocalContextWebrtcVideoView> * _Nullable))completion {
    __weak OngoingCallThreadLocalContextVideoCapturer *weakSelf = self;

    void (^makeDefault)() = ^{
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong OngoingCallThreadLocalContextVideoCapturer *strongSelf = weakSelf;
            if (!strongSelf) {
                return;
            }
            std::shared_ptr<tgcalls::VideoCaptureInterface> interface = strongSelf->_interface;

            VideoMetalView *remoteRenderer = [[VideoMetalView alloc] initWithFrame:CGRectZero];
            remoteRenderer.videoContentMode = UIViewContentModeScaleAspectFill;

            VideoMetalView *cloneRenderer = nil;
            if (requestClone) {
                cloneRenderer = [[VideoMetalView alloc] initWithFrame:CGRectZero];
#ifdef WEBRTC_IOS
                cloneRenderer.videoContentMode = UIViewContentModeScaleToFill;
                [remoteRenderer setClone:cloneRenderer];
#else
                cloneRenderer.videoContentMode = kCAGravityResizeAspectFill;
#endif
            }

            std::shared_ptr<webrtc::VideoSinkInterface<webrtc::VideoFrame>> sink = [remoteRenderer getSink];

            interface->setOutput(sink);

            completion(remoteRenderer, cloneRenderer);
        });
    };

    makeDefault();
}

@end

@interface OngoingCallThreadLocalContextWebrtcTerminationResult : NSObject

@property (nonatomic, readonly) tgcalls::FinalState finalState;

@end

@implementation OngoingCallThreadLocalContextWebrtcTerminationResult

- (instancetype)initWithFinalState:(tgcalls::FinalState)finalState {
    self = [super init];
    if (self != nil) {
        _finalState = finalState;
    }
    return self;
}

@end

@interface OngoingCallThreadLocalContextWebrtc () {
    NSString *_version;
    id<OngoingCallThreadLocalContextQueueWebrtc> _queue;
    int32_t _contextId;
    
    bool _useManualAudioSessionControl;
    SharedCallAudioDevice *_audioDevice;
    
    int _nextSinkId;
    NSMutableDictionary<NSNumber *, GroupCallVideoSink *> *_sinks;
    
    webrtc::scoped_refptr<webrtc::tgcalls_ios_adm::AudioDeviceModuleIOS> _currentAudioDeviceModule;
    webrtc::Thread *_currentAudioDeviceModuleThread;
    
    OngoingCallNetworkTypeWebrtc _networkType;
    NSTimeInterval _callReceiveTimeout;
    NSTimeInterval _callRingTimeout;
    NSTimeInterval _callConnectTimeout;
    NSTimeInterval _callPacketTimeout;
    
    std::unique_ptr<tgcalls::Instance> _tgVoip;
    bool _didStop;
    
    OngoingCallStateWebrtc _pendingState;
    OngoingCallStateWebrtc _state;
    bool _didPushStateOnce;
    GroupCallDisposable *_pushStateDisposable;
    GroupCallDisposable *_noEngineFailureDisposable;
    
    OngoingCallVideoStateWebrtc _videoState;
    bool _connectedOnce;
    OngoingCallRemoteBatteryLevelWebrtc _remoteBatteryLevel;
    OngoingCallRemoteVideoStateWebrtc _remoteVideoState;
    OngoingCallRemoteAudioStateWebrtc _remoteAudioState;
    OngoingCallVideoOrientationWebrtc _remoteVideoOrientation;
    __weak UIView<OngoingCallThreadLocalContextWebrtcVideoViewImpl> *_currentRemoteVideoRenderer;
    OngoingCallThreadLocalContextVideoCapturer *_videoCapturer;
    
    int32_t _signalBars;
    NSData *_lastDerivedState;
    
    void (^_sendSignalingData)(NSData *);
    
    float _remotePreferredAspectRatio;
}

- (void)controllerStateChanged:(tgcalls::State)state;
- (void)signalBarsChanged:(int32_t)signalBars;

@end

@implementation VoipProxyServerWebrtc

- (instancetype _Nonnull)initWithHost:(NSString * _Nonnull)host port:(int32_t)port username:(NSString * _Nullable)username password:(NSString * _Nullable)password {
    self = [super init];
    if (self != nil) {
        _host = host;
        _port = port;
        _username = username;
        _password = password;
    }
    return self;
}

@end

static tgcalls::NetworkType callControllerNetworkTypeForType(OngoingCallNetworkTypeWebrtc type) {
    switch (type) {
        case OngoingCallNetworkTypeWifi:
            return tgcalls::NetworkType::WiFi;
        case OngoingCallNetworkTypeCellularGprs:
            return tgcalls::NetworkType::Gprs;
        case OngoingCallNetworkTypeCellular3g:
            return tgcalls::NetworkType::ThirdGeneration;
        case OngoingCallNetworkTypeCellularLte:
            return tgcalls::NetworkType::Lte;
        default:
            return tgcalls::NetworkType::ThirdGeneration;
    }
}

static tgcalls::DataSaving callControllerDataSavingForType(OngoingCallDataSavingWebrtc type) {
    switch (type) {
        case OngoingCallDataSavingNever:
            return tgcalls::DataSaving::Never;
        case OngoingCallDataSavingCellular:
            return tgcalls::DataSaving::Mobile;
        case OngoingCallDataSavingAlways:
            return tgcalls::DataSaving::Always;
        default:
            return tgcalls::DataSaving::Never;
    }
}

#ifndef NDEBUG
namespace {

// Debug builds only: the calls' WebRTC log, mirrored to stdout, for a developer tool that launched the app
// with TG_LOG_TO_CONSOLE=1 and reads its stdout (`xcrun devicectl device process launch --console`). The
// call log files themselves are in the app group container, which device tools cannot read.
class ConsoleCallLogSink : public webrtc::LogSink {
public:
    void OnLogMessage(const std::string &message) override {
        fputs(message.c_str(), stdout);
        fflush(stdout);
    }
};

}
#endif

static void installConsoleCallLogSinkIfRequested() {
#ifndef NDEBUG
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        const char *value = getenv("TG_LOG_TO_CONSOLE");
        if (value != NULL && strcmp(value, "1") == 0) {
            static ConsoleCallLogSink *sink = new ConsoleCallLogSink();
            webrtc::LogMessage::AddLogToStream(sink, webrtc::LS_INFO);
        }
    });
#endif
}

@implementation OngoingCallThreadLocalContextWebrtc

static void (*InternalVoipLoggingFunction)(NSString *) = NULL;

+ (void)logMessage:(NSString * _Nonnull)string {
    RTC_LOG(LS_INFO) << std::string(string.UTF8String);
}

+ (void)setupLoggingFunction:(void (*)(NSString *))loggingFunction {
    installConsoleCallLogSinkIfRequested();
    InternalVoipLoggingFunction = loggingFunction;
    tgcalls::SetLoggingFunction([](std::string const &string) {
        if (InternalVoipLoggingFunction) {
            InternalVoipLoggingFunction([[NSString alloc] initWithUTF8String:string.c_str()]);
        }
    });
}

+ (void)applyServerConfig:(NSString *)string {
}

+ (void)setupSharedAudioSessionConfiguration {
    RTCAudioSessionConfiguration *sharedConfiguration = [RTCAudioSessionConfiguration webRTCConfiguration];
    sharedConfiguration.mode = AVAudioSessionModeVoiceChat;
    sharedConfiguration.categoryOptions |= AVAudioSessionCategoryOptionMixWithOthers;
    sharedConfiguration.categoryOptions |= AVAudioSessionCategoryOptionAllowBluetoothA2DP;
    sharedConfiguration.outputNumberOfChannels = 1;
    [RTCAudioSessionConfiguration setWebRTCConfiguration:sharedConfiguration];
}

+ (void)setupAudioSession {
    [self setupSharedAudioSessionConfiguration];
    
    RTCAudioSessionConfiguration *sharedConfiguration = [RTCAudioSessionConfiguration webRTCConfiguration];
    [[RTCAudioSession sharedInstance] lockForConfiguration];
    [[RTCAudioSession sharedInstance] setConfiguration:sharedConfiguration active:false error:nil disableRecording:false];
    [[RTCAudioSession sharedInstance] unlockForConfiguration];
}

+ (int32_t)maxLayer {
    return 92;
}

+ (void)ensureRegisteredImplementations {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        tgcalls::Register<tgcalls::InstanceV2Impl>();
        tgcalls::Register<tgcalls::InstanceV2ReferenceImpl>();
        tgcalls::Register<tgcalls::InstanceV2CompatImpl>();
        // 18.0.0 (native core) / 19.0.0 (embedded wasm core). Advertised
        // unconditionally: the server reconciles both endpoints' lists and
        // returns one version, so no client-side gating is needed.
        tgcalls::Register<tgcalls::InstanceV2PumpImpl>();
    });
}

+ (NSArray<NSString *> * _Nonnull)versionsWithIncludeReference:(bool)includeReference {
    [self ensureRegisteredImplementations];
    
    NSMutableArray<NSString *> *list = [[NSMutableArray alloc] init];
    
    for (const auto &version : tgcalls::Meta::Versions()) {
        [list addObject:[NSString stringWithUTF8String:version.c_str()]];
    }
    
    [list sortUsingComparator:^NSComparisonResult(NSString * _Nonnull lhs, NSString * _Nonnull rhs) {
        return [lhs compare:rhs];
    }];
    
    return list;
}

- (instancetype _Nonnull)initWithVersion:(NSString * _Nonnull)version
                        customParameters:(NSString * _Nullable)customParameters
                          opusDnnWeights:(NSData * _Nullable)opusDnnWeights
                                   queue:(id<OngoingCallThreadLocalContextQueueWebrtc> _Nonnull)queue
                                   proxy:(VoipProxyServerWebrtc * _Nullable)proxy
                             networkType:(OngoingCallNetworkTypeWebrtc)networkType dataSaving:(OngoingCallDataSavingWebrtc)dataSaving
                            derivedState:(NSData * _Nonnull)derivedState
                                     key:(NSData * _Nonnull)key
                              isOutgoing:(bool)isOutgoing
                             connections:(NSArray<OngoingCallConnectionDescriptionWebrtc *> * _Nonnull)connections maxLayer:(int32_t)maxLayer
                                allowP2P:(BOOL)allowP2P
                                allowTCP:(BOOL)allowTCP
                       enableStunMarking:(BOOL)enableStunMarking
                                 logPath:(NSString * _Nonnull)logPath
                            statsLogPath:(NSString * _Nonnull)statsLogPath
                       sendSignalingData:(void (^ _Nonnull)(NSData * _Nonnull))sendSignalingData videoCapturer:(OngoingCallThreadLocalContextVideoCapturer * _Nullable)videoCapturer
                     preferredVideoCodec:(NSString * _Nullable)preferredVideoCodec
                      audioInputDeviceId:(NSString * _Nonnull)audioInputDeviceId
                             audioDevice:(SharedCallAudioDevice * _Nullable)audioDevice
                        directConnection:(id<OngoingCallDirectConnection> _Nullable)directConnection {
    self = [super init];
    if (self != nil) {
        _version = version;
        _queue = queue;
        assert([queue isCurrent]);
        
        _audioDevice = audioDevice;
        
        _sinks = [[NSMutableDictionary alloc] init];
        
        _useManualAudioSessionControl = true;
        [RTCAudioSession sharedInstance].useManualAudio = true;
        
#ifdef WEBRTC_IOS
        RTCAudioSessionConfiguration *sharedConfiguration = [RTCAudioSessionConfiguration webRTCConfiguration];
        sharedConfiguration.mode = AVAudioSessionModeVoiceChat;
        sharedConfiguration.categoryOptions |= AVAudioSessionCategoryOptionMixWithOthers;
        sharedConfiguration.categoryOptions |= AVAudioSessionCategoryOptionAllowBluetoothA2DP;
        sharedConfiguration.outputNumberOfChannels = 1;
        [RTCAudioSessionConfiguration setWebRTCConfiguration:sharedConfiguration];
        
        /*[RTCAudioSession sharedInstance].useManualAudio = true;
         [[RTCAudioSession sharedInstance] audioSessionDidActivate:[AVAudioSession sharedInstance]];
         [RTCAudioSession sharedInstance].isAudioEnabled = true;*/
#endif
        
        _callReceiveTimeout = 20.0;
        _callRingTimeout = 90.0;
        _callConnectTimeout = 30.0;
        _callPacketTimeout = 10.0;
        _remotePreferredAspectRatio = 0;
        _networkType = networkType;
        _sendSignalingData = [sendSignalingData copy];
        _videoCapturer = videoCapturer;
        if (videoCapturer != nil) {
            _videoState = OngoingCallVideoStateActive;
        } else {
            _videoState = OngoingCallVideoStateInactive;
        }
        _remoteVideoState = OngoingCallRemoteVideoStateInactive;
        _remoteAudioState = OngoingCallRemoteAudioStateActive;
        
        _remoteVideoOrientation = OngoingCallVideoOrientation0;
        
        std::vector<uint8_t> derivedStateValue;
        derivedStateValue.resize(derivedState.length);
        [derivedState getBytes:derivedStateValue.data() length:derivedState.length];
        
        std::unique_ptr<tgcalls::Proxy> proxyValue = nullptr;
        if (proxy != nil) {
            tgcalls::Proxy *proxyObject = new tgcalls::Proxy();
            proxyObject->host = proxy.host.UTF8String;
            proxyObject->port = (uint16_t)proxy.port;
            proxyObject->login = proxy.username.UTF8String ?: "";
            proxyObject->password = proxy.password.UTF8String ?: "";
            proxyValue = std::unique_ptr<tgcalls::Proxy>(proxyObject);
        }
        
        std::vector<tgcalls::RtcServer> parsedRtcServers;
        for (OngoingCallConnectionDescriptionWebrtc *connection in connections) {
            if (connection.hasStun) {
                parsedRtcServers.push_back((tgcalls::RtcServer){
                    .id = 0,
                    .host = connection.ip.UTF8String,
                    .port = (uint16_t)connection.port,
                    .login = "",
                    .password = "",
                    .isTurn = false,
                    .isTcp = false
                });
            }
            if (connection.hasTurn || connection.hasTcp) {
                parsedRtcServers.push_back((tgcalls::RtcServer){
                    .id = connection.reflectorId,
                    .host = connection.ip.UTF8String,
                    .port = (uint16_t)connection.port,
                    .login = connection.username.UTF8String,
                    .password = connection.password.UTF8String,
                    .isTurn = true,
                    .isTcp = connection.hasTcp
                });
            }
        }
        
        std::vector<std::string> preferredVideoCodecs;
        if (preferredVideoCodec != nil) {
            preferredVideoCodecs.push_back([preferredVideoCodec UTF8String]);
        }
        
        std::vector<tgcalls::Endpoint> endpoints;
        
        std::string customParametersString = "{}";
        if (customParameters && customParameters.length != 0) {
            customParametersString = std::string(customParameters.UTF8String);
        }
        
        tgcalls::Config config = {
            .initializationTimeout = _callConnectTimeout,
            .receiveTimeout = _callPacketTimeout,
            .dataSaving = callControllerDataSavingForType(dataSaving),
            .enableP2P = (bool)allowP2P,
            .allowTCP = (bool)allowTCP,
            .enableStunMarking = (bool)enableStunMarking,
            .enableAEC = false,
            .enableNS = true,
            .enableAGC = true,
            .enableCallUpgrade = false,
            .logPath = { std::string(logPath.length == 0 ? "" : logPath.UTF8String) },
            .statsLogPath = { std::string(statsLogPath.length == 0 ? "" : statsLogPath.UTF8String) },
            .maxApiLayer = [OngoingCallThreadLocalContextWebrtc maxLayer],
            .enableHighBitrateVideo = true,
            .preferredVideoCodecs = preferredVideoCodecs,
            .customParameters = customParametersString
        };
        
        auto encryptionKeyValue = std::make_shared<std::array<uint8_t, 256>>();
        memcpy(encryptionKeyValue->data(), key.bytes, key.length);
        
        tgcalls::EncryptionKey encryptionKey(encryptionKeyValue, isOutgoing);
        
        [OngoingCallThreadLocalContextWebrtc ensureRegisteredImplementations];
        
        std::shared_ptr<tgcalls::ThreadLocalObject<tgcalls::SharedAudioDeviceModule>> audioDeviceModule;
        if (_audioDevice) {
            audioDeviceModule = [_audioDevice getAudioDeviceModule];
        }
        
        std::shared_ptr<tgcalls::DirectConnectionChannel> directConnectionChannel;
        if (directConnection) {
            directConnectionChannel = std::static_pointer_cast<tgcalls::DirectConnectionChannel>(std::make_shared<DirectConnectionChannelImpl>(directConnection));
        }
        
        __weak OngoingCallThreadLocalContextWebrtc *weakSelf = self;
        _tgVoip = tgcalls::Meta::Create([version UTF8String], (tgcalls::Descriptor){
            .version = [version UTF8String],
            .config = config,
            .persistentState = (tgcalls::PersistentState){ derivedStateValue },
            .endpoints = endpoints,
            .proxy = std::move(proxyValue),
            .rtcServers = parsedRtcServers,
            .initialNetworkType = callControllerNetworkTypeForType(networkType),
            .encryptionKey = encryptionKey,
            .mediaDevicesConfig = tgcalls::MediaDevicesConfig {
                .audioInputId = [audioInputDeviceId UTF8String],
                .audioOutputId = [@"" UTF8String]
            },
            .videoCapture = [_videoCapturer getInterface],
            .stateUpdated = [weakSelf, queue](tgcalls::State state) {
                [queue dispatch:^{
                    __strong OngoingCallThreadLocalContextWebrtc *strongSelf = weakSelf;
                    if (strongSelf) {
                        [strongSelf controllerStateChanged:state];
                    }
                }];
            },
            .signalBarsUpdated = [weakSelf, queue](int value) {
                [queue dispatch:^{
                    __strong OngoingCallThreadLocalContextWebrtc *strongSelf = weakSelf;
                    if (strongSelf) {
                        strongSelf->_signalBars = value;
                        if (strongSelf->_signalBarsChanged) {
                            strongSelf->_signalBarsChanged(value);
                        }
                    }
                }];
            },
            .audioLevelUpdated = [weakSelf, queue](float level) {
                [queue dispatch:^{
                    __strong OngoingCallThreadLocalContextWebrtc *strongSelf = weakSelf;
                    if (strongSelf) {
                        if (strongSelf->_audioLevelUpdated) {
                            strongSelf->_audioLevelUpdated(level);
                        }
                    }
                }];
            },
            .remoteMediaStateUpdated = [weakSelf, queue](tgcalls::AudioState audioState, tgcalls::VideoState videoState) {
                [queue dispatch:^{
                    __strong OngoingCallThreadLocalContextWebrtc *strongSelf = weakSelf;
                    if (strongSelf) {
                        OngoingCallRemoteAudioStateWebrtc remoteAudioState;
                        OngoingCallRemoteVideoStateWebrtc remoteVideoState;
                        switch (audioState) {
                            case tgcalls::AudioState::Muted:
                                remoteAudioState = OngoingCallRemoteAudioStateMuted;
                                break;
                            case tgcalls::AudioState::Active:
                                remoteAudioState = OngoingCallRemoteAudioStateActive;
                                break;
                            default:
                                remoteAudioState = OngoingCallRemoteAudioStateMuted;
                                break;
                        }
                        switch (videoState) {
                            case tgcalls::VideoState::Inactive:
                                remoteVideoState = OngoingCallRemoteVideoStateInactive;
                                break;
                            case tgcalls::VideoState::Paused:
                                remoteVideoState = OngoingCallRemoteVideoStatePaused;
                                break;
                            case tgcalls::VideoState::Active:
                                remoteVideoState = OngoingCallRemoteVideoStateActive;
                                break;
                            default:
                                remoteVideoState = OngoingCallRemoteVideoStateInactive;
                                break;
                        }
                        if (strongSelf->_remoteVideoState != remoteVideoState || strongSelf->_remoteAudioState != remoteAudioState) {
                            strongSelf->_remoteVideoState = remoteVideoState;
                            strongSelf->_remoteAudioState = remoteAudioState;
                            if (strongSelf->_stateChanged) {
                                strongSelf->_stateChanged(strongSelf->_state, strongSelf->_videoState, strongSelf->_remoteVideoState, strongSelf->_remoteAudioState, strongSelf->_remoteBatteryLevel, strongSelf->_remotePreferredAspectRatio);
                            }
                        }
                    }
                }];
            },
            .remoteBatteryLevelIsLowUpdated = [weakSelf, queue](bool isLow) {
                [queue dispatch:^{
                    __strong OngoingCallThreadLocalContextWebrtc *strongSelf = weakSelf;
                    if (strongSelf) {
                        OngoingCallRemoteBatteryLevelWebrtc remoteBatteryLevel;
                        if (isLow) {
                            remoteBatteryLevel = OngoingCallRemoteBatteryLevelLow;
                        } else {
                            remoteBatteryLevel = OngoingCallRemoteBatteryLevelNormal;
                        }
                        if (strongSelf->_remoteBatteryLevel != remoteBatteryLevel) {
                            strongSelf->_remoteBatteryLevel = remoteBatteryLevel;
                            if (strongSelf->_stateChanged) {
                                strongSelf->_stateChanged(strongSelf->_state, strongSelf->_videoState, strongSelf->_remoteVideoState, strongSelf->_remoteAudioState, strongSelf->_remoteBatteryLevel, strongSelf->_remotePreferredAspectRatio);
                            }
                        }
                    }
                }];
            },
            .remotePrefferedAspectRatioUpdated = [weakSelf, queue](float value) {
                [queue dispatch:^{
                    __strong OngoingCallThreadLocalContextWebrtc *strongSelf = weakSelf;
                    if (strongSelf) {
                        strongSelf->_remotePreferredAspectRatio = value;
                        if (strongSelf->_stateChanged) {
                            strongSelf->_stateChanged(strongSelf->_state, strongSelf->_videoState, strongSelf->_remoteVideoState, strongSelf->_remoteAudioState, strongSelf->_remoteBatteryLevel, strongSelf->_remotePreferredAspectRatio);
                        }
                    }
                }];
            },
            .signalingDataEmitted = [weakSelf, queue](const std::vector<uint8_t> &data) {
                NSData *mappedData = [[NSData alloc] initWithBytes:data.data() length:data.size()];
                [queue dispatch:^{
                    __strong OngoingCallThreadLocalContextWebrtc *strongSelf = weakSelf;
                    if (strongSelf) {
                        [strongSelf signalingDataEmitted:mappedData];
                    }
                }];
            },
            .createAudioDeviceModule = [weakSelf, queue, audioDeviceModule](webrtc::TaskQueueFactory *taskQueueFactory) -> webrtc::scoped_refptr<webrtc::AudioDeviceModule> {
                if (audioDeviceModule) {
                    return audioDeviceModule->getSyncAssumingSameThread()->audioDeviceModule();
                } else {
                    webrtc::Thread *audioDeviceModuleThread = webrtc::Thread::Current();
                    auto resultModule = webrtc::make_ref_counted<webrtc::tgcalls_ios_adm::AudioDeviceModuleIOS>(false, false, false, 1);
                    [queue dispatch:^{
                        __strong OngoingCallThreadLocalContextWebrtc *strongSelf = weakSelf;
                        if (strongSelf) {
                            strongSelf->_currentAudioDeviceModuleThread = audioDeviceModuleThread;
                            strongSelf->_currentAudioDeviceModule = resultModule;
                        }
                    }];
                    return resultModule;
                }
            },
            .createWrappedAudioDeviceModule = [audioDeviceModule](webrtc::TaskQueueFactory *taskQueueFactory) -> webrtc::scoped_refptr<tgcalls::WrappedAudioDeviceModule> {
                if (audioDeviceModule) {
                    auto result = audioDeviceModule->getSyncAssumingSameThread()->makeChildAudioDeviceModule(true);
                    return result;
                } else {
                    return nullptr;
                }
            },
            .directConnectionChannel = directConnectionChannel,
            .opusDnnWeights = opusDnnWeights.length == 0 ? nullptr : std::make_shared<const std::vector<uint8_t>>(
                static_cast<const uint8_t *>(opusDnnWeights.bytes),
                static_cast<const uint8_t *>(opusDnnWeights.bytes) + opusDnnWeights.length)
        });
        if (!_tgVoip) {
            // No engine is registered for this version (one this build does not advertise, a legacy one say): the
            // call fails at once instead of waiting for state updates that never come. Scheduled, not dispatched:
            // `dispatch:` runs inline on the current queue, and the owner sets `stateChanged` after this returns.
            if (InternalVoipLoggingFunction) {
                InternalVoipLoggingFunction([NSString stringWithFormat:@"OngoingCallThreadLocalContext: no engine for version %@", version]);
            }
            _noEngineFailureDisposable = [queue scheduleBlock:^{
                __strong OngoingCallThreadLocalContextWebrtc *strongSelf = weakSelf;
                if (strongSelf) {
                    [strongSelf controllerStateChanged:tgcalls::State::Failed];
                }
            } after:0.0];
        }
        _state = OngoingCallStateInitializing;
        _pendingState = OngoingCallStateInitializing;
        _signalBars = 4;
    }
    return self;
}

- (void)dealloc {
    if (InternalVoipLoggingFunction) {
        InternalVoipLoggingFunction(@"OngoingCallThreadLocalContext: dealloc");
    }
    
    if (_currentAudioDeviceModuleThread) {
        auto currentAudioDeviceModule = _currentAudioDeviceModule;
        _currentAudioDeviceModule = nullptr;
        _currentAudioDeviceModuleThread->PostTask([currentAudioDeviceModule]() {
        });
        _currentAudioDeviceModuleThread = nullptr;
    }
    
    [_pushStateDisposable dispose];
    [_noEngineFailureDisposable dispose];
    
    if (_tgVoip != NULL) {
        [self stop:nil];
    }
}

- (bool)needRate {
    return false;
}

- (void)beginTermination {
}

- (void)setManualAudioSessionIsActive:(bool)isAudioSessionActive {
    if (_useManualAudioSessionControl) {
        if (isAudioSessionActive) {
            [[RTCAudioSession sharedInstance] audioSessionDidActivate:[AVAudioSession sharedInstance]];
        } else {
            [[RTCAudioSession sharedInstance] audioSessionDidDeactivate:[AVAudioSession sharedInstance]];
        }
        [RTCAudioSession sharedInstance].isAudioEnabled = isAudioSessionActive;
    }
}

+ (void)stopWithTerminationResult:(OngoingCallThreadLocalContextWebrtcTerminationResult *)terminationResult completion:(void (^)(NSString *, int64_t, int64_t, int64_t, int64_t))completion {
    if (completion) {
        if (terminationResult) {
            NSString *debugLog = [NSString stringWithUTF8String:terminationResult.finalState.debugLog.c_str()];
            
            if (completion) {
                completion(debugLog, terminationResult.finalState.trafficStats.bytesSentWifi, terminationResult.finalState.trafficStats.bytesReceivedWifi, terminationResult.finalState.trafficStats.bytesSentMobile, terminationResult.finalState.trafficStats.bytesReceivedMobile);
            }
        } else {
            if (completion) {
                completion(@"", 0, 0, 0, 0);
            }
        }
    }
}

- (void)stop:(void (^)(NSString *, int64_t, int64_t, int64_t, int64_t))completion {
    if (!_tgVoip) {
        // No engine was ever made (a version no engine is registered for): the call's end still waits for a result.
        // After an engine's stop the result went to that stop's completion; a second one would upload the log again.
        if (!_didStop && completion) {
            _didStop = true;
            void (^capturedCompletion)(NSString *, int64_t, int64_t, int64_t, int64_t) = [completion copy];
            [_queue dispatch:^{
                [OngoingCallThreadLocalContextWebrtc stopWithTerminationResult:nil completion:capturedCompletion];
            }];
        }
        return;
    }
    if (completion == nil) {
        if (!_didStop) {
            _tgVoip->stop([](tgcalls::FinalState finalState) {
            });
        }
        _tgVoip.reset();
        return;
    }
    
    __weak OngoingCallThreadLocalContextWebrtc *weakSelf = self;
    id<OngoingCallThreadLocalContextQueueWebrtc> queue = _queue;
    _didStop = true;
    _tgVoip->stop([weakSelf, queue, completion = [completion copy]](tgcalls::FinalState finalState) {
        [queue dispatch:^{
            __strong OngoingCallThreadLocalContextWebrtc *strongSelf = weakSelf;
            if (strongSelf) {
                strongSelf->_tgVoip.reset();
            }
            
            OngoingCallThreadLocalContextWebrtcTerminationResult *terminationResult = [[OngoingCallThreadLocalContextWebrtcTerminationResult alloc] initWithFinalState:finalState];
            
            [OngoingCallThreadLocalContextWebrtc stopWithTerminationResult:terminationResult completion:completion];
        }];
    });
}

- (NSString *)debugInfo {
    if (_tgVoip != nullptr) {
        NSString *version = [self version];
        return [NSString stringWithFormat:@"WebRTC, Version: %@", version];
        //auto rawDebugString = _tgVoip->getDebugInfo();
        //return [NSString stringWithUTF8String:rawDebugString.c_str()];
    } else {
        return nil;
    }
}

- (NSString *)version {
    return _version;
}

- (NSData * _Nonnull)getDerivedState {
    if (_tgVoip) {
        auto persistentState = _tgVoip->getPersistentState();
        return [[NSData alloc] initWithBytes:persistentState.value.data() length:persistentState.value.size()];
    } else if (_lastDerivedState != nil) {
        return _lastDerivedState;
    } else {
        return [NSData data];
    }
}

- (void)pushPendingState {
    _didPushStateOnce = true;
    
    if (_state != _pendingState) {
        _state = _pendingState;
        
        if (_stateChanged) {
            _stateChanged(_state, _videoState, _remoteVideoState, _remoteAudioState, _remoteBatteryLevel, _remotePreferredAspectRatio);
        }
    }
}

- (void)controllerStateChanged:(tgcalls::State)state {
    OngoingCallStateWebrtc callState = OngoingCallStateInitializing;
    switch (state) {
        case tgcalls::State::Established:
            callState = OngoingCallStateConnected;
            break;
        case tgcalls::State::Failed:
            callState = OngoingCallStateFailed;
            break;
        case tgcalls::State::Reconnecting:
            callState = OngoingCallStateReconnecting;
            break;
        default:
            break;
    }
    
    if (_pendingState != callState) {
        _pendingState = callState;
        
        [_pushStateDisposable dispose];
        _pushStateDisposable = nil;
        
        bool maybeDelayPush = false;
        if (!_didPushStateOnce) {
            maybeDelayPush = false;
        } else if (callState == OngoingCallStateReconnecting) {
            maybeDelayPush = true;
        } else {
            maybeDelayPush = false;
        }
        
        if (!maybeDelayPush) {
            [self pushPendingState];
        } else {
            __weak OngoingCallThreadLocalContextWebrtc *weakSelf = self;
            _pushStateDisposable = [_queue scheduleBlock:^{
                __strong OngoingCallThreadLocalContextWebrtc *strongSelf = weakSelf;
                if (!strongSelf) {
                    return;
                }
                [strongSelf pushPendingState];
            } after:1.0];
        }
    }
}

- (void)signalBarsChanged:(int32_t)signalBars {
    if (signalBars != _signalBars) {
        _signalBars = signalBars;
        
        if (_signalBarsChanged) {
            _signalBarsChanged(signalBars);
        }
    }
}

- (void)signalingDataEmitted:(NSData *)data {
    if (_sendSignalingData) {
        _sendSignalingData(data);
    }
}


- (void)addSignalingData:(NSData *)data {
    if (_tgVoip) {
        std::vector<uint8_t> mappedData;
        mappedData.resize(data.length);
        [data getBytes:mappedData.data() length:data.length];
        _tgVoip->receiveSignalingData(mappedData);
    }
}

- (void)setIsMuted:(bool)isMuted {
    if (_tgVoip) {
        _tgVoip->setMuteMicrophone(isMuted);
    }
}

- (void)setIsLowBatteryLevel:(bool)isLowBatteryLevel {
    if (_tgVoip) {
        _tgVoip->setIsLowBatteryLevel(isLowBatteryLevel);
    }
}

- (void)setVideoSendAv1AllowedByPower:(bool)allowed {
    if (_tgVoip) {
        _tgVoip->setVideoSendAv1AllowedByPower(allowed);
    }
}

- (void)setVideoSendCodecOverride:(NSString * _Nullable)codecName {
    if (_tgVoip) {
        _tgVoip->setVideoSendCodecOverride(codecName.length != 0 ? std::string(codecName.UTF8String) : std::string());
    }
}

- (void)setVideoSendMaxBitrateKbps:(int32_t)kbps {
    if (_tgVoip) {
        _tgVoip->setVideoSendMaxBitrateKbps((int)kbps);
    }
}

- (void)setVideoSendMaxResolution:(int32_t)lines {
    if (_tgVoip) {
        _tgVoip->setVideoSendMaxResolution((int)lines);
    }
}

- (NSString * _Nullable)videoStatsLine {
    if (!_tgVoip) {
        return nil;
    }
    const std::string line = _tgVoip->getVideoStatsLine();
    if (line.empty()) {
        return nil;
    }
    return [NSString stringWithUTF8String:line.c_str()];
}

- (void)setNetworkType:(OngoingCallNetworkTypeWebrtc)networkType {
    if (_networkType != networkType) {
        _networkType = networkType;
        if (_tgVoip) {
            _tgVoip->setNetworkType(callControllerNetworkTypeForType(networkType));
        }
    }
}

- (GroupCallDisposable * _Nonnull)addVideoOutputWithIsIncoming:(bool)isIncoming sink:(void (^_Nonnull)(CallVideoFrameData * _Nonnull))sink {
    int sinkId = _nextSinkId;
    _nextSinkId += 1;
    
    GroupCallVideoSink *storedSink = [[GroupCallVideoSink alloc] initWithSink:sink];
    _sinks[@(sinkId)] = storedSink;

    if (_tgVoip) {
        if (isIncoming) {
            _tgVoip->setIncomingVideoOutput([storedSink sink]);
        }
    }

    __weak OngoingCallThreadLocalContextWebrtc *weakSelf = self;
    id<OngoingCallThreadLocalContextQueueWebrtc> queue = _queue;
    return [[GroupCallDisposable alloc] initWithBlock:^{
        [queue dispatch:^{
            __strong OngoingCallThreadLocalContextWebrtc *strongSelf = weakSelf;
            if (!strongSelf) {
                return;
            }

            [strongSelf->_sinks removeObjectForKey:@(sinkId)];
        }];
    }];
}

- (void)makeIncomingVideoView:(void (^_Nonnull)(UIView<OngoingCallThreadLocalContextWebrtcVideoView> * _Nullable))completion {
    if (_tgVoip) {
        __weak OngoingCallThreadLocalContextWebrtc *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            VideoMetalView *remoteRenderer = [[VideoMetalView alloc] initWithFrame:CGRectZero];
#if TARGET_OS_IPHONE
            remoteRenderer.videoContentMode = UIViewContentModeScaleToFill;
#else
            remoteRenderer.videoContentMode = UIViewContentModeScaleAspect;
#endif
            
            std::shared_ptr<webrtc::VideoSinkInterface<webrtc::VideoFrame>> sink = [remoteRenderer getSink];
            __strong OngoingCallThreadLocalContextWebrtc *strongSelf = weakSelf;
            if (strongSelf) {
                [remoteRenderer setOrientation:strongSelf->_remoteVideoOrientation];
                strongSelf->_currentRemoteVideoRenderer = remoteRenderer;
                strongSelf->_tgVoip->setIncomingVideoOutput(sink);
            }
            
            completion(remoteRenderer);
        });
    }
}

- (void)requestVideo:(OngoingCallThreadLocalContextVideoCapturer * _Nullable)videoCapturer {
    if (_tgVoip && _videoCapturer == nil) {
        _videoCapturer = videoCapturer;
        _tgVoip->setVideoCapture([_videoCapturer getInterface]);
        
        _videoState = OngoingCallVideoStateActive;
        if (_stateChanged) {
            _stateChanged(_state, _videoState, _remoteVideoState, _remoteAudioState, _remoteBatteryLevel, _remotePreferredAspectRatio);
        }
    }
}

- (void)setRequestedVideoAspect:(float)aspect {
    if (_tgVoip) {
        _tgVoip->setRequestedVideoAspect(aspect);
    }
}

- (void)disableVideo {
    if (_tgVoip) {
        _videoCapturer = nil;
        _tgVoip->setVideoCapture(nullptr);
        
        _videoState = OngoingCallVideoStateInactive;
        if (_stateChanged) {
            _stateChanged(_state, _videoState, _remoteVideoState, _remoteAudioState, _remoteBatteryLevel, _remotePreferredAspectRatio);
        }
    }
}

- (void)remotePrefferedAspectRatioUpdated:(float)remotePrefferedAspectRatio {
    
}

- (void)switchAudioOutput:(NSString * _Nonnull)deviceId {
    if (_tgVoip) {
        _tgVoip->setAudioOutputDevice(deviceId.UTF8String);
    }
}
- (void)switchAudioInput:(NSString * _Nonnull)deviceId {
    if (_tgVoip) {
        _tgVoip->setAudioInputDevice(deviceId.UTF8String);
    }
}

- (void)addExternalAudioData:(NSData * _Nonnull)data {
    if (_tgVoip) {
        std::vector<uint8_t> samples;
        samples.resize(data.length);
        [data getBytes:samples.data() length:data.length];
        _tgVoip->addExternalAudioSamples(std::move(samples));
    }
}

- (void)deactivateIncomingAudio {
    if (_currentAudioDeviceModuleThread) {
        auto currentAudioDeviceModule = _currentAudioDeviceModule;
        if (currentAudioDeviceModule) {
            _currentAudioDeviceModuleThread->PostTask([currentAudioDeviceModule]() {
                ((tgcalls::WrappedAudioDeviceModule *)currentAudioDeviceModule.get())->setIsActive(false);
            });
        }
    }
}

@end

namespace {

class RequestMediaChannelDescriptionTaskImpl : public tgcalls::RequestMediaChannelDescriptionTask {
public:
    RequestMediaChannelDescriptionTaskImpl(id<OngoingGroupCallMediaChannelDescriptionTask> task) {
        _task = task;
    }

    virtual ~RequestMediaChannelDescriptionTaskImpl() {
    }

    virtual void cancel() override {
        [_task cancel];
    }

private:
    id<OngoingGroupCallMediaChannelDescriptionTask> _task;
};

}

@interface GroupCallThreadLocalContext () {
    id<OngoingCallThreadLocalContextQueueWebrtc> _queue;

    std::unique_ptr<tgcalls::GroupInstanceInterface> _instance;
    OngoingCallThreadLocalContextVideoCapturer *_videoCapturer;

    void (^_networkStateUpdated)(GroupCallNetworkState);

    int _nextSinkId;
    NSMutableDictionary<NSNumber *, GroupCallVideoSink *> *_sinks;

    webrtc::scoped_refptr<webrtc::tgcalls_ios_adm::AudioDeviceModuleIOS> _currentAudioDeviceModule;
    webrtc::Thread *_currentAudioDeviceModuleThread;

    // Broadcast audio for this call (BroadcastAudio/CLAUDE.md): attached to the call's audio device by the device
    // hooks below, which hold it by shared_ptr, so it outlives this handle while a device still renders.
    BroadcastAudioCoreRef _broadcastAudioCore;

    SharedCallAudioDevice * _audioDevice;
    // Live captions: every speaker's decoded audio (both engines' onAudioFrame) and the microphone (the shared device),
    // drained by the app (takeCaptionAudio). Off until the app enables it; none for a screen share context.
    std::shared_ptr<tgcalls_captions::CaptionAudioTap> _captionAudioTap;

    void (^_onMutedSpeechActivityDetected)(bool);

    int32_t _signalBars;
}

@end

@implementation GroupCallThreadLocalContext

- (instancetype _Nonnull)initWithQueue:(id<OngoingCallThreadLocalContextQueueWebrtc> _Nonnull)queue
    networkStateUpdated:(void (^ _Nonnull)(GroupCallNetworkState))networkStateUpdated
    audioLevelsUpdated:(void (^ _Nonnull)(NSArray<NSNumber *> * _Nonnull))audioLevelsUpdated
    activityUpdated:(void (^ _Nonnull)(NSArray<NSNumber *> * _Nonnull))activityUpdated
    inputDeviceId:(NSString * _Nonnull)inputDeviceId
    outputDeviceId:(NSString * _Nonnull)outputDeviceId
    videoCapturer:(OngoingCallThreadLocalContextVideoCapturer * _Nullable)videoCapturer
    requestMediaChannelDescriptions:(id<OngoingGroupCallMediaChannelDescriptionTask> _Nonnull (^ _Nonnull)(NSArray<NSNumber *> * _Nonnull, void (^ _Nonnull)(NSArray<OngoingGroupCallMediaChannelDescription *> * _Nonnull)))requestMediaChannelDescriptions
    outgoingAudioBitrateKbit:(int32_t)outgoingAudioBitrateKbit
    dredFixedPacketLossPercent:(int32_t)dredFixedPacketLossPercent
    dredReceiveEnabled:(bool)dredReceiveEnabled
    opusDnnWeights:(NSData * _Nullable)opusDnnWeights
    videoContentType:(OngoingGroupCallVideoContentType)videoContentType
    enableNoiseSuppression:(bool)enableNoiseSuppression
    disableAudioInput:(bool)disableAudioInput
    enableSystemMute:(bool)enableSystemMute
prioritizeVP8:(bool)prioritizeVP8
    logPath:(NSString * _Nonnull)logPath
statsLogPath:(NSString * _Nonnull)statsLogPath
onMutedSpeechActivityDetected:(void (^ _Nullable)(bool))onMutedSpeechActivityDetected
audioDevice:(SharedCallAudioDevice * _Nullable)audioDevice
isConference:(bool)isConference
isActiveByDefault:(bool)isActiveByDefault
encryptDecrypt:(NSData * _Nullable (^ _Nullable)(NSData * _Nonnull, int64_t, bool, int32_t))encryptDecrypt
useReferenceImpl:(bool)useReferenceImpl
allowAv1ScreencastSending:(bool)allowAv1ScreencastSending
av1ScreencastLayers:(OngoingGroupCallAv1ScreencastLayers)av1ScreencastLayers
videoJitterTiming:(OngoingGroupCallVideoJitterTiming)videoJitterTiming {
    self = [super init];
    if (self != nil) {
        installConsoleCallLogSinkIfRequested();
        _queue = queue;

        tgcalls::GroupAv1ScreencastLayers mappedAv1ScreencastLayers = tgcalls::GroupAv1ScreencastLayers::Every;
        switch (av1ScreencastLayers) {
            case OngoingGroupCallAv1ScreencastLayersSingle:
                mappedAv1ScreencastLayers = tgcalls::GroupAv1ScreencastLayers::Single;
                break;
            case OngoingGroupCallAv1ScreencastLayersTop:
                mappedAv1ScreencastLayers = tgcalls::GroupAv1ScreencastLayers::Top;
                break;
            case OngoingGroupCallAv1ScreencastLayersEvery:
                mappedAv1ScreencastLayers = tgcalls::GroupAv1ScreencastLayers::Every;
                break;
        }

        tgcalls::GroupVideoJitterTiming mappedVideoJitterTiming = tgcalls::GroupVideoJitterTiming::WebRtc;
        switch (videoJitterTiming) {
            case OngoingGroupCallVideoJitterTimingWebRtc:
                mappedVideoJitterTiming = tgcalls::GroupVideoJitterTiming::WebRtc;
                break;
            case OngoingGroupCallVideoJitterTimingMeasure:
                mappedVideoJitterTiming = tgcalls::GroupVideoJitterTiming::Measure;
                break;
            case OngoingGroupCallVideoJitterTimingSteady:
                mappedVideoJitterTiming = tgcalls::GroupVideoJitterTiming::Steady;
                break;
        }

        _sinks = [[NSMutableDictionary alloc] init];
        
        _networkStateUpdated = [networkStateUpdated copy];
        _videoCapturer = videoCapturer;
        
        _onMutedSpeechActivityDetected = [onMutedSpeechActivityDetected copy];
        
        _audioDevice = audioDevice;
        std::shared_ptr<tgcalls::ThreadLocalObject<tgcalls::SharedAudioDeviceModule>> audioDeviceModule;
        if (_audioDevice) {
            audioDeviceModule = [_audioDevice getAudioDeviceModule];
        }
        
        tgcalls::VideoContentType _videoContentType;
        bool iosInAppScreencast = false;
        switch (videoContentType) {
            case OngoingGroupCallVideoContentTypeGeneric: {
                _videoContentType = tgcalls::VideoContentType::Generic;
                break;
            }
            case OngoingGroupCallVideoContentTypeScreencast: {
                _videoContentType = tgcalls::VideoContentType::Screencast;
                break;
            }
            case OngoingGroupCallVideoContentTypeScreencastInApp: {
                _videoContentType = tgcalls::VideoContentType::Screencast;
                iosInAppScreencast = true;
                break;
            }
            case OngoingGroupCallVideoContentTypeGenericInAppScreenCapture: {
                _videoContentType = tgcalls::VideoContentType::Generic;
                iosInAppScreencast = true;
                break;
            }
            case OngoingGroupCallVideoContentTypeNone: {
                _videoContentType = tgcalls::VideoContentType::None;
                break;
            }
            default: {
                _videoContentType = tgcalls::VideoContentType::None;
                break;
            }
        }
        
#ifdef WEBRTC_IOS
        RTCAudioSessionConfiguration *sharedConfiguration = [RTCAudioSessionConfiguration webRTCConfiguration];
        sharedConfiguration.mode = AVAudioSessionModeVoiceChat;
        sharedConfiguration.categoryOptions |= AVAudioSessionCategoryOptionMixWithOthers;
        sharedConfiguration.categoryOptions |= AVAudioSessionCategoryOptionAllowBluetoothA2DP;
        if (disableAudioInput) {
            sharedConfiguration.outputNumberOfChannels = 2;
        } else {
            sharedConfiguration.outputNumberOfChannels = 1;
        }
        [RTCAudioSessionConfiguration setWebRTCConfiguration:sharedConfiguration];
        
        /*[RTCAudioSession sharedInstance].useManualAudio = true;
         [[RTCAudioSession sharedInstance] audioSessionDidActivate:[AVAudioSession sharedInstance]];
         [RTCAudioSession sharedInstance].isAudioEnabled = true;*/
#endif
        
        std::vector<tgcalls::VideoCodecName> videoCodecPreferences;
        if (prioritizeVP8) {
            videoCodecPreferences.push_back(tgcalls::VideoCodecName::VP8);
        }

        int minOutgoingVideoBitrateKbit = 500;
        bool disableOutgoingAudioProcessing = false;

        tgcalls::GroupConfig config;
        config.need_log = true;
        config.logPath.data = std::string(logPath.length == 0 ? "" : logPath.UTF8String);
        
        std::string statsLogPathValue(statsLogPath.length == 0 ? "" : statsLogPath.UTF8String);
        
        std::function<std::vector<uint8_t>(std::vector<uint8_t> const &, int64_t, bool, int32_t)> mappedEncryptDecrypt;
        if (encryptDecrypt) {
            NSData * _Nullable (^encryptDecryptBlock)(NSData * _Nonnull, int64_t, bool, int32_t) = [encryptDecrypt copy];
            mappedEncryptDecrypt = [encryptDecryptBlock](std::vector<uint8_t> const &message, int64_t userId, bool isEncrypt, int32_t plaintextPrefixLength) -> std::vector<uint8_t> {
                NSData *mappedMessage = [[NSData alloc] initWithBytes:message.data() length:message.size()];
                NSData *result = encryptDecryptBlock(mappedMessage, userId, isEncrypt, plaintextPrefixLength);
                if (!result) {
                    return std::vector<uint8_t>();
                }
                return std::vector<uint8_t>((uint8_t *)result.bytes, ((uint8_t *)result.bytes) + result.length);
            };
        }

        _broadcastAudioCore = BroadcastAudioCoreCreate();
        std::shared_ptr<broadcast_audio::Core> broadcastAudioCore = BroadcastAudioCoreShared(_broadcastAudioCore);

        __weak GroupCallThreadLocalContext *weakSelf = self;
        tgcalls::GroupInstanceDescriptor descriptor = (tgcalls::GroupInstanceDescriptor){
            .threads = tgcalls::StaticThreads::getThreads(),
            .config = config,
            .statsLogPath = statsLogPathValue,
            .networkStateUpdated = [weakSelf, queue, networkStateUpdated](tgcalls::GroupNetworkState networkState) {
                [queue dispatch:^{
                    __strong GroupCallThreadLocalContext *strongSelf = weakSelf;
                    if (strongSelf == nil) {
                        return;
                    }
                    GroupCallNetworkState mappedState;
                    mappedState.isConnected = networkState.isConnected;
                    networkStateUpdated(mappedState);
                }];
            },
            .signalBarsUpdated = [weakSelf, queue](int value) {
                [queue dispatch:^{
                    __strong GroupCallThreadLocalContext *strongSelf = weakSelf;
                    if (strongSelf) {
                        strongSelf->_signalBars = value;
                        if (strongSelf->_signalBarsChanged) {
                            strongSelf->_signalBarsChanged(value);
                        }
                    }
                }];
            },
            .audioLevelsUpdated = [audioLevelsUpdated](tgcalls::GroupLevelsUpdate const &levels) {
                NSMutableArray *result = [[NSMutableArray alloc] init];
                for (auto &it : levels.updates) {
                    [result addObject:@(it.ssrc)];
                    auto level = it.value.level;
                    if (it.value.isMuted) {
                        level = 0.0;
                    }
                    [result addObject:@(level)];
                    [result addObject:@(it.value.voice)];
                }
                audioLevelsUpdated(result);
            },
            .ssrcActivityUpdated = [activityUpdated](tgcalls::GroupActivitiesUpdate const &update) {
                NSMutableArray *result = [[NSMutableArray alloc] init];
                for (auto &it : update.updates) {
                    [result addObject:@(it.ssrc)];
                }
                activityUpdated(result);
            },
            .initialInputDeviceId = inputDeviceId.UTF8String,
            .initialOutputDeviceId = outputDeviceId.UTF8String,
            .videoCapture = [_videoCapturer getInterface],
            .outgoingAudioBitrateKbit = outgoingAudioBitrateKbit,
            .dredFixedPacketLossPercent = dredFixedPacketLossPercent,
            .dredReceiveEnabled = dredReceiveEnabled,
            // Copied once per call: libopus reads the models in place for the call's encoders and decoders.
            .opusDnnWeights = opusDnnWeights.length == 0 ? nullptr : std::make_shared<const std::vector<uint8_t>>(
                static_cast<const uint8_t *>(opusDnnWeights.bytes),
                static_cast<const uint8_t *>(opusDnnWeights.bytes) + opusDnnWeights.length),
            .disableOutgoingAudioProcessing = disableOutgoingAudioProcessing,
            .disableAudioInput = disableAudioInput,
            .ios_enableSystemMute = enableSystemMute,
            .videoContentType = _videoContentType,
            .iosInAppScreencast = iosInAppScreencast,
            .allowAv1ScreencastSending = allowAv1ScreencastSending,
            .av1ScreencastLayers = mappedAv1ScreencastLayers,
            .videoJitterTiming = mappedVideoJitterTiming,
            .videoCodecPreferences = videoCodecPreferences,
            .initialEnableNoiseSuppression = enableNoiseSuppression,
            .requestMediaChannelDescriptions = [requestMediaChannelDescriptions](std::vector<uint32_t> const &ssrcs, std::function<void(std::vector<tgcalls::MediaChannelDescription> &&)> completion) -> std::shared_ptr<tgcalls::RequestMediaChannelDescriptionTask> {
                NSMutableArray<NSNumber *> *mappedSsrcs = [[NSMutableArray alloc] init];
                for (auto ssrc : ssrcs) {
                    [mappedSsrcs addObject:[NSNumber numberWithUnsignedInt:ssrc]];
                }
                id<OngoingGroupCallMediaChannelDescriptionTask> task = requestMediaChannelDescriptions(mappedSsrcs, ^(NSArray<OngoingGroupCallMediaChannelDescription *> *channels) {
                    std::vector<tgcalls::MediaChannelDescription> mappedChannels;
                    for (OngoingGroupCallMediaChannelDescription *channel in channels) {
                        tgcalls::MediaChannelDescription mappedChannel;
                        switch (channel.type) {
                            case OngoingGroupCallMediaChannelTypeAudio: {
                                mappedChannel.type = tgcalls::MediaChannelDescription::Type::Audio;
                                break;
                            }
                            case OngoingGroupCallMediaChannelTypeVideo: {
                                mappedChannel.type = tgcalls::MediaChannelDescription::Type::Video;
                                break;
                            }
                            default: {
                                continue;
                            }
                        }
                        mappedChannel.userId = channel.peerId;
                        mappedChannel.audioSsrc = channel.audioSsrc;
                        mappedChannel.videoInformation = channel.videoDescription.UTF8String ?: "";
                        mappedChannels.push_back(std::move(mappedChannel));
                    }

                    completion(std::move(mappedChannels));
                });

                return std::make_shared<RequestMediaChannelDescriptionTaskImpl>(task);
            },
            .minOutgoingVideoBitrateKbit = minOutgoingVideoBitrateKbit,
            .createAudioDeviceModule = [weakSelf, queue, disableAudioInput, enableSystemMute, audioDeviceModule, broadcastAudioCore, onMutedSpeechActivityDetected = _onMutedSpeechActivityDetected](webrtc::TaskQueueFactory *taskQueueFactory) -> webrtc::scoped_refptr<webrtc::AudioDeviceModule> {
                if (audioDeviceModule) {
                    // The shared root is not wrapped: broadcast audio there would overwrite every call on the device.
                    // This call's own share is wrapped in createWrappedAudioDeviceModule.
                    return audioDeviceModule->getSyncAssumingSameThread()->audioDeviceModule();
                } else {
                    webrtc::Thread *audioDeviceModuleThread = webrtc::Thread::Current();
                    auto resultModule = webrtc::make_ref_counted<webrtc::tgcalls_ios_adm::AudioDeviceModuleIOS>(false, disableAudioInput, enableSystemMute, disableAudioInput ? 2 : 1);
                    if (resultModule) {
                        resultModule->mutedSpeechDetectionChanged = ^(bool value) {
                            if (onMutedSpeechActivityDetected) {
                                onMutedSpeechActivityDetected(value);
                            }
                        };
                    }
                    [queue dispatch:^{
                        __strong GroupCallThreadLocalContext *strongSelf = weakSelf;
                        if (strongSelf) {
                            strongSelf->_currentAudioDeviceModuleThread = audioDeviceModuleThread;
                            // The raw device: tones and setIsActive go through it.
                            strongSelf->_currentAudioDeviceModule = resultModule;
                        }
                    }];
                    if (!resultModule) {
                        return resultModule;
                    }
                    return broadcast_audio::wrapWithBroadcastAudio(resultModule, broadcastAudioCore);
                }
            },
            .createWrappedAudioDeviceModule = [audioDeviceModule, isActiveByDefault, broadcastAudioCore](webrtc::TaskQueueFactory *taskQueueFactory) -> webrtc::scoped_refptr<tgcalls::WrappedAudioDeviceModule> {
                if (audioDeviceModule) {
                    auto result = audioDeviceModule->getSyncAssumingSameThread()->makeChildAudioDeviceModule(isActiveByDefault || true);
                    if (!result) {
                        return result;
                    }
                    return webrtc::make_ref_counted<tgcalls_ios::BroadcastAudioChildModule>(result, broadcastAudioCore);
                } else {
                    return nullptr;
                }
            },
            .onMutedSpeechActivityDetected = [weakSelf, queue](bool value) {
                [queue dispatch:^{
                    __strong GroupCallThreadLocalContext *strongSelf = weakSelf;
                    if (strongSelf && strongSelf->_onMutedSpeechActivityDetected) {
                        strongSelf->_onMutedSpeechActivityDetected(value);
                    }
                }];
            },
            .e2eEncryptDecrypt = mappedEncryptDecrypt,
            .isConference = isConference
        };
        if (_videoContentType == tgcalls::VideoContentType::Screencast) {
            // The screencast context has no microphone. Its audio is the app-audio stream
            // (addExternalAudioData: the in-app capture or the broadcast extension), which both
            // group engines consume through a FakeAudioDeviceModule — and they only create that
            // module when no audio device hook is supplied. A real AudioDeviceModuleIOS with
            // recording disabled never delivers capture frames, so with the hooks set the
            // injected samples were buffered and never sent (bugs.telegram.org/c/22966).
            descriptor.createAudioDeviceModule = nullptr;
            descriptor.createWrappedAudioDeviceModule = nullptr;
        } else {
            auto captionAudioTap = std::make_shared<tgcalls_captions::CaptionAudioTap>();
            _captionAudioTap = captionAudioTap;
            descriptor.onAudioFrame = [captionAudioTap](uint32_t ssrc, const tgcalls::AudioFrame &frame) {
                if (frame.bytes_per_sample != 2) {
                    return;
                }
                captionAudioTap->write(ssrc, frame.audio_samples, frame.num_samples, frame.num_channels, frame.samples_per_sec);
            };
            if (audioDeviceModule) {
                audioDeviceModule->perform([captionAudioTap](tgcalls::SharedAudioDeviceModule *module) {
                    #ifdef WEBRTC_IOS
                    ((WrappedAudioDeviceModuleIOS *)module->audioDeviceModule().get())->setCaptionAudioTap(captionAudioTap);
                    #endif
                });
            }
        }
        if (useReferenceImpl) {
            _instance.reset(new tgcalls::GroupInstanceReferenceImpl(std::move(descriptor)));
        } else {
            _instance.reset(new tgcalls::GroupInstanceCustomImpl(std::move(descriptor)));
        }
    }
    return self;
}

- (void)dealloc {
    if (_captionAudioTap && _audioDevice) {
        const tgcalls_captions::CaptionAudioTap *captionAudioTap = _captionAudioTap.get();
        [_audioDevice getAudioDeviceModule]->perform([captionAudioTap](tgcalls::SharedAudioDeviceModule *module) {
            #ifdef WEBRTC_IOS
            ((WrappedAudioDeviceModuleIOS *)module->audioDeviceModule().get())->clearCaptionAudioTap(captionAudioTap);
            #endif
        });
    }
    if (_currentAudioDeviceModuleThread) {
        auto currentAudioDeviceModule = _currentAudioDeviceModule;
        _currentAudioDeviceModule = nullptr;
        _currentAudioDeviceModuleThread->PostTask([currentAudioDeviceModule]() {
        });
        _currentAudioDeviceModuleThread = nullptr;
    }
    if (_broadcastAudioCore) {
        BroadcastAudioCoreRelease(_broadcastAudioCore);
        _broadcastAudioCore = nullptr;
    }
}

- (BroadcastAudioCoreRef _Nonnull)broadcastAudioCore {
    return _broadcastAudioCore;
}

- (void)stop:(void (^ _Nullable)())completion {
    if (_currentAudioDeviceModuleThread) {
        auto currentAudioDeviceModule = _currentAudioDeviceModule;
        _currentAudioDeviceModule = nullptr;
        _currentAudioDeviceModuleThread->PostTask([currentAudioDeviceModule]() {
        });
        _currentAudioDeviceModuleThread = nullptr;
    }

    if (_instance) {
        void (^capturedCompletion)() = [completion copy];
        _instance->stop([capturedCompletion] {
            if (capturedCompletion) {
                capturedCompletion();
            }
        });
        _instance.reset();
    } else {
        if (completion) {
            completion();
        }
    }
}

- (void)setTone:(CallAudioTone * _Nullable)tone {
    if (_currentAudioDeviceModuleThread) {
        auto currentAudioDeviceModule = _currentAudioDeviceModule;
        if (currentAudioDeviceModule) {
            _currentAudioDeviceModuleThread->PostTask([currentAudioDeviceModule, tone]() {
                currentAudioDeviceModule->setTone([tone asTone]);
            });
        }
    }
}

- (void)setManualAudioSessionIsActive:(bool)isAudioSessionActive {
    if (isAudioSessionActive) {
        [[RTCAudioSession sharedInstance] audioSessionDidActivate:[AVAudioSession sharedInstance]];
    } else {
        [[RTCAudioSession sharedInstance] audioSessionDidDeactivate:[AVAudioSession sharedInstance]];
    }
    [RTCAudioSession sharedInstance].isAudioEnabled = isAudioSessionActive;
}

- (void)setConnectionMode:(OngoingCallConnectionMode)connectionMode {
    if (_instance) {
        tgcalls::GroupConnectionMode mappedConnectionMode;
        switch (connectionMode) {
            case OngoingCallConnectionModeRtc: {
                mappedConnectionMode = tgcalls::GroupConnectionMode::GroupConnectionModeRtc;
                break;
            }
            default: {
                mappedConnectionMode = tgcalls::GroupConnectionMode::GroupConnectionModeNone;
                break;
            }
        }
        _instance->setConnectionMode(mappedConnectionMode);
    }
}

- (void)emitJoinPayload:(void (^ _Nonnull)(NSString * _Nonnull, uint32_t))completion {
    if (_instance) {
        _instance->emitJoinPayload([completion](tgcalls::GroupJoinPayload const &payload) {
            completion([NSString stringWithUTF8String:payload.json.c_str()], payload.audioSsrc);
        });
    }
}

- (void)setJoinResponsePayload:(NSString * _Nonnull)payload {
    if (_instance) {
        _instance->setJoinResponsePayload(payload.UTF8String);
    }
}

- (void)removeSsrcs:(NSArray<NSNumber *> * _Nonnull)ssrcs {
    if (_instance) {
        std::vector<uint32_t> values;
        for (NSNumber *ssrc in ssrcs) {
            values.push_back([ssrc unsignedIntValue]);
        }
        _instance->removeSsrcs(values);
    }
}

- (void)removeIncomingVideoSource:(uint32_t)ssrc {
    if (_instance) {
        _instance->removeIncomingVideoSource(ssrc);
    }
}

- (void)setIsMuted:(bool)isMuted {
    if (_instance) {
        _instance->setIsMuted(isMuted);
    }
    if (_captionAudioTap) {
        _captionAudioTap->setMicrophoneMuted(isMuted);
    }
}

- (void)setCaptionAudioEnabled:(bool)enabled {
    if (_captionAudioTap) {
        _captionAudioTap->setEnabled(enabled);
    }
}

- (NSDictionary<NSNumber *, NSData *> * _Nonnull)takeCaptionAudio {
    NSMutableDictionary<NSNumber *, NSData *> *result = [[NSMutableDictionary alloc] init];
    if (_captionAudioTap) {
        _captionAudioTap->drain([result](uint32_t key, const float *samples, size_t count) {
            result[@(key)] = [NSData dataWithBytes:samples length:count * sizeof(float)];
        });
    }
    return result;
}

- (NSString * _Nullable)captionAudioStatistics {
    if (!_captionAudioTap) {
        return nil;
    }
    return [NSString stringWithUTF8String:_captionAudioTap->statistics().c_str()];
}

- (void)setIsNoiseSuppressionEnabled:(bool)isNoiseSuppressionEnabled {
    if (_instance) {
        _instance->setIsNoiseSuppressionEnabled(isNoiseSuppressionEnabled);
    }
}

- (void)requestVideo:(OngoingCallThreadLocalContextVideoCapturer * _Nullable)videoCapturer completion:(void (^ _Nonnull)(NSString * _Nonnull, uint32_t))completion {
    // The camera runs for as long as a capturer is held: the one that the call was made with has to go too.
    _videoCapturer = videoCapturer;
    if (_instance) {
        _instance->setVideoCapture([videoCapturer getInterface]);
    }
}

- (void)disableVideo:(void (^ _Nonnull)(NSString * _Nonnull, uint32_t))completion {
    _videoCapturer = nil;
    if (_instance) {
        _instance->setVideoCapture(nullptr);
    }
}

- (void)setVolumeForSsrc:(uint32_t)ssrc volume:(double)volume {
    if (_instance) {
        _instance->setVolume(ssrc, volume);
    }
}

- (void)setRequestedVideoChannels:(NSArray<OngoingGroupCallRequestedVideoChannel *> * _Nonnull)requestedVideoChannels {
    if (_instance) {
        std::vector<tgcalls::VideoChannelDescription> mappedChannels;
        for (OngoingGroupCallRequestedVideoChannel *channel : requestedVideoChannels) {
            tgcalls::VideoChannelDescription description;
            description.audioSsrc = channel.audioSsrc;
            description.userId = channel.userId;
            description.endpointId = channel.endpointId.UTF8String ?: "";
            for (OngoingGroupCallSsrcGroup *group in channel.ssrcGroups) {
                tgcalls::MediaSsrcGroup parsedGroup;
                parsedGroup.semantics = group.semantics.UTF8String ?: "";
                for (NSNumber *ssrc in group.ssrcs) {
                    parsedGroup.ssrcs.push_back([ssrc unsignedIntValue]);
                }
                description.ssrcGroups.push_back(std::move(parsedGroup));
            }
            switch (channel.minQuality) {
                case OngoingGroupCallRequestedVideoQualityThumbnail: {
                    description.minQuality = tgcalls::VideoChannelDescription::Quality::Thumbnail;
                    break;
                }
                case OngoingGroupCallRequestedVideoQualityMedium: {
                    description.minQuality = tgcalls::VideoChannelDescription::Quality::Medium;
                    break;
                }
                case OngoingGroupCallRequestedVideoQualityFull: {
                    description.minQuality = tgcalls::VideoChannelDescription::Quality::Full;
                    break;
                }
                default: {
                    break;
                }
            }
            switch (channel.maxQuality) {
                case OngoingGroupCallRequestedVideoQualityThumbnail: {
                    description.maxQuality = tgcalls::VideoChannelDescription::Quality::Thumbnail;
                    break;
                }
                case OngoingGroupCallRequestedVideoQualityMedium: {
                    description.maxQuality = tgcalls::VideoChannelDescription::Quality::Medium;
                    break;
                }
                case OngoingGroupCallRequestedVideoQualityFull: {
                    description.maxQuality = tgcalls::VideoChannelDescription::Quality::Full;
                    break;
                }
                default: {
                    break;
                }
            }
            description.minPlayoutDelayMs = channel.minPlayoutDelayMs;
            mappedChannels.push_back(std::move(description));
        }
        _instance->setRequestedVideoChannels(std::move(mappedChannels));
    }
}

- (void)switchAudioOutput:(NSString * _Nonnull)deviceId {
    if (_instance) {
        _instance->setAudioOutputDevice(deviceId.UTF8String);
    }
}
- (void)switchAudioInput:(NSString * _Nonnull)deviceId {
    if (_instance) {
        _instance->setAudioInputDevice(deviceId.UTF8String);
    }
}

- (void)makeIncomingVideoViewWithEndpointId:(NSString * _Nonnull)endpointId requestClone:(bool)requestClone completion:(void (^_Nonnull)(UIView<OngoingCallThreadLocalContextWebrtcVideoView> * _Nullable, UIView<OngoingCallThreadLocalContextWebrtcVideoView> * _Nullable))completion {
    if (_instance) {
        __weak GroupCallThreadLocalContext *weakSelf = self;
        id<OngoingCallThreadLocalContextQueueWebrtc> queue = _queue;
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL useSampleBuffer = NO;
#ifdef WEBRTC_IOS
            useSampleBuffer = YES;
#endif
            if (useSampleBuffer) {
                VideoSampleBufferView *remoteRenderer = [[VideoSampleBufferView alloc] initWithFrame:CGRectZero];
                remoteRenderer.videoContentMode = UIViewContentModeScaleAspectFill;

                std::shared_ptr<webrtc::VideoSinkInterface<webrtc::VideoFrame>> sink = [remoteRenderer getSink];

                VideoSampleBufferView *cloneRenderer = nil;
                if (requestClone) {
                    cloneRenderer = [[VideoSampleBufferView alloc] initWithFrame:CGRectZero];
                    cloneRenderer.videoContentMode = UIViewContentModeScaleAspectFill;
#ifdef WEBRTC_IOS
                    [remoteRenderer setCloneTarget:cloneRenderer];
#endif
                }

                [queue dispatch:^{
                    __strong GroupCallThreadLocalContext *strongSelf = weakSelf;
                    if (strongSelf && strongSelf->_instance) {
                        strongSelf->_instance->addIncomingVideoOutput(endpointId.UTF8String, sink);
                    }
                }];

                completion(remoteRenderer, cloneRenderer);
            } else {
                VideoMetalView *remoteRenderer = [[VideoMetalView alloc] initWithFrame:CGRectZero];
#ifdef WEBRTC_IOS
                remoteRenderer.videoContentMode = UIViewContentModeScaleToFill;
#else
                remoteRenderer.videoContentMode = kCAGravityResizeAspectFill;
#endif
                
                VideoMetalView *cloneRenderer = nil;
                if (requestClone) {
                    cloneRenderer = [[VideoMetalView alloc] initWithFrame:CGRectZero];
#ifdef WEBRTC_IOS
                    cloneRenderer.videoContentMode = UIViewContentModeScaleToFill;
#else
                    cloneRenderer.videoContentMode = kCAGravityResizeAspectFill;
#endif
                }
                
                std::shared_ptr<webrtc::VideoSinkInterface<webrtc::VideoFrame>> sink = [remoteRenderer getSink];
                std::shared_ptr<webrtc::VideoSinkInterface<webrtc::VideoFrame>> cloneSink = [cloneRenderer getSink];
                
                [queue dispatch:^{
                    __strong GroupCallThreadLocalContext *strongSelf = weakSelf;
                    if (strongSelf && strongSelf->_instance) {
                        strongSelf->_instance->addIncomingVideoOutput(endpointId.UTF8String, sink);
                        if (cloneSink) {
                            strongSelf->_instance->addIncomingVideoOutput(endpointId.UTF8String, cloneSink);
                        }
                    }
                }];
                
                completion(remoteRenderer, cloneRenderer);
            }
        });
    }
}

- (GroupCallDisposable * _Nonnull)addVideoOutputWithEndpointId:(NSString * _Nonnull)endpointId sink:(void (^_Nonnull)(CallVideoFrameData * _Nonnull))sink {
    int sinkId = _nextSinkId;
    _nextSinkId += 1;

    GroupCallVideoSink *storedSink = [[GroupCallVideoSink alloc] initWithSink:sink];
    _sinks[@(sinkId)] = storedSink;

    if (_instance) {
        _instance->addIncomingVideoOutput(endpointId.UTF8String, [storedSink sink]);
    }

    __weak GroupCallThreadLocalContext *weakSelf = self;
    id<OngoingCallThreadLocalContextQueueWebrtc> queue = _queue;
    return [[GroupCallDisposable alloc] initWithBlock:^{
        [queue dispatch:^{
            __strong GroupCallThreadLocalContext *strongSelf = weakSelf;
            if (!strongSelf) {
                return;
            }

            [strongSelf->_sinks removeObjectForKey:@(sinkId)];
        }];
    }];
}

- (void)addExternalAudioData:(NSData * _Nonnull)data {
    if (_instance) {
        std::vector<uint8_t> samples;
        samples.resize(data.length);
        [data getBytes:samples.data() length:data.length];
        _instance->addExternalAudioSamples(std::move(samples));
    }
}

- (void)getStats:(void (^ _Nonnull)(OngoingGroupCallStats * _Nonnull))completion {
    if (_instance) {
        _instance->getStats([completion](tgcalls::GroupInstanceStats stats) {
            NSMutableDictionary<NSString *,OngoingGroupCallIncomingVideoStats *> *incomingVideoStats = [[NSMutableDictionary alloc] init];

            for (const auto &it : stats.incomingVideoStats) {
                incomingVideoStats[[NSString stringWithUTF8String:it.first.c_str()]] = [[OngoingGroupCallIncomingVideoStats alloc] initWithReceivingQuality:it.second.receivingQuality availableQuality:it.second.availableQuality];
            }

            completion([[OngoingGroupCallStats alloc] initWithIncomingVideoStats:incomingVideoStats]);
        });
    }
}

- (void)activateIncomingAudio {
    if (_currentAudioDeviceModuleThread) {
        auto currentAudioDeviceModule = _currentAudioDeviceModule;
        if (currentAudioDeviceModule) {
            _currentAudioDeviceModuleThread->PostTask([currentAudioDeviceModule]() {
                ((tgcalls::WrappedAudioDeviceModule *)currentAudioDeviceModule.get())->setIsActive(true);
            });
        }
    }
}

@end

@implementation OngoingGroupCallMediaChannelDescription

- (instancetype _Nonnull)initWithType:(OngoingGroupCallMediaChannelType)type
                               peerId:(int64_t)peerId
                            audioSsrc:(uint32_t)audioSsrc
                     videoDescription:(NSString * _Nullable)videoDescription {
    self = [super init];
    if (self != nil) {
        _type = type;
        _peerId = peerId;
        _audioSsrc = audioSsrc;
        _videoDescription = videoDescription;
    }
    return self;
}

@end

@implementation OngoingGroupCallSsrcGroup

- (instancetype)initWithSemantics:(NSString * _Nonnull)semantics ssrcs:(NSArray<NSNumber *> * _Nonnull)ssrcs {
    self = [super init];
    if (self != nil) {
        _semantics = semantics;
        _ssrcs = ssrcs;
    }
    return self;
}

@end

@implementation OngoingGroupCallRequestedVideoChannel

- (instancetype)initWithAudioSsrc:(uint32_t)audioSsrc userId:(int64_t)userId endpointId:(NSString * _Nonnull)endpointId ssrcGroups:(NSArray<OngoingGroupCallSsrcGroup *> * _Nonnull)ssrcGroups minQuality:(OngoingGroupCallRequestedVideoQuality)minQuality maxQuality:(OngoingGroupCallRequestedVideoQuality)maxQuality {
    self = [super init];
    if (self != nil) {
        _audioSsrc = audioSsrc;
        _userId = userId;
        _endpointId = endpointId;
        _ssrcGroups = ssrcGroups;
        _minQuality = minQuality;
        _maxQuality = maxQuality;
    }
    return self;
}

@end

@implementation OngoingGroupCallIncomingVideoStats

- (instancetype _Nonnull)initWithReceivingQuality:(int)receivingQuality availableQuality:(int)availableQuality {
    self = [super init];
    if (self != nil) {
        _receivingQuality = receivingQuality;
        _availableQuality = availableQuality;
    }
    return self;
}

@end

@implementation OngoingGroupCallStats

- (instancetype _Nonnull)initWithIncomingVideoStats:(NSDictionary<NSString *, OngoingGroupCallIncomingVideoStats *> * _Nonnull)incomingVideoStats {
    self = [super init];
    if (self != nil) {
        _incomingVideoStats = incomingVideoStats;
    }
    return self;
}

@end
