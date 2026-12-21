#import <NetworkPrimitives/MTKeychain.h>

@implementation MTDeprecated

+ (void)performWithObjCTry:(dispatch_block_t)block {
    @try { block(); } @catch (NSException *exception) {}
}

+ (id)unarchiveDeprecatedWithData:(NSData *)data {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    @try {
        return [NSKeyedUnarchiver unarchiveObjectWithData:data];
    } @catch(NSException *e) {
        return nil;
    }
#pragma clang diagnostic pop
}

@end
