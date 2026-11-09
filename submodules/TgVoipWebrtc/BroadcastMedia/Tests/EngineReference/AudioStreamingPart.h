// Test-only reference copy of tgcalls' AudioStreamingPart.h (tgcalls/group, removed from tgcalls in broadcast Plan 8): the
// differential tests decode the same bytes through it and through BroadcastMedia. Verbatim apart from the
// namespace, the include guards. Do not change its behaviour.

#ifndef ENGINE_REFERENCE_AUDIO_STREAMING_PART_H
#define ENGINE_REFERENCE_AUDIO_STREAMING_PART_H

#include "absl/types/optional.h"
#include <vector>
#include <string>
#include <map>
#include <stdint.h>

#include "AudioStreamingPartPersistentDecoder.h"

namespace engine_reference {

class AudioStreamingPartState;

class AudioStreamingPart {
public:
    struct StreamingPartChannel {
        uint32_t ssrc = 0;
        std::vector<int16_t> pcmData;
        int numSamples = 0;
    };
    
    explicit AudioStreamingPart(std::vector<uint8_t> &&data, std::string const &container, bool isSingleChannel);
    ~AudioStreamingPart();
    
    AudioStreamingPart(const AudioStreamingPart&) = delete;
    AudioStreamingPart(AudioStreamingPart&& other) {
        _state = other._state;
        other._state = nullptr;
    }
    AudioStreamingPart& operator=(const AudioStreamingPart&) = delete;
    AudioStreamingPart& operator=(AudioStreamingPart&&) = delete;

    std::map<std::string, int32_t> getEndpointMapping() const;
    int getRemainingMilliseconds() const;
    std::vector<StreamingPartChannel> get10msPerChannel(AudioStreamingPartPersistentDecoder &persistentDecoder);
    
private:
    AudioStreamingPartState *_state = nullptr;
};

}

#endif
