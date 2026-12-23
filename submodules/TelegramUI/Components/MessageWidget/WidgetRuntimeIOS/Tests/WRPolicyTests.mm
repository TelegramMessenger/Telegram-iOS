// The SDK policy's checks as the app runs them on what a runtime extension sends (M5): what an honest widget's calls
// carry passes, what only a forging extension would send does not.
#import <XCTest/XCTest.h>

#import <WidgetRuntimeIOS/WRPolicy.h>

@interface WRPolicyTests : XCTestCase
@end

@implementation WRPolicyTests

- (void)testLinks {
    XCTAssertEqualObjects([WRPolicy checkLink:@"https://Example.com/a?b=1" telegram:NO], @"https://example.com/a?b=1");
    XCTAssertNil([WRPolicy checkLink:@"http://example.com" telegram:NO]);
    XCTAssertNil([WRPolicy checkLink:@"https://user:pass@example.com" telegram:NO]);
    NSString* long257 = [@"https://example.com/" stringByPaddingToLength:257 withString:@"a" startingAtIndex:0];
    XCTAssertNil([WRPolicy checkLink:long257 telegram:NO]);
    XCTAssertNotNil([WRPolicy checkLink:@"https://t.me/durov" telegram:YES]);
    XCTAssertNotNil([WRPolicy checkLink:@"https://www.telegram.me/x" telegram:YES]);
    XCTAssertNil([WRPolicy checkLink:@"https://example.com" telegram:YES]);
    XCTAssertNil([WRPolicy checkLink:@"https://t.me.example.com" telegram:YES]);
}

- (void)testRequestDataAndCopyText {
    XCTAssertTrue([WRPolicy checkRequestData:[@"ping" dataUsingEncoding:NSUTF8StringEncoding]]);
    XCTAssertFalse([WRPolicy checkRequestData:[NSData data]]);
    XCTAssertFalse([WRPolicy checkRequestData:[[@"" stringByPaddingToLength:65 withString:@"x" startingAtIndex:0] dataUsingEncoding:NSUTF8StringEncoding]]);
    const uint8_t broken[] = {0xff, 0xfe};
    XCTAssertFalse([WRPolicy checkRequestData:[NSData dataWithBytes:broken length:2]]);
    XCTAssertTrue([WRPolicy checkCopyText:@"hi"]);
    XCTAssertFalse([WRPolicy checkCopyText:@""]);
    XCTAssertFalse([WRPolicy checkCopyText:[@"" stringByPaddingToLength:257 withString:@"a" startingAtIndex:0]]);
}

- (void)testWalletCalls {
    NSString* tx = @"{\"messages\":[{\"address\":\"EQCD39VS5jcptHL8vMjEXrzGaRcCVYto7HUn4bpAOg8xqB2N\",\"amount\":\"1000000000\"}]}";
    XCTAssertNotNil([WRPolicy checkWalletTransactionJSON:tx]);
    NSString* raw = @"{\"messages\":[{\"address\":\"0:83dfd552e63729b472fcbcc8c45ebcc6691702558b68ec7527e1ba403a0f31a8\",\"amount\":\"1\"}]}";
    XCTAssertNil([WRPolicy checkWalletTransactionJSON:raw], @"a raw destination");
    XCTAssertNil([WRPolicy checkWalletTransactionJSON:@"{\"messages\":[]}"]);
    XCTAssertNil([WRPolicy checkWalletTransactionJSON:@"not json"]);
    XCTAssertNotNil([WRPolicy checkSignDataJSON:@"{\"type\":\"text\",\"text\":\"I agree\"}"]);
    XCTAssertNil([WRPolicy checkSignDataJSON:@"{\"type\":\"nonsense\"}"]);
}

- (void)testHapticsAndStorage {
    XCTAssertTrue([WRPolicy checkHapticKind:@"impact" value:@"light"]);
    XCTAssertTrue([WRPolicy checkHapticKind:@"selection" value:nil]);
    XCTAssertFalse([WRPolicy checkHapticKind:@"impact" value:@"enormous"]);
    // Arrays outside the macros: a literal's commas would split their arguments.
    NSArray<NSArray<NSString*>*>* small = @[@[@"k", @"v"]];
    NSString* big = [@"" stringByPaddingToLength:4097 withString:@"v" startingAtIndex:0];
    NSArray<NSArray<NSString*>*>* over = @[@[@"k", big]];
    XCTAssertTrue([WRPolicy checkStorageArea:@"local" entries:small]);
    XCTAssertTrue([WRPolicy checkStorageArea:@"session" entries:@[]]);
    XCTAssertFalse([WRPolicy checkStorageArea:@"cookies" entries:small]);
    XCTAssertFalse([WRPolicy checkStorageArea:@"local" entries:over], @"past the 4 KB quota");
}

@end
