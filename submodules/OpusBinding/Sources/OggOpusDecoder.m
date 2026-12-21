#import "OggOpusDecoder.h"
#import "opusfile/opusfile.h"

@implementation OggOpusDecoder

+ (NSData * _Nullable)decodeMonoFloatFromData:(NSData *)data sampleRate:(int32_t)sampleRate {
    if (!(sampleRate == 8000 || sampleRate == 12000 || sampleRate == 16000 || sampleRate == 24000 || sampleRate == 48000)) {
        return nil;
    }
    if (data.length == 0) {
        return nil;
    }
    ogg_sync_state sync;
    if (ogg_sync_init(&sync) != 0) {
        return nil;
    }
    char *buffer = ogg_sync_buffer(&sync, (long)data.length);
    if (buffer == NULL) {
        ogg_sync_clear(&sync);
        return nil;
    }
    memcpy(buffer, data.bytes, data.length);
    ogg_sync_wrote(&sync, (long)data.length);

    ogg_stream_state stream;
    bool streamOpen = false;
    OpusDecoder *decoder = NULL;
    int channels = 0;
    int preSkip = 0;
    float gain = 1.0f;
    int headerPackets = 0;
    ogg_int64_t lastGranule = -1;
    bool failed = false;
    // 120 ms, the longest Opus packet, at `sampleRate`, for two channels
    const int maxFrames = sampleRate * 120 / 1000;
    float *pcm = malloc(sizeof(float) * (size_t)maxFrames * 2);
    NSMutableData *output = [[NSMutableData alloc] initWithCapacity:data.length * 24];

    ogg_page page;
    ogg_packet packet;
    while (!failed && ogg_sync_pageout(&sync, &page) == 1) {
        if (!streamOpen) {
            if (!ogg_page_bos(&page)) {
                // past the beginning pages, and no Opus stream among them
                break;
            }
            ogg_stream_state candidate;
            if (ogg_stream_init(&candidate, ogg_page_serialno(&page)) != 0) {
                failed = true;
                break;
            }
            ogg_stream_pagein(&candidate, &page);
            ogg_packet first;
            if (ogg_stream_packetpeek(&candidate, &first) == 1 && first.bytes >= 19 && memcmp(first.packet, "OpusHead", 8) == 0) {
                stream = candidate;
                streamOpen = true;
            } else {
                ogg_stream_clear(&candidate);
                continue;
            }
        } else {
            if (ogg_page_serialno(&page) != stream.serialno) {
                continue;
            }
            if (ogg_stream_pagein(&stream, &page) != 0) {
                failed = true;
                break;
            }
        }
        if (headerPackets >= 2 && ogg_page_granulepos(&page) >= 0) {
            lastGranule = ogg_page_granulepos(&page);
        }
        while (!failed && ogg_stream_packetout(&stream, &packet) == 1) {
            if (headerPackets == 0) {
                // OpusHead: version, channels, pre-skip (48 kHz samples), input rate, output gain (Q7.8 dB), mapping
                const unsigned char *head = packet.packet;
                channels = head[9];
                preSkip = head[10] | (head[11] << 8);
                int16_t gainQ8 = (int16_t)(head[16] | (head[17] << 8));
                int mapping = head[18];
                if (mapping != 0 || channels < 1 || channels > 2) {
                    failed = true;
                    break;
                }
                gain = powf(10.0f, (float)gainQ8 / (20.0f * 256.0f));
                int error = OPUS_OK;
                decoder = opus_decoder_create(sampleRate, channels, &error);
                if (decoder == NULL || error != OPUS_OK) {
                    failed = true;
                    break;
                }
                headerPackets = 1;
                continue;
            }
            if (headerPackets == 1) {
                // OpusTags
                headerPackets = 2;
                continue;
            }
            int frames = opus_decode_float(decoder, packet.packet, (opus_int32)packet.bytes, pcm, maxFrames, 0);
            if (frames < 0) {
                failed = true;
                break;
            }
            float mono[frames > 0 ? frames : 1];
            for (int i = 0; i < frames; i++) {
                float value = channels == 2 ? 0.5f * (pcm[2 * i] + pcm[2 * i + 1]) : pcm[i];
                mono[i] = value * gain;
            }
            [output appendBytes:mono length:sizeof(float) * (size_t)frames];
        }
        if (headerPackets >= 2 && ogg_page_granulepos(&page) >= 0) {
            lastGranule = ogg_page_granulepos(&page);
        }
    }

    free(pcm);
    if (decoder != NULL) {
        opus_decoder_destroy(decoder);
    }
    if (streamOpen) {
        ogg_stream_clear(&stream);
    }
    ogg_sync_clear(&sync);
    if (failed || headerPackets < 2) {
        return nil;
    }

    // the pre-skip's samples go, and the end past the last granule (the encoder's padding), as opusfile trims them
    NSUInteger decoded = output.length / sizeof(float);
    NSUInteger skip = (NSUInteger)((int64_t)preSkip * sampleRate / 48000);
    NSUInteger end = decoded;
    if (lastGranule >= preSkip) {
        NSUInteger total = (NSUInteger)((lastGranule - preSkip) * sampleRate / 48000);
        end = MIN(decoded, skip + total);
    }
    if (skip >= end) {
        return nil;
    }
    return [output subdataWithRange:NSMakeRange(skip * sizeof(float), (end - skip) * sizeof(float))];
}

@end
