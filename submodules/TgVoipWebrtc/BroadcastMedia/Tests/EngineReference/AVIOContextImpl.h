// Test-only reference copy of tgcalls' AVIOContextImpl.h (tgcalls/group, removed from tgcalls in broadcast Plan 8): the
// differential tests decode the same bytes through it and through BroadcastMedia. Verbatim apart from the
// namespace, the include guards. Do not change its behaviour.

#ifndef ENGINE_REFERENCE_AVIOCONTEXTIMPL_H
#define ENGINE_REFERENCE_AVIOCONTEXTIMPL_H

#include "absl/types/optional.h"
#include <vector>
#include <stdint.h>

#include "api/video/video_frame.h"
#include "absl/types/optional.h"

// Fix build on Windows - this should appear before FFmpeg timestamp include.
#define _USE_MATH_DEFINES
#include <math.h>

extern "C" {
#include <libavutil/timestamp.h>
#include <libavformat/avformat.h>
#include <libavcodec/avcodec.h>
}

namespace engine_reference {

class AVIOContextImpl {
public:
    AVIOContextImpl(std::vector<uint8_t> &&fileData);
    ~AVIOContextImpl();

    AVIOContext *getContext() const;

public:
    std::vector<uint8_t> _fileData;
    int _fileReadPosition = 0;

    std::vector<uint8_t> _buffer;
    AVIOContext *_context = nullptr;
};

}

#endif
