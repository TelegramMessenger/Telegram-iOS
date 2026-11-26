// libopus is built with DRED (Deep REDundancy, format version 12 = Opus 1.6.x) for the group-call design
// (docs/superpowers/specs/2026-11-26-opus-dred-group-calls-design.md), and without its neural weights
// (USE_WEIGHTS_FILE): DRED and the deep concealment work only once the weights blob (:opus_dnn_weights, written by
// libopus's dnn/write_lpcnet_weights.c) is handed to each encoder, decoder and DRED decoder (OPUS_SET_DNN_BLOB).
// The blob stays owned by the caller: the models point into it.
//
//   ./build-input/bazel-9.2.0-darwin-arm64 test //third-party/opus:opus_dred_smoke_test --test_output=errors

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <opus/opus.h>

static int g_failures = 0;

#define CHECK_TRUE(cond)                                                \
    do {                                                                \
        if (!(cond)) {                                                  \
            printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);      \
            g_failures++;                                               \
        }                                                               \
    } while (0)

enum { kSampleRate = 48000, kFrameSamples = kSampleRate / 1000 * 60, kSeconds = 2 };

// The blob libopus 1.6.1 writes for its DRED, PLC, FARGAN and PitchDNN models (no OSCE). Another size means another
// set of models: the library and the blob must come from the same Opus.
enum { kExpectedBlobSize = 1998208 };

static unsigned char *g_blob = NULL;
static long g_blobSize = 0;

static void loadBlob(const char *path) {
    FILE *file = fopen(path, "rb");
    CHECK_TRUE(file != NULL);
    if (!file) {
        return;
    }
    fseek(file, 0, SEEK_END);
    g_blobSize = ftell(file);
    fseek(file, 0, SEEK_SET);
    g_blob = (unsigned char *)malloc((size_t)g_blobSize);
    CHECK_TRUE(fread(g_blob, 1, (size_t)g_blobSize, file) == (size_t)g_blobSize);
    fclose(file);
}

// Voiced test signal: a 120 Hz pulse train through a 2-pole resonator at 700 Hz (r = 0.97), scaled by 900 and
// amplitude-modulated at 4 Hz. A pure tone is no substitute: libopus puts DRED in few packets of a sine.
static void makeVoicedSignal(opus_int16 *out, int samples) {
    const double pi = 3.14159265358979323846;
    const double r = 0.97;
    const double w = 2.0 * pi * 700.0 / kSampleRate;
    double y1 = 0.0, y2 = 0.0;
    for (int i = 0; i < samples; i++) {
        const double t = (double)i / kSampleRate;
        const double x = (i % (kSampleRate / 120) == 0) ? 1.0 : 0.0;
        const double y = x + 2.0 * r * cos(w) * y1 - r * r * y2;
        y2 = y1;
        y1 = y;
        double s = y * 900.0 * (0.55 + 0.45 * sin(2.0 * pi * 4.0 * t));
        if (s > 32767.0) s = 32767.0;
        if (s < -32768.0) s = -32768.0;
        out[i] = (opus_int16)s;
    }
}

static OpusEncoder *makeDredEncoder(int withBlob) {
    int error = 0;
    OpusEncoder *encoder = opus_encoder_create(kSampleRate, 1, OPUS_APPLICATION_VOIP, &error);
    CHECK_TRUE(error == OPUS_OK && encoder != NULL);
    if (!encoder) {
        return NULL;
    }
    opus_encoder_ctl(encoder, OPUS_SET_BITRATE(40000));
    opus_encoder_ctl(encoder, OPUS_SET_INBAND_FEC(0));
    opus_encoder_ctl(encoder, OPUS_SET_PACKET_LOSS_PERC(25));
    opus_encoder_ctl(encoder, OPUS_SET_COMPLEXITY(5));
    if (withBlob) {
        CHECK_TRUE(opus_encoder_ctl(encoder, OPUS_SET_DNN_BLOB(g_blob, (opus_int32)g_blobSize)) == OPUS_OK);
    }
    CHECK_TRUE(opus_encoder_ctl(encoder, OPUS_SET_DRED_DURATION(100)) == OPUS_OK);
    return encoder;
}

// Encodes 2 s of the voiced signal and returns the last packet's length (its bytes in `packet`).
static opus_int32 encodeTwoSeconds(OpusEncoder *encoder, unsigned char *packet, opus_int32 capacity) {
    static opus_int16 pcm[kSampleRate * kSeconds];
    makeVoicedSignal(pcm, kSampleRate * kSeconds);
    opus_int32 length = 0;
    for (int offset = 0; offset + kFrameSamples <= kSampleRate * kSeconds; offset += kFrameSamples) {
        length = opus_encode(encoder, pcm + offset, kFrameSamples, packet, capacity);
        CHECK_TRUE(length > 0);
    }
    return length;
}

// Samples of DRED the packet reaches back, parsed by a DRED decoder that has the weights.
static int dredReach(const unsigned char *packet, opus_int32 length) {
    int error = 0;
    OpusDREDDecoder *dredDecoder = opus_dred_decoder_create(&error);
    OpusDRED *dred = opus_dred_alloc(&error);
    int reach = 0;
    if (dredDecoder && dred && g_blob) {
        CHECK_TRUE(opus_dred_decoder_ctl(dredDecoder, OPUS_SET_DNN_BLOB(g_blob, (opus_int32)g_blobSize)) == OPUS_OK);
        int dredEnd = 0;
        reach = opus_dred_parse(dredDecoder, dred, packet, length, kSampleRate, kSampleRate, &dredEnd, 0);
    }
    if (dred) {
        opus_dred_free(dred);
    }
    if (dredDecoder) {
        opus_dred_decoder_destroy(dredDecoder);
    }
    return reach > 0 ? reach : 0;
}

static void testVersionIs161(void) {
    CHECK_TRUE(strstr(opus_get_version_string(), "1.6.1") != NULL);
}

static void testTheBlobIsLibopus161s(void) {
    printf("weights blob: %ld bytes\n", g_blobSize);
    CHECK_TRUE(g_blobSize == kExpectedBlobSize);
    CHECK_TRUE(g_blob != NULL && g_blobSize > 4 && memcmp(g_blob, "DNNw", 4) == 0);
}

static void testWithTheBlobPacketsCarryDred(void) {
    OpusEncoder *encoder = makeDredEncoder(1);
    if (!encoder) {
        return;
    }
    unsigned char packet[1500];
    const opus_int32 length = encodeTwoSeconds(encoder, packet, (opus_int32)sizeof(packet));
    const int reach = dredReach(packet, length);
    printf("with the blob: last packet %d bytes, DRED reach %d samples\n", (int)length, reach);
    CHECK_TRUE(reach > 9600);

    // A reset keeps the model; it clears the DRED duration (libopus keeps it among the state it zeroes), so that is
    // set again, as WebRTC's encoder does whenever it recreates an encoder.
    CHECK_TRUE(opus_encoder_ctl(encoder, OPUS_RESET_STATE) == OPUS_OK);
    CHECK_TRUE(opus_encoder_ctl(encoder, OPUS_SET_DRED_DURATION(100)) == OPUS_OK);
    const opus_int32 afterReset = encodeTwoSeconds(encoder, packet, (opus_int32)sizeof(packet));
    CHECK_TRUE(dredReach(packet, afterReset) > 9600);
    opus_encoder_destroy(encoder);
}

// Without the blob DRED is requested but nothing is sent, and nothing breaks.
static void testWithoutTheBlobNoDred(void) {
    OpusEncoder *encoder = makeDredEncoder(0);
    if (!encoder) {
        return;
    }
    unsigned char packet[1500];
    const opus_int32 length = encodeTwoSeconds(encoder, packet, (opus_int32)sizeof(packet));
    const int reach = dredReach(packet, length);
    printf("without the blob: last packet %d bytes, DRED reach %d samples\n", (int)length, reach);
    CHECK_TRUE(reach == 0);
    opus_encoder_destroy(encoder);
}

// A decoder at complexity 5 (deep concealment) decodes and conceals with or without the weights.
static void testDecoderConcealsWithAndWithoutTheBlob(void) {
    OpusEncoder *encoder = makeDredEncoder(1);
    if (!encoder) {
        return;
    }
    unsigned char packet[1500];
    const opus_int32 length = encodeTwoSeconds(encoder, packet, (opus_int32)sizeof(packet));
    opus_encoder_destroy(encoder);
    for (int withBlob = 0; withBlob <= 1; withBlob++) {
        int error = 0;
        OpusDecoder *decoder = opus_decoder_create(kSampleRate, 1, &error);
        CHECK_TRUE(decoder != NULL);
        if (!decoder) {
            continue;
        }
        opus_decoder_ctl(decoder, OPUS_SET_COMPLEXITY(5));
        if (withBlob) {
            CHECK_TRUE(opus_decoder_ctl(decoder, OPUS_SET_DNN_BLOB(g_blob, (opus_int32)g_blobSize)) == OPUS_OK);
        }
        static opus_int16 out[kFrameSamples * 2];
        CHECK_TRUE(opus_decode(decoder, packet, length, out, kFrameSamples * 2, 0) == kFrameSamples);
        for (int i = 0; i < 10; i++) {
            CHECK_TRUE(opus_decode(decoder, NULL, 0, out, kFrameSamples, 0) == kFrameSamples);
        }
        opus_decoder_destroy(decoder);
    }
}

int main(int argc, char **argv) {
    printf("%s\n", opus_get_version_string());
    CHECK_TRUE(argc > 1);
    if (argc > 1) {
        loadBlob(argv[1]);
    }
    testVersionIs161();
    testTheBlobIsLibopus161s();
    if (g_blob) {
        testWithTheBlobPacketsCarryDred();
        testWithoutTheBlobNoDred();
        testDecoderConcealsWithAndWithoutTheBlob();
    }
    free(g_blob);
    if (g_failures != 0) {
        printf("%d failure(s)\n", g_failures);
        return 1;
    }
    printf("OK\n");
    return 0;
}
