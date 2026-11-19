// Test-only reference copy of tgcalls' AudioStreamingPartPersistentDecoder.h (tgcalls/group, removed from tgcalls in broadcast Plan 8): the
// differential tests decode the same bytes through it and through BroadcastMedia. Verbatim apart from the
// namespace, the include guards. Do not change its behaviour.

#ifndef ENGINE_REFERENCE_AUDIO_STREAMING_PART_PERSISTENT_DECODER_H
#define ENGINE_REFERENCE_AUDIO_STREAMING_PART_PERSISTENT_DECODER_H

#include "absl/types/optional.h"
#include <vector>
#include <string>
#include <map>
#include <stdint.h>

// Fix build on Windows - this should appear before FFmpeg timestamp include.
#define _USE_MATH_DEFINES
#include <math.h>

extern "C" {
#include <libavutil/timestamp.h>
#include <libavformat/avformat.h>
#include <libavcodec/avcodec.h>
}

namespace engine_reference {

class AudioStreamingPartPersistentDecoderState;

class WrappedCodecParameters {
public:
    WrappedCodecParameters(AVCodecParameters const *codecParameters);
    ~WrappedCodecParameters();

    bool isEqual(AVCodecParameters const *other);

private:
    AVCodecParameters *_value = nullptr;
};

class AudioStreamingPartPersistentDecoder {
public:
    AudioStreamingPartPersistentDecoder();
    ~AudioStreamingPartPersistentDecoder();

    int decode(AVCodecParameters const *codecParameters, AVRational timeBase, AVPacket &packet, AVFrame *frame);

private:
    void maybeReset(AVCodecParameters const *codecParameters, AVRational timeBase);

private:
    AudioStreamingPartPersistentDecoderState *_state = nullptr;
};

}

#endif
