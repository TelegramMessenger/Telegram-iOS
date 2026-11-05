// What the SVT-AV1 encoder in tgcalls relies on, checked against the vendored library: real-time low-delay CBR
// encoding, a bitrate change without re-initialising, a keyframe on request, a resolution change at a keyframe, and
// packets made of low-overhead OBUs.

#include "svt-av1/EbSvtAv1Enc.h"

#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <vector>

static int failures = 0;

#define CHECK_TRUE(cond)                                                                   \
    do {                                                                                   \
        if (!(cond)) {                                                                     \
            std::fprintf(stderr, "%s:%d: CHECK_TRUE(%s) failed\n", __FILE__, __LINE__, #cond); \
            failures++;                                                                    \
        }                                                                                  \
    } while (0)

namespace {

struct Obu {
    int type;
    size_t payloadOffset;
    size_t payloadSize;
};

bool ReadLeb128(const uint8_t *data, size_t size, size_t &offset, uint64_t &value) {
    value = 0;
    for (int i = 0; i < 8; i++) {
        if (offset >= size) {
            return false;
        }
        uint8_t byte = data[offset++];
        value |= uint64_t(byte & 0x7f) << (i * 7);
        if (!(byte & 0x80)) {
            return true;
        }
    }
    return false;
}

// Every OBU must carry obu_has_size_field; returns false otherwise or on malformed data.
bool ParseObus(const std::vector<uint8_t> &data, std::vector<Obu> &obus) {
    size_t offset = 0;
    while (offset < data.size()) {
        uint8_t header = data[offset++];
        int type = (header >> 3) & 0xf;
        bool hasExtension = (header >> 2) & 1;
        bool hasSize = (header >> 1) & 1;
        if (!hasSize) {
            return false;
        }
        if (hasExtension) {
            offset++;
        }
        uint64_t payloadSize = 0;
        if (!ReadLeb128(data.data(), data.size(), offset, payloadSize)) {
            return false;
        }
        if (offset + payloadSize > data.size()) {
            return false;
        }
        obus.push_back(Obu{type, offset, size_t(payloadSize)});
        offset += payloadSize;
    }
    return true;
}

class BitReader {
public:
    BitReader(const uint8_t *data, size_t size) : _data(data), _size(size) {}
    uint32_t read(int bits) {
        uint32_t value = 0;
        for (int i = 0; i < bits; i++) {
            size_t byte = _position >> 3;
            int bit = 7 - int(_position & 7);
            value = (value << 1) | (byte < _size ? ((_data[byte] >> bit) & 1) : 0);
            _position++;
        }
        return value;
    }
    uint32_t readUvlc() {
        int leadingZeros = 0;
        while (leadingZeros < 32 && read(1) == 0) {
            leadingZeros++;
        }
        if (leadingZeros >= 32) {
            return UINT32_MAX;
        }
        return read(leadingZeros) + (1u << leadingZeros) - 1;
    }

private:
    const uint8_t *_data;
    size_t _size;
    size_t _position = 0;
};

// The coded maximum frame size of a sequence header OBU payload (AV1 spec 5.5.1).
bool ParseSequenceHeaderSize(const uint8_t *payload, size_t size, uint32_t &width, uint32_t &height) {
    BitReader r(payload, size);
    r.read(3); // seq_profile
    r.read(1); // still_picture
    bool reducedStillPictureHeader = r.read(1);
    if (reducedStillPictureHeader) {
        r.read(5);
    } else {
        bool timingInfoPresent = r.read(1);
        bool decoderModelInfoPresent = false;
        int bufferDelayLength = 0;
        if (timingInfoPresent) {
            r.read(32);
            r.read(32);
            if (r.read(1)) {
                r.readUvlc();
            }
            decoderModelInfoPresent = r.read(1);
            if (decoderModelInfoPresent) {
                bufferDelayLength = int(r.read(5)) + 1;
                r.read(32);
                r.read(5);
                r.read(5);
            }
        }
        bool initialDisplayDelayPresent = r.read(1);
        int operatingPoints = int(r.read(5)) + 1;
        for (int i = 0; i < operatingPoints; i++) {
            r.read(12);
            uint32_t level = r.read(5);
            if (level > 7) {
                r.read(1);
            }
            if (decoderModelInfoPresent && r.read(1)) {
                r.read(bufferDelayLength);
                r.read(bufferDelayLength);
                r.read(1);
            }
            if (initialDisplayDelayPresent && r.read(1)) {
                r.read(4);
            }
        }
    }
    int widthBits = int(r.read(4)) + 1;
    int heightBits = int(r.read(4)) + 1;
    width = r.read(widthBits) + 1;
    height = r.read(heightBits) + 1;
    return true;
}

struct Packet {
    std::vector<uint8_t> data;
    bool isKey = false;
};

class Encoder {
public:
    Encoder(uint32_t width, uint32_t height, uint32_t bitrate) {
        EbSvtAv1EncConfiguration config;
        std::memset(&config, 0, sizeof(config));
        _ok = svt_av1_enc_init_handle(&_handle, &config) == EB_ErrorNone;
        if (!_ok) {
            return;
        }
        config.source_width = width;
        config.source_height = height;
        config.frame_rate_numerator = 30;
        config.frame_rate_denominator = 1;
        config.encoder_bit_depth = 8;
        config.rtc = true;
        config.pred_structure = LOW_DELAY;
        config.rate_control_mode = SVT_AV1_RC_MODE_CBR;
        config.target_bit_rate = bitrate;
        config.intra_period_length = -1;
        config.enc_mode = 11;
        _ok = svt_av1_enc_set_parameter(_handle, &config) == EB_ErrorNone && svt_av1_enc_init(_handle) == EB_ErrorNone;
    }

    ~Encoder() {
        if (_handle) {
            svt_av1_enc_deinit(_handle);
            svt_av1_enc_deinit_handle(_handle);
        }
    }

    bool ok() const { return _ok; }

    // Encodes one synthetic frame of the given size; `events` are attached as private data.
    bool encode(int index, uint32_t width, uint32_t height, bool forceKey, EbPrivDataNode *events, Packet &packet) {
        std::vector<uint8_t> y(size_t(width) * height), u(size_t(width / 2) * (height / 2)), v(u.size());
        FillFrame(index, width, height, y, u, v);

        EbSvtIOFormat picture;
        std::memset(&picture, 0, sizeof(picture));
        picture.luma = y.data();
        picture.cb = u.data();
        picture.cr = v.data();
        picture.y_stride = width;
        picture.cb_stride = width / 2;
        picture.cr_stride = width / 2;

        EbBufferHeaderType input;
        std::memset(&input, 0, sizeof(input));
        input.size = sizeof(input);
        input.p_buffer = reinterpret_cast<uint8_t *>(&picture);
        input.n_filled_len = uint32_t(y.size() + u.size() + v.size());
        input.pts = index;
        input.pic_type = forceKey ? EB_AV1_KEY_PICTURE : EB_AV1_INVALID_PICTURE;
        input.p_app_private = events;
        if (svt_av1_enc_send_picture(_handle, &input) != EB_ErrorNone) {
            return false;
        }

        EbBufferHeaderType *output = nullptr;
        if (svt_av1_enc_get_packet(_handle, &output, 0) != EB_ErrorNone || !output) {
            return false;
        }
        packet.data.assign(output->p_buffer, output->p_buffer + output->n_filled_len);
        packet.isKey = output->pic_type == EB_AV1_KEY_PICTURE;
        svt_av1_enc_release_out_buffer(&output);
        return true;
    }

private:
    // Moving pseudo-random texture over a gradient: hard enough to compress that the rate controller has to work.
    static void FillFrame(int index, uint32_t width, uint32_t height, std::vector<uint8_t> &y, std::vector<uint8_t> &u,
                          std::vector<uint8_t> &v) {
        for (uint32_t row = 0; row < height; row++) {
            for (uint32_t col = 0; col < width; col++) {
                uint32_t x = col + uint32_t(index) * 3;
                uint32_t hash = (x * 2654435761u) ^ (row * 40503u) ^ ((x >> 3) * (row >> 3) * 97u);
                y[size_t(row) * width + col] = uint8_t(((x + row) & 0xff) / 2 + ((hash >> 13) & 0x7f));
            }
        }
        for (size_t i = 0; i < u.size(); i++) {
            u[i] = uint8_t(128 + ((i + size_t(index)) % 32));
            v[i] = uint8_t(128 - ((i * 3 + size_t(index)) % 32));
        }
    }

    EbComponentType *_handle = nullptr;
    bool _ok = false;
};

bool HasObuOfType(const Packet &packet, int type) {
    std::vector<Obu> obus;
    if (!ParseObus(packet.data, obus)) {
        return false;
    }
    for (const auto &obu : obus) {
        if (obu.type == type) {
            return true;
        }
    }
    return false;
}

double MeanBytes(const std::vector<Packet> &packets, size_t from, size_t to) {
    double total = 0;
    for (size_t i = from; i < to; i++) {
        total += double(packets[i].data.size());
    }
    return total / double(to - from);
}

constexpr int kObuSequenceHeader = 1;

void TestRtcLowDelayEncodes() {
    Encoder encoder(640, 360, 600000);
    CHECK_TRUE(encoder.ok());
    std::vector<Packet> packets;
    for (int i = 0; i < 60; i++) {
        Packet packet;
        CHECK_TRUE(encoder.encode(i, 640, 360, false, nullptr, packet));
        packets.push_back(packet);
    }
    CHECK_TRUE(packets.size() == 60);
    CHECK_TRUE(packets[0].isKey);
    for (size_t i = 1; i < packets.size(); i++) {
        CHECK_TRUE(!packets[i].isKey);
    }
}

void TestRateChangeWithoutReinit() {
    Encoder encoder(640, 360, 1200000);
    CHECK_TRUE(encoder.ok());
    std::vector<Packet> packets;
    for (int i = 0; i < 240; i++) {
        SvtAv1RateInfo rate;
        std::memset(&rate, 0, sizeof(rate));
        rate.target_bit_rate = 300000;
        EbPrivDataNode node;
        std::memset(&node, 0, sizeof(node));
        node.node_type = RATE_CHANGE_EVENT;
        node.data = &rate;
        node.size = sizeof(rate);
        Packet packet;
        CHECK_TRUE(encoder.encode(i, 640, 360, false, i == 120 ? &node : nullptr, packet));
        packets.push_back(packet);
    }
    double before = MeanBytes(packets, 60, 120);
    double after = MeanBytes(packets, 180, 240);
    std::printf("rate change: %.0f bytes/frame at 1200 kbps, %.0f at 300 kbps\n", before, after);
    CHECK_TRUE(after < 0.5 * before);
    for (size_t i = 1; i < packets.size(); i++) {
        CHECK_TRUE(!packets[i].isKey);
    }
}

void TestForcedKeyframe() {
    Encoder encoder(640, 360, 600000);
    CHECK_TRUE(encoder.ok());
    std::vector<Packet> packets;
    for (int i = 0; i < 40; i++) {
        Packet packet;
        CHECK_TRUE(encoder.encode(i, 640, 360, i == 30, nullptr, packet));
        packets.push_back(packet);
    }
    CHECK_TRUE(packets.size() == 40);
    CHECK_TRUE(packets[30].isKey);
    CHECK_TRUE(HasObuOfType(packets[30], kObuSequenceHeader));
    CHECK_TRUE(!packets[29].isKey);
    CHECK_TRUE(!packets[31].isKey);
}

// A resolution change re-initialises the encoder. SVT-AV1's on-the-fly RES_CHANGE_EVENT needs 8-aligned sizes and
// can only go down from the initial size, while WebRTC's quality scaling produces sizes such as 960x540 and 480x270 and
// steps back up. (A RES_CHANGE_EVENT to 320x180 was rejected by svt_av1_enc_send_picture, and a get_packet after a
// failed send blocks forever in low delay: never call it after a failed send.)
void TestResolutionChangeByReinit() {
    std::unique_ptr<Encoder> encoder = std::make_unique<Encoder>(640, 360, 600000);
    CHECK_TRUE(encoder->ok());
    for (int i = 0; i < 30; i++) {
        Packet packet;
        CHECK_TRUE(encoder->encode(i, 640, 360, false, nullptr, packet));
    }
    auto start = std::chrono::steady_clock::now();
    encoder.reset();
    encoder = std::make_unique<Encoder>(320, 180, 300000);
    auto elapsedMs = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count();
    std::printf("resolution change: deinit + init to 320x180 took %.1f ms\n", elapsedMs);
    CHECK_TRUE(encoder->ok());
    CHECK_TRUE(elapsedMs < 50.0);

    Packet packet;
    CHECK_TRUE(encoder->encode(30, 320, 180, false, nullptr, packet));
    CHECK_TRUE(packet.isKey);
    std::vector<Obu> obus;
    CHECK_TRUE(ParseObus(packet.data, obus));
    bool found = false;
    for (const auto &obu : obus) {
        if (obu.type == kObuSequenceHeader) {
            uint32_t width = 0, height = 0;
            CHECK_TRUE(ParseSequenceHeaderSize(packet.data.data() + obu.payloadOffset, obu.payloadSize, width, height));
            std::printf("resolution change: keyframe sequence header codes %ux%u\n", width, height);
            CHECK_TRUE(width == 320 && height == 180);
            found = true;
        }
    }
    CHECK_TRUE(found);
}

void TestPacketsAreLowOverheadObus() {
    Encoder encoder(640, 360, 600000);
    CHECK_TRUE(encoder.ok());
    for (int i = 0; i < 30; i++) {
        Packet packet;
        CHECK_TRUE(encoder.encode(i, 640, 360, false, nullptr, packet));
        std::vector<Obu> obus;
        CHECK_TRUE(ParseObus(packet.data, obus));
        CHECK_TRUE(!obus.empty());
    }
}

} // namespace

int main() {
    TestRtcLowDelayEncodes();
    TestRateChangeWithoutReinit();
    TestForcedKeyframe();
    TestResolutionChangeByReinit();
    TestPacketsAreLowOverheadObus();
    if (failures != 0) {
        std::fprintf(stderr, "%d check(s) failed\n", failures);
        return 1;
    }
    std::printf("all SVT-AV1 API checks passed\n");
    return 0;
}
