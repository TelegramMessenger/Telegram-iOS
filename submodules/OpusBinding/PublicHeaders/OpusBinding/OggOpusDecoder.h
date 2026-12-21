#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// An Ogg Opus file (a voice message) decoded by libopus straight at `sampleRate` (8000, 12000, 16000, 24000 or 48000,
/// where Opus decodes natively: no 48 kHz step and no resampler), mono (two channels averaged), with the stream's
/// pre-skip and output gain applied and the end trimmed to its last granule position, as opusfile does at 48 kHz.
@interface OggOpusDecoder : NSObject

/// Float samples in -1...1 (`sampleRate` per second); nil when `data` holds no Opus stream libopus can decode (a
/// channel mapping other than family 0, a packet it refuses).
+ (NSData * _Nullable)decodeMonoFloatFromData:(NSData *)data sampleRate:(int32_t)sampleRate;

@end

NS_ASSUME_NONNULL_END
