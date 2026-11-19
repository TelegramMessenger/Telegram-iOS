

#import <Foundation/Foundation.h>

@class MTRequestContext;
@class MTRequestErrorContext;
@class MTRpcError;

@interface MTRequestResponseInfo : NSObject

@property (nonatomic, readonly) int32_t networkType;
@property (nonatomic, readonly) double timestamp;
@property (nonatomic, readonly) double duration;
/// The message ids the request went out under (a message sent again under the same id counts once): more than
/// one means the server may have run it more than once.
@property (nonatomic, readonly) int32_t transmissions;
/// The message id the answer is for: the send whose execution the answer is. 0 when unknown.
@property (nonatomic, readonly) int64_t answeredMessageId;
/// The message id the answered send's `invokeAfterMsg` named (`shouldDependOnRequest`): the server ran the request
/// after that message's execution. 0 when it carried none, or when its message id went out with two different chains.
@property (nonatomic, readonly) int64_t chainedToMessageId;

/// One transmission, not chained.
- (instancetype)initWithNetworkType:(int32_t)networkType timestamp:(double)timestamp duration:(double)duration;
- (instancetype)initWithNetworkType:(int32_t)networkType timestamp:(double)timestamp duration:(double)duration transmissions:(int32_t)transmissions answeredMessageId:(int64_t)answeredMessageId chainedToMessageId:(int64_t)chainedToMessageId;

@end

@interface MTRequest : NSObject

@property (nonatomic, strong, readonly) id internalId;

@property (nonatomic, strong, readonly) NSData *payload;
@property (nonatomic, strong, readonly) id metadata;
@property (nonatomic, strong, readonly) id shortMetadata;
@property (nonatomic, strong, readonly) id (^responseParser)(NSData *);

@property (nonatomic, strong) NSArray *decorators;
@property (nonatomic) int32_t transactionResetStateVersion;
@property (nonatomic, strong) MTRequestContext *requestContext;
@property (nonatomic, strong) MTRequestErrorContext *errorContext;
/// The request went out under a message id and the server may have run it; cleared when the server
/// answers it with an error after which it goes again. Kept when its message id is forgotten (a
/// transaction that may have failed, a session change), for a handover (`handOverRequests:`).
@property (nonatomic, direct) bool mayHaveReachedServer;
/// The message ids the request went out under: a prepared message of it under an id other than the last one
/// counts (`MTRequestResponseInfo.transmissions`).
@property (nonatomic) int32_t transmissions;
@property (nonatomic) int64_t lastTransmittedMessageId;
@property (nonatomic) bool hasHighPriority;
@property (nonatomic) bool dependsOnPasswordEntry;
@property (nonatomic) bool passthroughPasswordEntryError;
@property (nonatomic) bool needsTimeoutTimer;
@property (nonatomic) int32_t expectedResponseSize;

/// Notes the message id a send of the request was prepared under and the message id its `invokeAfterMsg` named (0
/// for none): added at once for a dependency that has a message id, or by the message's dynamic decorator for one
/// prepared in the same transaction. A message id noted again with another target (prepared again after its
/// dependency's message id changed; the server may have run either content) reports none.
- (void)noteMessageId:(int64_t)messageId chainedToMessageId:(int64_t)chainedToMessageId;
/// The message id the send under `messageId` was chained to: 0 when none, unknown, or noted with two targets.
- (int64_t)chainedToMessageIdForMessageId:(int64_t)messageId;

@property (nonatomic, copy) void (^completed)(id result, MTRequestResponseInfo *info, MTRpcError *error);
@property (nonatomic, copy) void (^progressUpdated)(float progress, NSUInteger packetLength);
@property (nonatomic, copy) void (^acknowledgementReceived)();

@property (nonatomic, copy) bool (^shouldContinueExecutionWithErrorContext)(MTRequestErrorContext *errorContext);
@property (nonatomic, copy) bool (^shouldDependOnRequest)(MTRequest *anotherRequest);

- (bool)scanNeedsTimeoutTimer __attribute__((objc_direct));
- (MTRequestErrorContext *)scanErrorContext __attribute__((objc_direct));
- (id)scanInternalId __attribute__((objc_direct));

- (void)setPayload:(NSData *)payload metadata:(id)metadata shortMetadata:(id)shortMetadata responseParser:(id (^)(NSData *))responseParser;

@end
