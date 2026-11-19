#ifndef BROADCAST_MEDIA_PART_TEST_WRITER_H
#define BROADCAST_MEDIA_PART_TEST_WRITER_H

// Test-only: writes the part header the engine's VideoStreamingPart (Tests/EngineReference/) reads, in the layout of
// the testbench server's
// wrapVideoPart (tgcalls/tools/go_sfu/broadcast_fixtures.go), with every field settable.

#include <cstdint>
#include <string>
#include <vector>

namespace broadcast_media_test {

inline void appendInt32(std::vector<uint8_t> &out, int32_t value) {
    for (int i = 0; i < 4; i++) {
        out.push_back((uint8_t)(((uint32_t)value >> (8 * i)) & 0xff));
    }
}

// A TL string: a length byte and padding to 4 for lengths below 254, else 254, a 3-byte length and padding to 4.
inline void appendTLString(std::vector<uint8_t> &out, std::string const &value) {
    const size_t length = value.size();
    size_t written = 0;
    if (length < 254) {
        out.push_back((uint8_t)length);
        written = 1;
    } else {
        out.push_back(254);
        out.push_back((uint8_t)(length & 0xff));
        out.push_back((uint8_t)((length >> 8) & 0xff));
        out.push_back((uint8_t)((length >> 16) & 0xff));
        written = 4;
    }
    out.insert(out.end(), value.begin(), value.end());
    written += length;
    while (written % 4 != 0) {
        out.push_back(0);
        written++;
    }
}

struct PartSpec {
    uint32_t signature = 0xa12e810d;
    std::string container = "mp4";
    std::string endpointId = "ep-1";
    int32_t eventCount = 1;
    int32_t offset = 0;
    int32_t rotation = 0;
};

// The header followed by `slice`. With eventCount > 1 the extra events follow the first (offset 0, endpoint "extra").
inline std::vector<uint8_t> writePart(PartSpec const &spec, std::vector<uint8_t> const &slice, size_t *headerSize = nullptr) {
    std::vector<uint8_t> out;
    appendInt32(out, (int32_t)spec.signature);
    appendTLString(out, spec.container);
    appendInt32(out, 0);
    appendInt32(out, spec.eventCount);
    appendInt32(out, spec.offset);
    appendTLString(out, spec.endpointId);
    appendInt32(out, spec.rotation);
    appendInt32(out, 0);
    if (headerSize) {
        *headerSize = out.size();
    }
    for (int32_t i = 1; i < spec.eventCount; i++) {
        appendInt32(out, 0);
        appendTLString(out, "extra");
        appendInt32(out, 0);
        appendInt32(out, 0);
    }
    out.insert(out.end(), slice.begin(), slice.end());
    return out;
}

} // namespace broadcast_media_test

#endif
