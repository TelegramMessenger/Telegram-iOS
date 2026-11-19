// Host test for the broadcast video decoder: every codec the vendored FFmpeg decodes, the engine's frame choice, and
// software frames identical to the engine's own VideoStreamingPart (its test-only copy, Tests/EngineReference/).
// Fixtures: Tests/fixtures/make-video-fixtures.sh.
// Run: ./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TgVoipWebrtc:broadcast_video_decoder_test --test_output=errors

#include "BroadcastPartTestWriter.h"
#include "BroadcastVideoDecoder.h"

#include <TgVoipWebrtc/BroadcastMediaC.h>

#include "EngineReference/VideoStreamingPart.h"

#include "api/video/i420_buffer.h"

#include <cmath>
#include <cstdio>
#include <fstream>
#include <iterator>
#include <set>
#include <string>
#include <vector>

namespace {

int g_failures = 0;

#define CHECK_TRUE(cond)                                                  \
    do {                                                                  \
        if (!(cond)) {                                                    \
            std::printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);   \
            g_failures++;                                                 \
        }                                                                 \
    } while (0)

using broadcast_media::VideoDecoder;
using broadcast_media::VideoFrame;
using broadcast_media::VideoPart;
using broadcast_media_test::PartSpec;
using broadcast_media_test::writePart;

std::vector<uint8_t> fixture(std::string const &name) {
    std::ifstream file("submodules/TgVoipWebrtc/BroadcastMedia/Tests/fixtures/" + name + ".mp4", std::ios::binary);
    std::vector<uint8_t> data((std::istreambuf_iterator<char>(file)), std::istreambuf_iterator<char>());
    if (data.empty()) {
        std::printf("fixture %s missing\n", name.c_str());
        g_failures++;
    }
    return data;
}

std::vector<uint8_t> part(std::string const &name, int32_t rotation = 0) {
    PartSpec spec;
    spec.rotation = rotation;
    return writePart(spec, fixture(name));
}

// Frame indices over [0, 1.1] s at 1/60 s steps, in the order first seen.
std::vector<int> indicesOverTheSecond(VideoPart &videoPart, std::vector<double> *pts = nullptr, bool *hardware = nullptr) {
    std::vector<int> indices;
    for (int step = 0; step <= 66; step++) {
        VideoFrame const *frame = videoPart.frameAt((double)step / 60.0);
        if (!frame) {
            continue;
        }
        if (indices.empty() || indices.back() != frame->index) {
            indices.push_back(frame->index);
            if (pts) {
                pts->push_back(frame->pts);
            }
            if (hardware) {
                *hardware = frame->pixelBuffer != nullptr;
            }
        }
    }
    return indices;
}

double lumaMean(VideoFrame const &frame) {
    double sum = 0.0;
    if (frame.pixelBuffer) {
        CVPixelBufferLockBaseAddress(frame.pixelBuffer, kCVPixelBufferLock_ReadOnly);
        const uint8_t *base = (const uint8_t *)CVPixelBufferGetBaseAddressOfPlane(frame.pixelBuffer, 0);
        const size_t stride = CVPixelBufferGetBytesPerRowOfPlane(frame.pixelBuffer, 0);
        for (int row = 0; row < frame.height; row++) {
            for (int column = 0; column < frame.width; column++) {
                sum += base[(size_t)row * stride + (size_t)column];
            }
        }
        CVPixelBufferUnlockBaseAddress(frame.pixelBuffer, kCVPixelBufferLock_ReadOnly);
    } else {
        for (int row = 0; row < frame.height; row++) {
            for (int column = 0; column < frame.width; column++) {
                sum += frame.y[(size_t)row * (size_t)frame.strideY + (size_t)column];
            }
        }
    }
    return sum / (double)(frame.width * frame.height);
}

void TestDecodesEveryCodec() {
    for (std::string const name : {"h264", "hevc", "vp9", "av1"}) {
        auto decoder = std::make_shared<VideoDecoder>(true);
        const auto bytes = part(name);
        auto videoPart = VideoPart::open(decoder, bytes.data(), bytes.size());
        CHECK_TRUE(videoPart != nullptr);
        if (!videoPart) {
            std::printf("  %s did not open\n", name.c_str());
            continue;
        }
        CHECK_TRUE(videoPart->endpointId() == "ep-1");
        std::vector<double> pts;
        bool hardware = false;
        const auto indices = indicesOverTheSecond(*videoPart, &pts, &hardware);
        std::printf("%s: %zu frames, %s\n", name.c_str(), indices.size(), hardware ? "pixel buffer" : "I420");
        CHECK_TRUE(indices.size() == 30);
        bool ordered = true;
        for (size_t i = 0; i < indices.size(); i++) {
            if (indices[i] != (int)i || std::fabs(pts[i] - (double)i / 30.0) > 0.001) {
                ordered = false;
            }
        }
        if (!ordered) {
            std::printf("  %s frames out of order or off time\n", name.c_str());
            CHECK_TRUE(false);
        }
        VideoFrame const *frame = videoPart->frameAt(0.5);
        CHECK_TRUE(frame && frame->width == 320 && frame->height == 180);
        if (name == "h264") {
            CHECK_TRUE(hardware);
        }
        if (name == "vp9") {
            CHECK_TRUE(!hardware);
        }
    }
}

// The engine: VideoStreamingPart over the same bytes; the frame it picks at `seconds`.
struct EngineFrame {
    int index = -1;
    std::vector<uint8_t> y, u, v;
};

EngineFrame engineFrameAt(engine_reference::VideoStreamingPart &enginePart, engine_reference::VideoStreamingSharedState &state, double seconds) {
    EngineFrame result;
    const auto frame = enginePart.getFrameAtRelativeTimestamp(&state, seconds);
    if (!frame) {
        return result;
    }
    result.index = frame->index;
    const auto i420 = frame->frame.video_frame_buffer()->ToI420();
    const int width = i420->width();
    const int height = i420->height();
    for (int row = 0; row < height; row++) {
        result.y.insert(result.y.end(), i420->DataY() + row * i420->StrideY(), i420->DataY() + row * i420->StrideY() + width);
    }
    for (int row = 0; row < (height + 1) / 2; row++) {
        result.u.insert(result.u.end(), i420->DataU() + row * i420->StrideU(), i420->DataU() + row * i420->StrideU() + (width + 1) / 2);
        result.v.insert(result.v.end(), i420->DataV() + row * i420->StrideV(), i420->DataV() + row * i420->StrideV() + (width + 1) / 2);
    }
    return result;
}

void TestSoftwareMatchesTheEngine() {
    const auto bytes = part("h264");
    engine_reference::VideoStreamingSharedState engineState;
    engine_reference::VideoStreamingPart enginePart(std::vector<uint8_t>(bytes), engine_reference::VideoStreamingPart::ContentType::Video);
    auto decoder = std::make_shared<VideoDecoder>(false);
    auto videoPart = VideoPart::open(decoder, bytes.data(), bytes.size());
    CHECK_TRUE(videoPart != nullptr);
    if (!videoPart) {
        return;
    }
    int compared = 0;
    for (int step = 0; step < 30; step++) {
        const double seconds = (double)step / 30.0 + 0.001;
        const auto engine = engineFrameAt(enginePart, engineState, seconds);
        VideoFrame const *frame = videoPart->frameAt(seconds);
        CHECK_TRUE(frame != nullptr && engine.index >= 0);
        if (!frame || engine.index < 0) {
            continue;
        }
        CHECK_TRUE(frame->pixelBuffer == nullptr);
        if (frame->index != engine.index || frame->y != engine.y || frame->u != engine.u || frame->v != engine.v) {
            std::printf("  frame at %.3f s differs from the engine's (ours %d, engine %d)\n", seconds, frame->index, engine.index);
            CHECK_TRUE(false);
            break;
        }
        compared++;
    }
    CHECK_TRUE(compared == 30);
}

void TestFrameAtFollowsTheEngine() {
    const auto bytes = part("h264");
    engine_reference::VideoStreamingSharedState engineState;
    engine_reference::VideoStreamingPart enginePart(std::vector<uint8_t>(bytes), engine_reference::VideoStreamingPart::ContentType::Video);
    auto decoder = std::make_shared<VideoDecoder>(false);
    auto videoPart = VideoPart::open(decoder, bytes.data(), bytes.size());
    CHECK_TRUE(videoPart != nullptr);
    if (!videoPart) {
        return;
    }
    for (double seconds : {-0.1, 0.0, 0.0333, 0.034, 0.5, 0.99, 2.0}) {
        const auto engine = engineFrameAt(enginePart, engineState, seconds);
        VideoFrame const *frame = videoPart->frameAt(seconds);
        const int ours = frame ? frame->index : -1;
        if (ours != engine.index) {
            std::printf("  at %.4f s: ours %d, engine %d\n", seconds, ours, engine.index);
            CHECK_TRUE(false);
        }
    }
}

void TestHardwareMatchesSoftware() {
    const auto bytes = part("h264");
    auto hardwareDecoder = std::make_shared<VideoDecoder>(true);
    auto softwareDecoder = std::make_shared<VideoDecoder>(false);
    auto hardwarePart = VideoPart::open(hardwareDecoder, bytes.data(), bytes.size());
    auto softwarePart = VideoPart::open(softwareDecoder, bytes.data(), bytes.size());
    CHECK_TRUE(hardwarePart && softwarePart);
    if (!hardwarePart || !softwarePart) {
        return;
    }
    for (int step = 0; step < 30; step++) {
        const double seconds = (double)step / 30.0 + 0.001;
        VideoFrame const *hardware = hardwarePart->frameAt(seconds);
        VideoFrame const *software = softwarePart->frameAt(seconds);
        CHECK_TRUE(hardware && software && hardware->pixelBuffer && !software->pixelBuffer);
        if (!hardware || !software || !hardware->pixelBuffer) {
            return;
        }
        const double difference = std::fabs(lumaMean(*hardware) - lumaMean(*software));
        if (difference > 2.0) {
            std::printf("  frame %d: luma means differ by %.2f\n", hardware->index, difference);
            CHECK_TRUE(false);
            return;
        }
    }
}

void TestKeepsTheDecoderAcrossParts() {
    auto decoder = std::make_shared<VideoDecoder>(true);
    for (int index = 0; index < 2; index++) {
        const auto bytes = part("h264");
        auto videoPart = VideoPart::open(decoder, bytes.data(), bytes.size());
        CHECK_TRUE(videoPart != nullptr);
        if (videoPart) {
            CHECK_TRUE(indicesOverTheSecond(*videoPart).size() == 30);
        }
    }
    CHECK_TRUE(decoder->codecCreations() == 1);
    const auto larger = part("h264_360");
    auto videoPart = VideoPart::open(decoder, larger.data(), larger.size());
    CHECK_TRUE(videoPart != nullptr);
    if (videoPart) {
        CHECK_TRUE(indicesOverTheSecond(*videoPart).size() == 30);
        VideoFrame const *frame = videoPart->frameAt(0.5);
        CHECK_TRUE(frame && frame->width == 640 && frame->height == 360);
    }
    CHECK_TRUE(decoder->codecCreations() == 2);
}

// A part whose codec cannot be set up (MPEG-4 Part 2: the vendored FFmpeg has no decoder for it) must not take the
// codec from under the part that is playing.
void TestAFailedPartLeavesThePlayingOneWorking() {
    auto decoder = std::make_shared<VideoDecoder>(true);
    const auto playingBytes = part("h264");
    auto playing = VideoPart::open(decoder, playingBytes.data(), playingBytes.size());
    CHECK_TRUE(playing != nullptr);
    if (!playing) {
        return;
    }
    CHECK_TRUE(playing->frameAt(0.0) != nullptr);
    const auto failingBytes = part("mpeg4");
    auto failing = VideoPart::open(decoder, failingBytes.data(), failingBytes.size());
    CHECK_TRUE(failing != nullptr);
    if (failing) {
        CHECK_TRUE(failing->frameAt(0.0) == nullptr);
    }
    // The playing part goes on: no crash, and it still has frames to show.
    CHECK_TRUE(playing->frameAt(0.5) != nullptr);
    CHECK_TRUE(playing->frameAt(1.0) != nullptr);
}

void TestCarriesTheRotation() {
    const auto bytes = part("h264", 90);
    auto videoPart = VideoPart::open(std::make_shared<VideoDecoder>(true), bytes.data(), bytes.size());
    CHECK_TRUE(videoPart != nullptr);
    if (videoPart) {
        VideoFrame const *frame = videoPart->frameAt(0.0);
        CHECK_TRUE(frame && frame->rotation == 90);
    }
}

void TestCorruptPartsDoNotCrash() {
    const auto slice = fixture("h264");
    for (double fraction : {0.1, 0.5, 0.9}) {
        const std::vector<uint8_t> cut(slice.begin(), slice.begin() + (long)((double)slice.size() * fraction));
        const auto bytes = writePart(PartSpec(), cut);
        auto videoPart = VideoPart::open(std::make_shared<VideoDecoder>(true), bytes.data(), bytes.size());
        if (videoPart) {
            indicesOverTheSecond(*videoPart);
        }
    }
    for (int i = 0; i < 20; i++) {
        auto flipped = slice;
        flipped[(size_t)(i * 7919 + 31) % flipped.size()] ^= 0x5a;
        const auto bytes = writePart(PartSpec(), flipped);
        auto videoPart = VideoPart::open(std::make_shared<VideoDecoder>(i % 2 == 0), bytes.data(), bytes.size());
        if (videoPart) {
            indicesOverTheSecond(*videoPart);
        }
    }
    PartSpec spec;
    spec.container = "nosuch";
    const auto unknown = writePart(spec, slice);
    CHECK_TRUE(VideoPart::open(std::make_shared<VideoDecoder>(true), unknown.data(), unknown.size()) == nullptr);
    const std::vector<uint8_t> garbage(64, 0x13);
    CHECK_TRUE(VideoPart::open(std::make_shared<VideoDecoder>(true), garbage.data(), garbage.size()) == nullptr);
}

void TestTheCApi() {
    const auto bytes = part("h264", 180);
    BroadcastVideoDecoderRef decoder = BroadcastVideoDecoderCreate(false);
    BroadcastVideoPartRef videoPart = BroadcastVideoPartOpen(decoder, bytes.data(), bytes.size());
    CHECK_TRUE(videoPart != nullptr);
    // The part keeps the decoder alive.
    BroadcastVideoDecoderRelease(decoder);
    if (!videoPart) {
        return;
    }
    BroadcastVideoFrame frame = {};
    CHECK_TRUE(BroadcastVideoPartFrameAt(videoPart, 0.5, &frame));
    CHECK_TRUE(frame.index == 15);
    CHECK_TRUE(frame.width == 320 && frame.height == 180 && frame.rotation == 180);
    CHECK_TRUE(frame.pixelBuffer == nullptr && frame.y && frame.u && frame.v);
    CHECK_TRUE(frame.strideY == 320 && frame.strideU == 160 && frame.strideV == 160);
    BroadcastVideoPartRelease(videoPart);
    BroadcastVideoDecoderRef other = BroadcastVideoDecoderCreate(true);
    const std::vector<uint8_t> garbage(64, 0x13);
    CHECK_TRUE(BroadcastVideoPartOpen(other, garbage.data(), garbage.size()) == nullptr);
    BroadcastVideoDecoderRelease(other);
}

} // namespace

int main() {
    TestDecodesEveryCodec();
    TestSoftwareMatchesTheEngine();
    TestFrameAtFollowsTheEngine();
    TestHardwareMatchesSoftware();
    TestKeepsTheDecoderAcrossParts();
    TestAFailedPartLeavesThePlayingOneWorking();
    TestCarriesTheRotation();
    TestCorruptPartsDoNotCrash();
    TestTheCApi();
    if (g_failures != 0) {
        std::printf("%d failure(s)\n", g_failures);
        return 1;
    }
    std::printf("all broadcast video decoder tests passed\n");
    return 0;
}
