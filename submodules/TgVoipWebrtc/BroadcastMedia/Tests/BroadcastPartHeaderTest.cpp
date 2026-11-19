// Host test for the broadcast part header parser (a port of the engine's VideoStreamingPart header reading,
// Tests/EngineReference/VideoStreamingPart.cpp).
// Run: ./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TgVoipWebrtc:broadcast_part_header_test --test_output=errors

#include "BroadcastPartHeader.h"
#include "BroadcastPartTestWriter.h"

#include <TgVoipWebrtc/BroadcastMediaC.h>

#include <cstdio>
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

using broadcast_media::parsePartHeader;
using broadcast_media_test::PartSpec;
using broadcast_media_test::writePart;

std::vector<uint8_t> slice(size_t size = 100) {
    std::vector<uint8_t> result(size);
    for (size_t i = 0; i < size; i++) {
        result[i] = (uint8_t)(i * 7 + 3);
    }
    return result;
}

size_t roundUp(size_t value, size_t multiple) {
    return (value + multiple - 1) / multiple * multiple;
}

void TestParsesTheTestbenchLayout() {
    const auto part = writePart(PartSpec(), slice());
    const auto header = parsePartHeader(part.data(), part.size());
    CHECK_TRUE(header.has_value());
    if (!header) {
        return;
    }
    CHECK_TRUE(header->container == "mp4");
    CHECK_TRUE(header->endpointId == "ep-1");
    CHECK_TRUE(header->rotation == 0);
    CHECK_TRUE(header->sliceOffset == 36);
    CHECK_TRUE(header->sliceSize == part.size() - 36);
}

void TestStringPadding() {
    for (size_t length = 0; length <= 7; length++) {
        PartSpec spec;
        spec.endpointId = std::string(length, 'e');
        const auto part = writePart(spec, slice());
        const auto header = parsePartHeader(part.data(), part.size());
        CHECK_TRUE(header.has_value());
        if (header) {
            CHECK_TRUE(header->endpointId == spec.endpointId);
            CHECK_TRUE(header->sliceOffset == 28 + roundUp(length + 1, 4));
        }
    }
}

void TestLongString() {
    PartSpec spec;
    spec.endpointId = std::string(300, 'x');
    size_t headerSize = 0;
    const auto part = writePart(spec, slice(), &headerSize);
    const auto header = parsePartHeader(part.data(), part.size());
    CHECK_TRUE(header.has_value());
    if (header) {
        CHECK_TRUE(header->endpointId == spec.endpointId);
        CHECK_TRUE(header->sliceOffset == 28 + roundUp(300, 4) + 4);
        CHECK_TRUE(header->sliceOffset == headerSize);
    }
}

void TestTheOffsetCountsFromTheHeaderEnd() {
    PartSpec spec;
    spec.offset = 10;
    size_t headerSize = 0;
    const auto part = writePart(spec, slice(), &headerSize);
    const auto header = parsePartHeader(part.data(), part.size());
    CHECK_TRUE(header.has_value());
    if (header) {
        CHECK_TRUE(header->sliceOffset == headerSize + 10);
        CHECK_TRUE(header->sliceSize == part.size() - headerSize - 10);
    }
}

void TestReadsOnlyTheFirstEvent() {
    PartSpec spec;
    spec.eventCount = 2;
    size_t headerSize = 0;
    const auto part = writePart(spec, slice(), &headerSize);
    const auto header = parsePartHeader(part.data(), part.size());
    CHECK_TRUE(header.has_value());
    if (header) {
        CHECK_TRUE(header->endpointId == "ep-1");
        CHECK_TRUE(header->sliceOffset == headerSize);
        CHECK_TRUE(header->sliceOffset + header->sliceSize == part.size());
    }
}

void TestKeepsTheRotation() {
    PartSpec spec;
    spec.rotation = 90;
    const auto part = writePart(spec, slice());
    const auto header = parsePartHeader(part.data(), part.size());
    CHECK_TRUE(header.has_value() && header->rotation == 90);
}

void TestRejects() {
    {
        PartSpec spec;
        spec.signature = 0xa12e810c;
        const auto part = writePart(spec, slice());
        CHECK_TRUE(!parsePartHeader(part.data(), part.size()).has_value());
    }
    for (int32_t count : {0, -1}) {
        PartSpec spec;
        spec.eventCount = count;
        const auto part = writePart(spec, slice());
        CHECK_TRUE(!parsePartHeader(part.data(), part.size()).has_value());
    }
    {
        PartSpec spec;
        spec.offset = -1;
        const auto part = writePart(spec, slice());
        CHECK_TRUE(!parsePartHeader(part.data(), part.size()).has_value());
    }
    {
        PartSpec spec;
        spec.offset = 100;
        const auto part = writePart(spec, slice(100));
        CHECK_TRUE(!parsePartHeader(part.data(), part.size()).has_value());
        spec.offset = 99;
        const auto shorter = writePart(spec, slice(100));
        CHECK_TRUE(parsePartHeader(shorter.data(), shorter.size()).has_value());
    }
    {
        // Every prefix shorter than the header, copied so reading past it would be a heap overflow under ASan.
        size_t headerSize = 0;
        const auto part = writePart(PartSpec(), slice(), &headerSize);
        for (size_t length = 0; length <= headerSize; length++) {
            std::vector<uint8_t> prefix(part.begin(), part.begin() + length);
            CHECK_TRUE(!parsePartHeader(prefix.data(), prefix.size()).has_value());
        }
    }
}

void TestTheCApiPointsIntoTheData() {
    const auto part = writePart(PartSpec(), slice());
    BroadcastPartHeaderInfo info = {};
    CHECK_TRUE(BroadcastPartHeaderParse(part.data(), part.size(), &info));
    CHECK_TRUE(std::string((const char *)part.data() + info.containerOffset, info.containerLength) == "mp4");
    CHECK_TRUE(std::string((const char *)part.data() + info.endpointOffset, info.endpointLength) == "ep-1");
    CHECK_TRUE(info.sliceOffset == 36);
    CHECK_TRUE(info.sliceSize == part.size() - 36);
    const std::vector<uint8_t> garbage(10, 0);
    CHECK_TRUE(!BroadcastPartHeaderParse(garbage.data(), garbage.size(), &info));
}

} // namespace

int main() {
    TestParsesTheTestbenchLayout();
    TestStringPadding();
    TestLongString();
    TestTheOffsetCountsFromTheHeaderEnd();
    TestReadsOnlyTheFirstEvent();
    TestKeepsTheRotation();
    TestRejects();
    TestTheCApiPointsIntoTheData();
    if (g_failures != 0) {
        std::printf("%d failure(s)\n", g_failures);
        return 1;
    }
    std::printf("all broadcast part header tests passed\n");
    return 0;
}
