#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class FFMpegAVCodecContext;

@interface FFMpegPacket : NSObject

@property (nonatomic, readonly) int64_t pts;
@property (nonatomic, readonly) int64_t dts;
@property (nonatomic, readonly) int64_t duration;
@property (nonatomic, readonly) int32_t streamIndex;
@property (nonatomic, readonly) int32_t size;
@property (nonatomic, readonly) uint8_t *data;
@property (nonatomic, readonly) bool isKeyframe;
/// Decoded for the frames after it and never shown: the decoder gives no frame for it. What a file cut out of a longer
/// one without encoding it anew has from its keyframe to the cut.
@property (nonatomic, readonly) bool isDiscarded;

- (void *)impl;
- (int32_t)sendToDecoder:(FFMpegAVCodecContext *)codecContext;
- (void)reuse;

@end

NS_ASSUME_NONNULL_END
