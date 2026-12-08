#import <Foundation/Foundation.h>
#import <BuildConfig/AyuGramAppGroup.h>

@interface AyuGramAppGroup (Tests)
+ (NSArray<NSString *> *)groupsFromProfileData:(NSData *)data;
+ (NSString *)selectForBaseAppBundleId:(NSString *)base groups:(NSArray<NSString *> *)groups override:(id)override;
@end

static void check(BOOL result, NSString *message) {
    if (!result) {
        NSLog(@"FAIL: %@", message);
        exit(1);
    }
}

int main(void) {
    @autoreleasepool {
        NSString *base = @"app.ayugram.tests";
        NSString *original = @"group.app.ayugram.tests";
        check([[AyuGramAppGroup selectForBaseAppBundleId:base groups:@[] override:nil] isEqual:original], @"missing profile preserves original identifier");
        check([[AyuGramAppGroup selectForBaseAppBundleId:base groups:@[@"group.signer.2", original] override:nil] isEqual:original], @"original group keeps precedence and data");
        for (NSArray *groups in @[@[@"group.signer.2", @"group.signer.1"], @[@"group.signer.1", @"group.signer.2"]]) {
            check([[AyuGramAppGroup selectForBaseAppBundleId:base groups:groups override:nil] isEqual:@"group.signer.1"], @"app and extensions select the same group regardless of profile order");
        }
        check([[AyuGramAppGroup selectForBaseAppBundleId:base groups:@[@"group.signer.1", @"group.signer.2"] override:@"group.signer.2"] isEqual:@"group.signer.2"], @"explicit host override");
        check([[AyuGramAppGroup selectForBaseAppBundleId:base groups:@[] override:@"group../escape"] isEqual:original], @"invalid override is ignored");

        NSDictionary *profile = @{@"Entitlements": @{@"com.apple.security.application-groups": @[@"group.signer.2", @"group.signer.1", @"group.signer.2", @"group.*", @"not-a-group", @42]}};
        NSData *xml = [NSPropertyListSerialization dataWithPropertyList:profile format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
        NSMutableData *cms = [[NSMutableData alloc] initWithBytes:"\x30\x82\x00\x00" length:4];
        [cms appendData:xml];
        [cms appendData:[@"signature" dataUsingEncoding:NSUTF8StringEncoding]];
        check([[AyuGramAppGroup groupsFromProfileData:cms] isEqual:@[@"group.signer.1", @"group.signer.2"]], @"CMS envelope, filtering and deduplication");
        check([AyuGramAppGroup groupsFromProfileData:[@"broken" dataUsingEncoding:NSUTF8StringEncoding]].count == 0, @"broken profile");
        check([AyuGramAppGroup groupsFromProfileData:[@"<?xml broken" dataUsingEncoding:NSUTF8StringEncoding]].count == 0, @"truncated profile");
        NSData *bad = [NSPropertyListSerialization dataWithPropertyList:@{@"Entitlements": @[]} format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
        check([AyuGramAppGroup groupsFromProfileData:bad].count == 0, @"invalid profile types");
        NSLog(@"PASS: AyuGram App Group selection and profile parsing");
    }
    return 0;
}
