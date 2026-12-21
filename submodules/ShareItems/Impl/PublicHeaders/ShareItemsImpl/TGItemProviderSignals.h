#import <Foundation/Foundation.h>

@class SSignal;

@interface TGItemProviderSignals : NSObject

+ (NSArray<SSignal *> *)itemSignalsForInputItems:(NSArray *)inputItems;
+ (NSData *)audioWaveform:(NSURL *)url;

@end
