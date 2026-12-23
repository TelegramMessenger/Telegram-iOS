#import <XCTest/XCTest.h>

#import <MtProtoKit/MTDatacenterAddress.h>
#import <MtProtoKit/MTEncryption.h>
#import <MtProtoKit/MTIncomingMessage.h>
#import <MtProtoKit/MTMessageEncryptionKey.h>
#import <MtProtoKit/MTTransport.h>
#import <MtProtoKit/MTTransportScheme.h>
#import <MtProtoKit/MTTransportTransaction.h>

#import "MTTestSupport.h"
#import "MTBadMsgNotificationMessage.h"
#import "MTPongMessage.h"

// A connection that resumes with its time or salts missing sends time-fix pings until one has gone out, and every
// transaction asked for before the first send completes carries another one: the log of issue #294 shows ten on the
// main connection after a resume. The server answers each, and the time sync ends on the answer to any of them,
// once; the answers to the others are spent. A sync that waited for the answer to the last ping only stayed on
// forever when that answer was lost (there: dropped as a duplicate), with every request held behind it ("Updating…").

static const NSInteger kTimeSyncDatacenterId = 2;

@interface MTProto (MTTimeSyncTestAccess)

- (void)setTransport:(MTTransport *)transport keepTransportActive:(bool)keepTransportActive;
- (void)initiateTimeSync;
- (void)transportReadyForTransaction:(MTTransport *)transport scheme:(MTTransportScheme *)scheme transportSpecificTransaction:(MTMessageTransaction *)transportSpecificTransaction forceConfirmations:(bool)forceConfirmations transactionReady:(void (^)(NSArray *))transactionReady;
- (bool)timeFixOrSaltsMissing;
- (void)_processIncomingMessage:(MTIncomingMessage *)incomingMessage totalSize:(int)totalSize withTransactionId:(id)transactionId address:(MTDatacenterAddress *)address authInfoSelector:(MTDatacenterAuthInfoSelector)authInfoSelector networkType:(int32_t)networkType;

@end

// A transport that never connects: the test asks MTProto for transactions itself.
@interface MTTimeSyncTestTransport : MTTransport
@end

@implementation MTTimeSyncTestTransport

- (void)setDelegateNeedsTransaction {
}

- (void)updateConnectionState {
}

- (void)activeTransactionIds:(void (^)(NSArray *))completion {
}

@end

@interface MTTimeSyncTests : XCTestCase
{
    MTContext *_context;
    MTDatacenterAuthInfo *_authInfo;
    MTProto *_proto;
    MTTimeSyncTestTransport *_transport;
    MTTransportScheme *_scheme;
    int64_t _nextIncomingMessageId;
}

@end

@implementation MTTimeSyncTests

- (void)setUp {
    [super setUp];
    _context = MTTestMakeContext(false);
    MTTestSetAddress(_context, kTimeSyncDatacenterId, false);
    _authInfo = MTTestMakeAuthInfo();
    [_context updateAuthInfoForDatacenterWithId:kTimeSyncDatacenterId authInfo:_authInfo selector:MTDatacenterAuthInfoSelectorPersistent];

    _proto = [[MTProto alloc] initWithContext:_context datacenterId:kTimeSyncDatacenterId usageCalculationInfo:nil requiredAuthToken:nil authTokenMasterDatacenterId:0];
    [_proto pause];
    _scheme = [[MTTransportScheme alloc] initWithTransportClass:[MTTimeSyncTestTransport class] address:MTTestMakeAddress(false) media:false];
    _transport = [[MTTimeSyncTestTransport alloc] initWithDelegate:(id<MTTransportDelegate>)_proto context:_context datacenterId:kTimeSyncDatacenterId schemes:@[_scheme] proxySettings:nil usageCalculationInfo:nil getLogPrefix:nil];
    [_proto setTransport:_transport keepTransportActive:false];
    [_proto initiateTimeSync];
    MTTestOnManagerQueue(^{});

    _nextIncomingMessageId = ((int64_t)[[NSDate date] timeIntervalSince1970]) << 32;
}

- (void)tearDown {
    [_proto stop];
    [super tearDown];
}

- (bool)isSyncingTime {
    __block bool result = false;
    MTTestOnManagerQueue(^{
        result = [self->_proto timeFixOrSaltsMissing];
    });
    return result;
}

/// One transaction as the transport asks for it; its payloads, not yet sent.
- (NSArray<MTTransportTransaction *> *)askForTransaction {
    NSMutableArray<MTTransportTransaction *> *transactions = [[NSMutableArray alloc] init];
    [_proto transportReadyForTransaction:_transport scheme:_scheme transportSpecificTransaction:nil forceConfirmations:false transactionReady:^(NSArray *transactionList) {
        if (transactionList != nil) {
            [transactions addObjectsFromArray:transactionList];
        }
    }];
    MTTestOnManagerQueue(^{});
    return transactions;
}

/// The message id a client frame went out under: auth_key_id ‖ msg_key ‖ AES-IGE(salt ‖ session_id ‖ message_id …).
- (int64_t)messageIdOfFrame:(NSData *)frame {
    NSData *messageKey = [frame subdataWithRange:NSMakeRange(8, 16)];
    MTMessageEncryptionKey *encryptionKey = [MTMessageEncryptionKey messageEncryptionKeyV2ForAuthKey:_authInfo.authKey messageKey:messageKey toClient:false];
    NSData *plaintext = MTAesDecrypt([frame subdataWithRange:NSMakeRange(24, frame.length - 24)], encryptionKey.key, encryptionKey.iv);
    int64_t messageId = 0;
    [plaintext getBytes:&messageId range:NSMakeRange(16, 8)];
    return messageId;
}

/// Asks for `count` transactions before any of them is sent, as the transport does while requests keep arriving,
/// then sends them all: the time-fix pings that went out, in order.
- (NSArray<NSNumber *> *)sendPingBurst:(NSInteger)count {
    NSMutableArray<MTTransportTransaction *> *transactions = [[NSMutableArray alloc] init];
    for (NSInteger i = 0; i < count; i++) {
        [transactions addObjectsFromArray:[self askForTransaction]];
    }
    NSMutableArray<NSNumber *> *messageIds = [[NSMutableArray alloc] init];
    for (MTTransportTransaction *transaction in transactions) {
        [messageIds addObject:@([self messageIdOfFrame:transaction.payload])];
        transaction.completion(true, @(1));
    }
    MTTestOnManagerQueue(^{});
    return messageIds;
}

- (void)receive:(id)body {
    _nextIncomingMessageId += 4;
    MTIncomingMessage *message = [[MTIncomingMessage alloc] initWithMessageId:_nextIncomingMessageId + 1 seqNo:0 authKeyId:_authInfo.authKeyId sessionId:0 salt:0 timestamp:0.0 size:16 body:body];
    MTTestOnManagerQueue(^{
        [self->_proto _processIncomingMessage:message totalSize:16 withTransactionId:@(1) address:nil authInfoSelector:MTDatacenterAuthInfoSelectorPersistent networkType:0];
    });
    MTTestOnManagerQueue(^{});
}

- (void)receiveBadServerSaltFor:(NSNumber *)messageId {
    [self receive:[[MTBadServerSaltNotificationMessage alloc] initWithBadMessageId:messageId.longLongValue badMessageSeqNo:0 errorCode:48 nextServerSalt:77]];
}

- (void)testATimeSyncSendsPingsUntilOneHasGoneOut {
    XCTAssertTrue([self isSyncingTime]);
    NSArray<NSNumber *> *pings = [self sendPingBurst:3];
    XCTAssertEqual(pings.count, 3u);
    XCTAssertEqual([NSSet setWithArray:pings].count, 3u);
    XCTAssertEqual([self askForTransaction].count, 0u, @"once a ping has gone out the sync waits for its answer");
}

- (void)testTheAnswerToTheLastPingEndsTheTimeSync {
    NSArray<NSNumber *> *pings = [self sendPingBurst:1];
    [self receiveBadServerSaltFor:pings[0]];
    XCTAssertFalse([self isSyncingTime]);
}

- (void)testABadSaltForAnEarlierPingOfABurstEndsTheTimeSync {
    NSArray<NSNumber *> *pings = [self sendPingBurst:3];
    [self receiveBadServerSaltFor:pings[0]];
    XCTAssertFalse([self isSyncingTime]);
}

- (void)testAPongToAnEarlierPingOfABurstEndsTheTimeSync {
    NSArray<NSNumber *> *pings = [self sendPingBurst:3];
    [self receive:[[MTPongMessage alloc] initWithMessageId:pings[1].longLongValue pingId:0]];
    XCTAssertFalse([self isSyncingTime]);
}

- (void)testAnswersToTheOtherPingsOfTheBurstDoNotStartAnotherTimeSync {
    NSArray<NSNumber *> *pings = [self sendPingBurst:3];
    [self receiveBadServerSaltFor:pings[0]];
    [self receiveBadServerSaltFor:pings[1]];
    [self receiveBadServerSaltFor:pings[2]];
    XCTAssertFalse([self isSyncingTime]);
}

- (void)testABadMsgTimeErrorForAnEarlierPingOfABurstEndsTheTimeSync {
    NSArray<NSNumber *> *pings = [self sendPingBurst:3];
    [self receive:[[MTBadMsgNotificationMessage alloc] initWithBadMessageId:pings[0].longLongValue badMessageSeqNo:0 errorCode:16]];
    XCTAssertFalse([self isSyncingTime]);
}

- (void)testASendThatCompletesAfterTheSyncEndedDoesNotHoldUpTheNextSync {
    NSMutableArray<MTTransportTransaction *> *transactions = [[NSMutableArray alloc] init];
    for (NSInteger i = 0; i < 3; i++) {
        [transactions addObjectsFromArray:[self askForTransaction]];
    }
    [self receiveBadServerSaltFor:@([self messageIdOfFrame:transactions[0].payload])];
    XCTAssertFalse([self isSyncingTime]);
    for (MTTransportTransaction *transaction in transactions) {
        transaction.completion(true, @(1));
    }
    MTTestOnManagerQueue(^{});

    [_proto initiateTimeSync];
    MTTestOnManagerQueue(^{});
    XCTAssertTrue([self isSyncingTime]);
    XCTAssertEqual([self askForTransaction].count, 1u, @"the next sync sends a ping of its own");
}

- (void)testABadSaltForAnyOtherMessageStillStartsATimeSync {
    NSArray<NSNumber *> *pings = [self sendPingBurst:1];
    [self receiveBadServerSaltFor:pings[0]];
    XCTAssertFalse([self isSyncingTime]);

    [self receiveBadServerSaltFor:@(pings[0].longLongValue + 4)];
    XCTAssertTrue([self isSyncingTime]);
}

@end
