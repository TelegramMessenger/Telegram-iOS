#import <MtProtoKit/MTRequest.h>

#import <MtProtoKit/MTRpcError.h>

#import <os/lock.h>
#import <libkern/OSAtomic.h>

@implementation MTRequestResponseInfo

- (instancetype)initWithNetworkType:(int32_t)networkType timestamp:(double)timestamp duration:(double)duration {
    return [self initWithNetworkType:networkType timestamp:timestamp duration:duration transmissions:1 answeredMessageId:0 chainedToMessageId:0];
}

- (instancetype)initWithNetworkType:(int32_t)networkType timestamp:(double)timestamp duration:(double)duration transmissions:(int32_t)transmissions answeredMessageId:(int64_t)answeredMessageId chainedToMessageId:(int64_t)chainedToMessageId {
    self = [super init];
    if (self != nil) {
        _networkType = networkType;
        _timestamp = timestamp;
        _duration = duration;
        _transmissions = transmissions;
        _answeredMessageId = answeredMessageId;
        _chainedToMessageId = chainedToMessageId;
    }
    return self;
}

@end

@interface MTRequestInternalId : NSObject <NSCopying>
{
    NSUInteger _value;
}

@end

@implementation MTRequestInternalId

- (instancetype)init
{
    self = [super init];
    if (self != nil)
    {
        static int32_t nextValue = 1;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        _value = OSAtomicIncrement32(&nextValue);
#pragma clang diagnostic pop
    }
    return self;
}

- (BOOL)isEqual:(id)object
{
    return [object isKindOfClass:[MTRequestInternalId class]] && ((MTRequestInternalId *)object)->_value == _value;
}

- (NSUInteger)hash
{
    return _value;
}

- (instancetype)copyWithZone:(NSZone *)__unused zone
{
    MTRequestInternalId *another = [[MTRequestInternalId alloc] init];
    if (another != nil)
        another->_value = _value;
    return another;
}

@end

@implementation MTRequest
{
    /// Message id -> the message id its `invokeAfterMsg` named (0 for none), or NSNull once noted with two.
    NSMutableDictionary<NSNumber *, id> *_chainTargets;
}

- (void)noteMessageId:(int64_t)messageId chainedToMessageId:(int64_t)chainedToMessageId {
    if (messageId == 0) {
        return;
    }
    if (_chainTargets == nil) {
        _chainTargets = [[NSMutableDictionary alloc] init];
    }
    id noted = _chainTargets[@(messageId)];
    if (noted == nil) {
        _chainTargets[@(messageId)] = @(chainedToMessageId);
    } else if (![noted isEqual:@(chainedToMessageId)]) {
        _chainTargets[@(messageId)] = [NSNull null];
    }
}

- (int64_t)chainedToMessageIdForMessageId:(int64_t)messageId {
    id noted = _chainTargets[@(messageId)];
    if ([noted isKindOfClass:[NSNumber class]]) {
        return [(NSNumber *)noted longLongValue];
    }
    return 0;
}

- (bool)scanNeedsTimeoutTimer {
    return _needsTimeoutTimer;
}

- (MTRequestErrorContext *)scanErrorContext {
    return _errorContext;
}

- (id)scanInternalId {
    return _internalId;
}

- (instancetype)init
{
    self = [super init];
    if (self != nil)
    {
        _internalId = [[MTRequestInternalId alloc] init];
        _dependsOnPasswordEntry = true;
    }
    return self;
}

- (void)setPayload:(NSData *)payload metadata:(id)metadata shortMetadata:(id)shortMetadata responseParser:(id (^)(NSData *))responseParser
{
    _payload = payload;
    _metadata = metadata;
    _shortMetadata = shortMetadata;
    _responseParser = [responseParser copy];
}

@end
