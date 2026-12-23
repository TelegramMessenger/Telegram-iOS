#ifndef BROADCAST_MEDIA_OGG_OPUS_TEST_WRITER_H
#define BROADCAST_MEDIA_OGG_OPUS_TEST_WRITER_H

// Test-only: writes a one-second listener-audio part the way the testbench's emulated server does
// (tgcalls/tools/go_sfu/broadcast_ogg.go): one mono Opus stream per channel in an Ogg stream with channel mapping family
// 255, the channel -> ssrc map and the video endpoints as OpusTags comments. Unlike the server it can put channel map
// updates anywhere in the part, as the real server does when speakers change channels.

#include <opus/opus_multistream.h>

#include <cstdint>
#include <cstdio>
#include <map>
#include <string>
#include <vector>

namespace broadcast_media_test {

struct ChannelUpdate {
    int32_t frameIndex = 0;
    int32_t channelId = 0;
    uint32_t ssrc = 0;
};

struct OggOpusPartSpec {
    // channels[c]: 48 000 samples of channel c.
    std::vector<std::vector<int16_t>> channels;
    std::vector<ChannelUpdate> updates;
    bool writeChannelMap = true;
    // Video endpoints by ACTIVE_MASK bit.
    std::map<int, std::string> videoEndpoints;
    // When set, ENDPOINTS is written as given (to make its count disagree with the mask).
    bool overrideEndpoints = false;
    std::string endpointsOverride;
};

inline std::string base64(std::vector<uint8_t> const &data) {
    static const char *alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    std::string out;
    size_t i = 0;
    while (i + 2 < data.size()) {
        const uint32_t value = ((uint32_t)data[i] << 16) | ((uint32_t)data[i + 1] << 8) | data[i + 2];
        out.push_back(alphabet[(value >> 18) & 63]);
        out.push_back(alphabet[(value >> 12) & 63]);
        out.push_back(alphabet[(value >> 6) & 63]);
        out.push_back(alphabet[value & 63]);
        i += 3;
    }
    if (i + 1 == data.size()) {
        const uint32_t value = (uint32_t)data[i] << 16;
        out.push_back(alphabet[(value >> 18) & 63]);
        out.push_back(alphabet[(value >> 12) & 63]);
        out += "==";
    } else if (i + 2 == data.size()) {
        const uint32_t value = ((uint32_t)data[i] << 16) | ((uint32_t)data[i + 1] << 8);
        out.push_back(alphabet[(value >> 18) & 63]);
        out.push_back(alphabet[(value >> 12) & 63]);
        out.push_back(alphabet[(value >> 6) & 63]);
        out += "=";
    }
    return out;
}

inline void appendLE32(std::vector<uint8_t> &out, uint32_t value) {
    for (int i = 0; i < 4; i++) {
        out.push_back((uint8_t)((value >> (8 * i)) & 0xff));
    }
}

inline void appendLE16(std::vector<uint8_t> &out, uint16_t value) {
    out.push_back((uint8_t)(value & 0xff));
    out.push_back((uint8_t)(value >> 8));
}

// RFC 3533's page checksum: CRC-32, polynomial 0x04c11db7, initial value 0, unreflected.
inline uint32_t oggCRC(std::vector<uint8_t> const &data) {
    static uint32_t table[256];
    static bool ready = false;
    if (!ready) {
        for (uint32_t i = 0; i < 256; i++) {
            uint32_t crc = i << 24;
            for (int j = 0; j < 8; j++) {
                crc = (crc & 0x80000000) ? ((crc << 1) ^ 0x04c11db7) : (crc << 1);
            }
            table[i] = crc;
        }
        ready = true;
    }
    uint32_t crc = 0;
    for (uint8_t byte : data) {
        crc = (crc << 8) ^ table[((crc >> 24) ^ byte) & 0xff];
    }
    return crc;
}

inline void appendOggPage(std::vector<uint8_t> &out, uint8_t headerType, uint64_t granule, uint32_t sequence, std::vector<uint8_t> const &packet) {
    std::vector<uint8_t> segments;
    size_t remaining = packet.size();
    while (remaining >= 255) {
        segments.push_back(255);
        remaining -= 255;
    }
    segments.push_back((uint8_t)remaining);
    std::vector<uint8_t> page = {'O', 'g', 'g', 'S', 0, headerType};
    for (int i = 0; i < 8; i++) {
        page.push_back((uint8_t)((granule >> (8 * i)) & 0xff));
    }
    appendLE32(page, 0x54474253);
    appendLE32(page, sequence);
    appendLE32(page, 0);
    page.push_back((uint8_t)segments.size());
    page.insert(page.end(), segments.begin(), segments.end());
    page.insert(page.end(), packet.begin(), packet.end());
    const uint32_t crc = oggCRC(page);
    for (int i = 0; i < 4; i++) {
        page[22 + i] = (uint8_t)((crc >> (8 * i)) & 0xff);
    }
    out.insert(out.end(), page.begin(), page.end());
}

// libavcodec/vorbis_data.c's ff_vorbis_channel_layout_offsets, as broadcast_ogg.go copies it.
inline int vorbisChannelLayoutOffset(int channels, int channel) {
    static const int offsets[8][8] = {
        {0},
        {0, 1},
        {0, 2, 1},
        {0, 1, 2, 3},
        {0, 2, 1, 3, 4},
        {0, 2, 1, 5, 3, 4},
        {0, 2, 1, 6, 5, 3, 4},
        {0, 2, 1, 7, 5, 6, 3, 4},
    };
    return offsets[channels - 1][channel];
}

inline std::vector<uint8_t> opusHead(int channels) {
    std::vector<uint8_t> head = {'O', 'p', 'u', 's', 'H', 'e', 'a', 'd', 1, (uint8_t)channels};
    appendLE16(head, 0);
    appendLE32(head, 48000);
    appendLE16(head, 0);
    head.push_back(255);
    head.push_back((uint8_t)channels);
    head.push_back(0);
    // Undoes the Vorbis-to-FFmpeg reorder FFmpeg's libopus wrapper applies to 3-8 channels, so that decoder output
    // channel c is stream c (broadcast_ogg.go's opusHead).
    std::vector<uint8_t> mapping((size_t)channels);
    for (int c = 0; c < channels; c++) {
        if (channels > 2) {
            mapping[(size_t)vorbisChannelLayoutOffset(channels, c)] = (uint8_t)c;
        } else {
            mapping[(size_t)c] = (uint8_t)c;
        }
    }
    head.insert(head.end(), mapping.begin(), mapping.end());
    return head;
}

inline std::vector<uint8_t> opusTags(OggOpusPartSpec const &spec) {
    std::vector<std::string> comments;
    if (spec.writeChannelMap) {
        std::vector<uint8_t> meta;
        appendLE32(meta, (uint32_t)spec.channels.size());
        appendLE32(meta, (uint32_t)spec.updates.size());
        for (auto const &update : spec.updates) {
            appendLE32(meta, (uint32_t)update.frameIndex);
            appendLE32(meta, (uint32_t)update.channelId);
            appendLE32(meta, update.ssrc);
        }
        comments.push_back("TG_META=" + base64(meta));
    }
    uint32_t mask = 0;
    std::string endpoints;
    for (auto const &it : spec.videoEndpoints) {
        mask |= 1u << it.first;
        if (!endpoints.empty()) {
            endpoints += " ";
        }
        endpoints += it.second;
    }
    comments.push_back("ACTIVE_MASK=" + std::to_string(mask));
    comments.push_back("ENDPOINTS=" + (spec.overrideEndpoints ? spec.endpointsOverride : endpoints));
    const std::string vendor = "broadcast-media-test";
    std::vector<uint8_t> tags = {'O', 'p', 'u', 's', 'T', 'a', 'g', 's'};
    appendLE32(tags, (uint32_t)vendor.size());
    tags.insert(tags.end(), vendor.begin(), vendor.end());
    appendLE32(tags, (uint32_t)comments.size());
    for (auto const &comment : comments) {
        appendLE32(tags, (uint32_t)comment.size());
        tags.insert(tags.end(), comment.begin(), comment.end());
    }
    return tags;
}

// Fifty 20 ms multistream packets, one per page after the two header pages.
inline std::vector<uint8_t> writeOggOpusPart(OggOpusPartSpec const &spec) {
    const int channels = (int)spec.channels.size();
    std::vector<unsigned char> mapping((size_t)channels);
    for (int c = 0; c < channels; c++) {
        mapping[(size_t)c] = (unsigned char)c;
    }
    int error = 0;
    OpusMSEncoder *encoder = opus_multistream_encoder_create(48000, channels, channels, 0, mapping.data(), OPUS_APPLICATION_AUDIO, &error);
    if (!encoder || error != OPUS_OK) {
        std::printf("opus_multistream_encoder_create failed: %d\n", error);
        return {};
    }
    std::vector<uint8_t> out;
    appendOggPage(out, 0x02, 0, 0, opusHead(channels));
    appendOggPage(out, 0, 0, 1, opusTags(spec));
    std::vector<int16_t> interleaved((size_t)(960 * channels));
    std::vector<unsigned char> packet(4000 * (size_t)channels);
    for (int slot = 0; slot < 50; slot++) {
        for (int i = 0; i < 960; i++) {
            for (int c = 0; c < channels; c++) {
                interleaved[(size_t)(i * channels + c)] = spec.channels[(size_t)c][(size_t)(slot * 960 + i)];
            }
        }
        const int length = opus_multistream_encode(encoder, interleaved.data(), 960, packet.data(), (opus_int32)packet.size());
        if (length < 0) {
            std::printf("opus_multistream_encode failed: %d\n", length);
            opus_multistream_encoder_destroy(encoder);
            return {};
        }
        std::vector<uint8_t> bytes(packet.begin(), packet.begin() + length);
        appendOggPage(out, slot == 49 ? 0x04 : 0, (uint64_t)((slot + 1) * 960), (uint32_t)(slot + 2), bytes);
    }
    opus_multistream_encoder_destroy(encoder);
    return out;
}

} // namespace broadcast_media_test

#endif
