#import <XCTest/XCTest.h>

#import <MtProtoKit/MTIncomingMessage.h>
#import <MtProtoKit/MTMessageTransaction.h>
#import <MtProtoKit/MTOutgoingMessage.h>
#import <MtProtoKit/MTPreparedMessage.h>
#import <MtProtoKit/MTRequest.h>
#import <MtProtoKit/MTRequestContext.h>
#import <MtProtoKit/MTRequestErrorContext.h>
#import <MtProtoKit/MTRequestMessageService.h>
#import <MtProtoKit/MTTime.h>

#import "MTTestSupport.h"
#import "MTRpcResultMessage.h"

// What a completed request reports about how it went out (M8b's E-1): the message ids it went out under (a
// retransmit under the same message id is one) and whether the answered send carried invokeAfterMsg.

static const NSInteger kTransmissionDatacenterId = 2;

@interface MTRequestTransmissionTests : XCTestCase
{
    MTContext *_context;
    MTProto *_proto;
    MTRequestMessageService *_service;
    NSMutableDictionary<NSString *, MTRequestResponseInfo *> *_infos;
}

@end

@implementation MTRequestTransmissionTests

- (void)setUp {
    [super setUp];
    _context = MTTestMakeContext(true);
    MTTestSetAddress(_context, kTransmissionDatacenterId, false);
    _proto = [[MTProto alloc] initWithContext:_context datacenterId:kTransmissionDatacenterId usageCalculationInfo:nil requiredAuthToken:nil authTokenMasterDatacenterId:0];
    [_proto pause];
    _service = [[MTRequestMessageService alloc] initWithContext:_context];
    [_proto addMessageService:_service];
    _infos = [[NSMutableDictionary alloc] init];
    MTTestOnManagerQueue(^{});
}

- (void)tearDown {
    [_proto stop];
    [super tearDown];
}

- (MTRequest *)addRequest:(NSString *)name dependsOn:(NSString *)dependency {
    MTRequest *request = [[MTRequest alloc] init];
    uint8_t body[8] = { 0x01, 0x02, 0x03, 0x04, 0, 0, 0, 0 };
    [request setPayload:[NSData dataWithBytes:body length:8] metadata:name shortMetadata:name responseParser:^id(NSData *data) {
        return data;
    }];
    request.shouldContinueExecutionWithErrorContext = ^bool(__unused MTRequestErrorContext *errorContext) {
        return true;
    };
    if (dependency != nil) {
        request.shouldDependOnRequest = ^bool(MTRequest *other) {
            return [other.metadata isEqual:dependency];
        };
    }
    NSMutableDictionary<NSString *, MTRequestResponseInfo *> *infos = _infos;
    request.completed = ^(__unused id result, MTRequestResponseInfo *info, __unused MTRpcError *error) {
        @synchronized (infos) {
            infos[name] = info;
        }
    };
    [_service addRequest:request];
    MTTestOnManagerQueue(^{});
    return request;
}

- (MTMessageTransaction *)transaction {
    __block MTMessageTransaction *transaction = nil;
    MTTestOnManagerQueue(^{
        transaction = [self->_service mtProtoMessageTransaction:self->_proto authInfoSelector:MTDatacenterAuthInfoSelectorEphemeralMain sessionInfo:nil scheme:nil];
    });
    return transaction;
}

- (MTOutgoingMessage *)message:(NSString *)name in:(MTMessageTransaction *)transaction {
    for (MTOutgoingMessage *message in transaction.messagePayload) {
        if ([message.metadata isEqual:name]) {
            return message;
        }
    }
    return nil;
}

/// As MTProto does: each message gets its id (its dynamic decorator applied against the prepared messages of the
/// transaction), the transaction is prepared and then completed.
- (void)send:(MTMessageTransaction *)transaction messageIds:(NSDictionary<NSString *, NSNumber *> *)messageIds {
    NSMutableDictionary *prepared = [[NSMutableDictionary alloc] init];
    for (MTOutgoingMessage *message in transaction.messagePayload) {
        NSNumber *messageId = messageIds[(NSString *)message.metadata];
        if (messageId != nil) {
            prepared[message.internalId] = [[MTPreparedMessage alloc] initWithData:message.data messageId:messageId.longLongValue seqNo:1 salt:0 requiresConfirmation:true hasHighPriority:false];
        }
    }
    for (MTOutgoingMessage *message in transaction.messagePayload) {
        MTPreparedMessage *own = prepared[message.internalId];
        if (own != nil && message.dynamicDecorator != nil) {
            NSData *data = message.dynamicDecorator(own.messageId, own.data, prepared);
            prepared[message.internalId] = [[MTPreparedMessage alloc] initWithData:data messageId:own.messageId seqNo:own.seqNo salt:0 requiresConfirmation:true hasHighPriority:false];
        }
    }
    NSMutableDictionary *transactionIds = [[NSMutableDictionary alloc] init];
    for (id internalId in prepared) {
        transactionIds[internalId] = @(1);
    }
    MTTestOnManagerQueue(^{
        transaction.prepared(prepared);
        transaction.completion(transactionIds, prepared, @{});
    });
}

- (void)deliverResult:(int64_t)messageId {
    NSData *data = [NSData dataWithBytes:(uint8_t[]){ 9, 9, 9, 9 } length:4];
    MTRpcResultMessage *result = [[MTRpcResultMessage alloc] initWithRequestMessageId:messageId data:data];
    MTIncomingMessage *message = [[MTIncomingMessage alloc] initWithMessageId:messageId + 1 seqNo:1 authKeyId:0 sessionId:0 salt:0 timestamp:0.0 size:(NSInteger)data.length body:result];
    MTTestOnManagerQueue(^{
        [self->_service mtProto:self->_proto receivedMessage:message authInfoSelector:MTDatacenterAuthInfoSelectorEphemeralMain networkType:0];
    });
}

- (MTRequestResponseInfo *)info:(NSString *)name {
    @synchronized (_infos) {
        return _infos[name];
    }
}

- (void)testAnAnsweredRequestWentOutOnce {
    [self addRequest:@"a" dependsOn:nil];
    [self send:[self transaction] messageIds:@{@"a": @(5000)}];
    [self deliverResult:5000];
    XCTAssertEqual([self info:@"a"].transmissions, 1);
    XCTAssertFalse([self info:@"a"].sentAfterDependency);
}

- (void)testATransportFailureCountsASecondTransmission {
    [self addRequest:@"a" dependsOn:nil];
    [self send:[self transaction] messageIds:@{@"a": @(5000)}];
    MTTestOnManagerQueue(^{
        [self->_service mtProtoAllTransactionsMayHaveFailed:self->_proto];
    });
    MTMessageTransaction *again = [self transaction];
    XCTAssertNotNil([self message:@"a" in:again], @"goes again under a new message id");
    [self send:again messageIds:@{@"a": @(5008)}];
    [self deliverResult:5008];
    XCTAssertEqual([self info:@"a"].transmissions, 2);
}

- (void)testASameIdRetransmitCountsOnce {
    [self addRequest:@"a" dependsOn:nil];
    MTMessageTransaction *transaction = [self transaction];
    [self send:transaction messageIds:@{@"a": @(5000)}];
    [self send:transaction messageIds:@{@"a": @(5000)}];
    [self deliverResult:5000];
    XCTAssertEqual([self info:@"a"].transmissions, 1);
}

- (void)testADependentInTheSameTransactionIsChained {
    [self addRequest:@"state" dependsOn:nil];
    [self addRequest:@"page" dependsOn:@"state"];
    MTMessageTransaction *transaction = [self transaction];
    XCTAssertNotNil([self message:@"page" in:transaction].dynamicDecorator, @"chained at preparation");
    [self send:transaction messageIds:@{@"state": @(5000), @"page": @(5004)}];
    [self deliverResult:5000];
    [self deliverResult:5004];
    XCTAssertEqual([self info:@"page"].transmissions, 1);
    XCTAssertTrue([self info:@"page"].sentAfterDependency);
    XCTAssertFalse([self info:@"state"].sentAfterDependency);
}

- (void)testADependentOfASentRequestIsChained {
    [self addRequest:@"state" dependsOn:nil];
    [self send:[self transaction] messageIds:@{@"state": @(5000)}];
    [self addRequest:@"page" dependsOn:@"state"];
    MTMessageTransaction *transaction = [self transaction];
    XCTAssertNil([self message:@"page" in:transaction].dynamicDecorator, @"chained when decorated");
    [self send:transaction messageIds:@{@"page": @(5004)}];
    [self deliverResult:5004];
    XCTAssertTrue([self info:@"page"].sentAfterDependency);
}

- (void)testADependentOfAHeldRequestIsUnchained {
    MTRequest *state = [self addRequest:@"state" dependsOn:nil];
    MTTestOnManagerQueue(^{
        MTRequestErrorContext *errorContext = [[MTRequestErrorContext alloc] init];
        errorContext.minimalExecuteTime = MTAbsoluteSystemTime() + 30.0;
        state.errorContext = errorContext;
    });
    [self addRequest:@"page" dependsOn:@"state"];
    MTMessageTransaction *transaction = [self transaction];
    XCTAssertNil([self message:@"state" in:transaction], @"held by its flood wait");
    [self send:transaction messageIds:@{@"page": @(5004)}];
    [self deliverResult:5004];
    XCTAssertEqual([self info:@"page"].transmissions, 1);
    XCTAssertFalse([self info:@"page"].sentAfterDependency);
}

@end
