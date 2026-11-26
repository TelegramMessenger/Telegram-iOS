#import <XCTest/XCTest.h>

#import <MtProtoKit/MTIncomingMessage.h>
#import <MtProtoKit/MTMessageTransaction.h>
#import <MtProtoKit/MTOutgoingMessage.h>
#import <MtProtoKit/MTRequest.h>
#import <MtProtoKit/MTRequestContext.h>
#import <MtProtoKit/MTRequestErrorContext.h>
#import <MtProtoKit/MTRequestMessageService.h>

#import "MTTestSupport.h"
#import "MTRpcResultMessage.h"

// `pendingRequestMetadata` (launch sync time, Part 2): on a session change the engine reports every request the new
// session will answer, which is every request the service still holds: the new session accepted it, the service resends
// it, or it has not gone out yet. A request whose answer the service processed is gone.

static const NSInteger kPendingDatacenterId = 2;

@interface MTRequestPendingTests : XCTestCase
{
    MTContext *_context;
    MTProto *_proto;
    MTRequestMessageService *_service;
}

@end

@implementation MTRequestPendingTests

- (void)setUp {
    [super setUp];
    _context = MTTestMakeContext(true);
    MTTestSetAddress(_context, kPendingDatacenterId, false);
    _proto = [[MTProto alloc] initWithContext:_context datacenterId:kPendingDatacenterId usageCalculationInfo:nil requiredAuthToken:nil authTokenMasterDatacenterId:0];
    [_proto pause];
    _service = [[MTRequestMessageService alloc] initWithContext:_context];
    [_proto addMessageService:_service];
    MTTestOnManagerQueue(^{});
}

- (void)tearDown {
    [_proto stop];
    [super tearDown];
}

- (void)addRequest:(NSString *)name messageId:(int64_t)messageId {
    MTRequest *request = [[MTRequest alloc] init];
    uint8_t body[8] = { 0x01, 0x02, 0x03, 0x04, 0, 0, 0, 0 };
    [request setPayload:[NSData dataWithBytes:body length:8] metadata:name shortMetadata:name responseParser:^id(NSData *data) {
        return data;
    }];
    request.shouldContinueExecutionWithErrorContext = ^bool(__unused MTRequestErrorContext *errorContext) {
        return true;
    };
    request.completed = ^(__unused id result, __unused MTRequestResponseInfo *info, __unused MTRpcError *error) {
    };
    [_service addRequest:request];
    MTTestOnManagerQueue(^{
        if (messageId != 0) {
            request.requestContext = [[MTRequestContext alloc] initWithMessageId:messageId messageSeqNo:1 transactionId:@(messageId) quickAckId:0];
        }
    });
}

- (void)deliverResult:(int64_t)messageId data:(NSData *)data {
    MTRpcResultMessage *result = [[MTRpcResultMessage alloc] initWithRequestMessageId:messageId data:data];
    MTIncomingMessage *message = [[MTIncomingMessage alloc] initWithMessageId:messageId + 1 seqNo:1 authKeyId:0 sessionId:0 salt:0 timestamp:0.0 size:(NSInteger)data.length body:result];
    MTTestOnManagerQueue(^{
        [self->_service mtProto:self->_proto receivedMessage:message authInfoSelector:MTDatacenterAuthInfoSelectorEphemeralMain networkType:0];
    });
}

static NSData *pendingRpcError(int32_t code, NSString *text) {
    NSMutableData *data = [[NSMutableData alloc] init];
    uint32_t constructor = 0x2144ca19;
    [data appendBytes:&constructor length:4];
    [data appendBytes:&code length:4];
    NSData *bytes = [text dataUsingEncoding:NSUTF8StringEncoding];
    uint8_t length = (uint8_t)bytes.length;
    [data appendBytes:&length length:1];
    [data appendData:bytes];
    while (data.length % 4 != 0) {
        uint8_t zero = 0;
        [data appendBytes:&zero length:1];
    }
    return data;
}

/// The server's notice, as `MTProto` hands it to the service.
- (void)serverChangedSessionWithFirstValidMessageId:(int64_t)firstValidMessageId {
    MTTestOnManagerQueue(^{
        [self->_service mtProtoServerDidChangeSession:self->_proto firstValidMessageId:firstValidMessageId otherValidMessageIds:@[]];
    });
}

- (NSArray *)pending {
    __block NSArray *result = nil;
    MTTestOnManagerQueue(^{
        result = [self->_service pendingRequestMetadata];
    });
    return result;
}

- (NSArray<NSString *> *)sentNames {
    __block MTMessageTransaction *transaction = nil;
    MTTestOnManagerQueue(^{
        transaction = [self->_service mtProtoMessageTransaction:self->_proto authInfoSelector:MTDatacenterAuthInfoSelectorEphemeralMain sessionInfo:nil scheme:nil];
    });
    NSMutableArray<NSString *> *names = [[NSMutableArray alloc] init];
    for (MTOutgoingMessage *message in transaction.messagePayload) {
        [names addObject:message.metadata];
    }
    return names;
}

- (void)testASentRequestAtOrAboveTheFirstIdIsReported {
    [self addRequest:@"accepted" messageId:4000];
    [self serverChangedSessionWithFirstValidMessageId:4000];
    XCTAssertEqualObjects([self pending], (@[@"accepted"]));
    XCTAssertEqualObjects([self sentNames], (@[]), @"the new session accepted it: not sent again");
}

- (void)testARequestBelowTheFirstIdIsReportedForItIsResent {
    [self addRequest:@"invalidated" messageId:4000];
    [self serverChangedSessionWithFirstValidMessageId:5000];
    XCTAssertEqualObjects([self pending], (@[@"invalidated"]));
    XCTAssertEqualObjects([self sentNames], (@[@"invalidated"]), @"below the first valid id: the service sends it again");
}

- (void)testAnUnsentRequestIsReported {
    [self addRequest:@"unsent" messageId:0];
    XCTAssertEqualObjects([self pending], (@[@"unsent"]));
}

- (void)testARequestWhoseAnswerWasProcessedIsNotReported {
    [self addRequest:@"answered" messageId:4000];
    [self addRequest:@"waiting" messageId:4100];
    [self deliverResult:4000 data:[NSData dataWithBytes:(uint8_t[]){ 9, 9, 9, 9 } length:4]];
    XCTAssertEqualObjects([self pending], (@[@"waiting"]));
}

- (void)testARequestWaitingOutAFloodWaitIsReported {
    [self addRequest:@"flooded" messageId:4000];
    [self deliverResult:4000 data:pendingRpcError(420, @"FLOOD_WAIT_30")];
    XCTAssertEqualObjects([self pending], (@[@"flooded"]), @"refused, not answered: it goes out again");
}

@end
