#import <XCTest/XCTest.h>

#import <MtProtoKit/MTIncomingMessage.h>
#import <MtProtoKit/MTRequest.h>
#import <MtProtoKit/MTRequestContext.h>
#import <MtProtoKit/MTRequestErrorContext.h>
#import <MtProtoKit/MTRequestMessageService.h>
#import <MtProtoKit/MTRpcError.h>

#import "MTTestSupport.h"
#import "MTRpcResultMessage.h"

// SIM binding (India): a frozen session's requests are answered 401 SIM_BIND_REQUIRED. That is not a lost
// authorization: it must reach the request as an ordinary error and never the delegate, whose answer is a logout on the
// main connection and dropping the token on a worker.

static const NSInteger kSimBindDatacenterId = 2;

@interface MTSimBindRequiredDelegate : NSObject <MTRequestMessageServiceDelegate>

@property (nonatomic) NSInteger authorizationRequiredCount;

@end

@implementation MTSimBindRequiredDelegate

- (void)requestMessageServiceAuthorizationRequired:(MTRequestMessageService *)__unused requestMessageService {
    self.authorizationRequiredCount += 1;
}

@end

@interface MTSimBindRequiredTests : XCTestCase
{
    MTContext *_context;
    MTProto *_proto;
    MTRequestMessageService *_service;
    MTSimBindRequiredDelegate *_delegate;
    NSMutableArray<MTRpcError *> *_errors;
    NSInteger _completedCount;
}

@end

@implementation MTSimBindRequiredTests

- (void)setUp {
    [super setUp];
    _context = MTTestMakeContext(true);
    MTTestSetAddress(_context, kSimBindDatacenterId, false);
    _proto = [[MTProto alloc] initWithContext:_context datacenterId:kSimBindDatacenterId usageCalculationInfo:nil requiredAuthToken:nil authTokenMasterDatacenterId:0];
    [_proto pause];
    _service = [[MTRequestMessageService alloc] initWithContext:_context];
    _delegate = [[MTSimBindRequiredDelegate alloc] init];
    _service.delegate = _delegate;
    [_proto addMessageService:_service];
    _errors = [[NSMutableArray alloc] init];
    _completedCount = 0;
    MTTestOnManagerQueue(^{});
}

- (void)tearDown {
    [_proto stop];
    [super tearDown];
}

- (void)addRequestWithMessageId:(int64_t)messageId {
    [self addRequestWithMessageId:messageId shouldContinueExecution:nil];
}

- (void)addRequestWithMessageId:(int64_t)messageId shouldContinueExecution:(bool (^)(MTRequestErrorContext *))shouldContinueExecution {
    MTRequest *request = [[MTRequest alloc] init];
    request.shouldContinueExecutionWithErrorContext = shouldContinueExecution;
    uint8_t body[8] = { 0x01, 0x02, 0x03, 0x04, 0, 0, 0, 0 };
    [request setPayload:[NSData dataWithBytes:body length:8] metadata:@"request" shortMetadata:@"request" responseParser:^id(NSData *data) {
        return data;
    }];
    __weak MTSimBindRequiredTests *weakSelf = self;
    request.completed = ^(__unused id result, __unused MTRequestResponseInfo *info, MTRpcError *error) {
        MTSimBindRequiredTests *strongSelf = weakSelf;
        if (strongSelf == nil) {
            return;
        }
        strongSelf->_completedCount += 1;
        if (error != nil) {
            [strongSelf->_errors addObject:error];
        }
    };
    [_service addRequest:request];
    MTTestOnManagerQueue(^{
        request.requestContext = [[MTRequestContext alloc] initWithMessageId:messageId messageSeqNo:1 transactionId:@(messageId) quickAckId:0];
    });
}

- (void)deliverResult:(int64_t)messageId data:(NSData *)data {
    MTRpcResultMessage *result = [[MTRpcResultMessage alloc] initWithRequestMessageId:messageId data:data];
    MTIncomingMessage *message = [[MTIncomingMessage alloc] initWithMessageId:messageId + 1 seqNo:1 authKeyId:0 sessionId:0 salt:0 timestamp:0.0 size:(NSInteger)data.length body:result];
    MTTestOnManagerQueue(^{
        [self->_service mtProto:self->_proto receivedMessage:message authInfoSelector:MTDatacenterAuthInfoSelectorEphemeralMain networkType:0];
    });
}

static NSData *simBindRpcError(int32_t code, NSString *text) {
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

- (void)testSimBindRequiredCompletesTheRequestWithoutAskingForAuthorization {
    [self addRequestWithMessageId:1000];
    [self deliverResult:1000 data:simBindRpcError(401, @"SIM_BIND_REQUIRED")];
    MTTestOnManagerQueue(^{});

    XCTAssertEqual(_completedCount, 1);
    XCTAssertEqual(_errors.count, 1u);
    XCTAssertEqual(_errors.firstObject.errorCode, 401);
    XCTAssertTrue([_errors.firstObject.errorDescription isEqualToString:@"SIM_BIND_REQUIRED"]);
    XCTAssertEqual(_delegate.authorizationRequiredCount, 0, @"a frozen session is not a lost authorization");
}

// The authorization transfer's export (`auth.exportAuthorization`, which a frozen session refuses) retries every error
// its policy allows: SIM_BIND_REQUIRED must still end it at once, so the transfer fails into the context's backoff
// instead of the request spinning on the connection.
- (void)testARequestThatRetriesErrorsCompletesOnceOnSimBindRequired {
    [self addRequestWithMessageId:1000 shouldContinueExecution:^bool(__unused MTRequestErrorContext *errorContext) {
        return true;
    }];
    [self deliverResult:1000 data:simBindRpcError(401, @"SIM_BIND_REQUIRED")];
    MTTestOnManagerQueue(^{});

    XCTAssertEqual(_completedCount, 1);
    XCTAssertEqual(_errors.count, 1u);
    XCTAssertEqual(_errors.firstObject.errorCode, 401);
    XCTAssertTrue([_errors.firstObject.errorDescription isEqualToString:@"SIM_BIND_REQUIRED"]);
    XCTAssertEqual(_delegate.authorizationRequiredCount, 0, @"a frozen session is not a lost authorization");

    __block NSUInteger pending = NSNotFound;
    [_service requestCount:^(NSUInteger requestCount) {
        pending = requestCount;
    }];
    MTTestOnManagerQueue(^{});
    XCTAssertEqual(pending, 0u, @"the request stayed to be sent again");
    XCTAssertEqual(_completedCount, 1, @"completed more than once");
}

- (void)testOtherUnauthorizedErrorsStillAskForAuthorization {
    [self addRequestWithMessageId:1000];
    [self deliverResult:1000 data:simBindRpcError(401, @"AUTH_KEY_UNREGISTERED")];
    MTTestOnManagerQueue(^{});

    XCTAssertEqual(_delegate.authorizationRequiredCount, 1);
}

@end
