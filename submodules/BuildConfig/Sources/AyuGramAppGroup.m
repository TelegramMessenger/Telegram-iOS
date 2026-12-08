#import <BuildConfig/AyuGramAppGroup.h>

@implementation AyuGramAppGroup

+ (BOOL)isValidIdentifier:(id)value {
    if (![value isKindOfClass:[NSString class]] || ![value hasPrefix:@"group."] || [value length] <= 6) {
        return NO;
    }
    NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-"] invertedSet];
    return [value rangeOfCharacterFromSet:invalid].location == NSNotFound;
}

// The embedded profile is CMS-wrapped XML. Its contents only nominate candidates;
// FileManager still checks the running process's real App Group entitlement.
+ (NSArray<NSString *> *)groupsFromProfileData:(NSData *)data {
    if (data == nil) {
        return @[];
    }
    NSRange start = [data rangeOfData:[@"<?xml" dataUsingEncoding:NSUTF8StringEncoding] options:0 range:NSMakeRange(0, data.length)];
    if (start.location == NSNotFound) {
        return @[];
    }
    NSRange end = [data rangeOfData:[@"</plist>" dataUsingEncoding:NSUTF8StringEncoding] options:0 range:NSMakeRange(start.location, data.length - start.location)];
    if (end.location == NSNotFound) {
        return @[];
    }
    NSData *xml = [data subdataWithRange:NSMakeRange(start.location, NSMaxRange(end) - start.location)];
    id profile = [NSPropertyListSerialization propertyListWithData:xml options:NSPropertyListImmutable format:NULL error:NULL];
    if (![profile isKindOfClass:[NSDictionary class]]) {
        return @[];
    }
    id entitlements = profile[@"Entitlements"];
    if (![entitlements isKindOfClass:[NSDictionary class]]) {
        return @[];
    }
    id groups = entitlements[@"com.apple.security.application-groups"];
    if (![groups isKindOfClass:[NSArray class]]) {
        return @[];
    }
    NSMutableSet<NSString *> *result = [[NSMutableSet alloc] init];
    for (id group in groups) {
        if ([self isValidIdentifier:group]) {
            [result addObject:group];
        }
    }
    return [[result allObjects] sortedArrayUsingSelector:@selector(compare:)];
}

+ (NSString *)selectForBaseAppBundleId:(NSString *)baseAppBundleId groups:(NSArray<NSString *> *)groups override:(id)override {
    // An explicit host Info.plist override is useful when a profile has several
    // groups. Invalid/unavailable overrides fail at containerURL, never switch data.
    if ([self isValidIdentifier:override]) {
        return override;
    }
    NSString *original = [@"group." stringByAppendingString:baseAppBundleId];
    if ([groups containsObject:original] || groups.count == 0) {
        return original;
    }
    return [[groups sortedArrayUsingSelector:@selector(compare:)] firstObject];
}

+ (NSBundle *)hostBundle {
    NSBundle *bundle = [NSBundle mainBundle];
    if ([bundle.bundleURL.pathExtension isEqualToString:@"appex"]) {
        NSURL *hostURL = [[bundle.bundleURL URLByDeletingLastPathComponent] URLByDeletingLastPathComponent];
        return [NSBundle bundleWithURL:hostURL] ?: bundle;
    }
    return bundle;
}

+ (NSString *)identifierForBaseAppBundleId:(NSString *)baseAppBundleId {
    NSBundle *host = [self hostBundle];
    NSData *profile = [NSData dataWithContentsOfURL:[host.bundleURL URLByAppendingPathComponent:@"embedded.mobileprovision"]];
    return [self selectForBaseAppBundleId:baseAppBundleId groups:[self groupsFromProfileData:profile] override:[host objectForInfoDictionaryKey:@"AyuGramAppGroupIdentifier"]];
}

+ (NSURL *)containerURLForBaseAppBundleId:(NSString *)baseAppBundleId {
    NSString *group = [self identifierForBaseAppBundleId:baseAppBundleId];
    NSURL *url = [[NSFileManager defaultManager] containerURLForSecurityApplicationGroupIdentifier:group];
    if (url == nil || [group isEqualToString:[@"group." stringByAppendingString:baseAppBundleId]]) {
        return url;
    }
    // A signing profile may share its groups with unrelated apps. Never open
    // their telegram-data or passcode store; keep this bundle's data separate.
    NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-"] invertedSet];
    if (baseAppBundleId.length == 0 || [baseAppBundleId isEqualToString:@"."] || [baseAppBundleId isEqualToString:@".."] || [baseAppBundleId rangeOfCharacterFromSet:invalid].location != NSNotFound) {
        return nil;
    }
    url = [[url URLByAppendingPathComponent:@"ayugram" isDirectory:YES] URLByAppendingPathComponent:baseAppBundleId isDirectory:YES];
    if (![[NSFileManager defaultManager] createDirectoryAtURL:url withIntermediateDirectories:YES attributes:nil error:NULL]) {
        return nil;
    }
    return url;
}

+ (NSString *)keychainScopeForBaseAppBundleId:(NSString *)baseAppBundleId {
    return [[self identifierForBaseAppBundleId:baseAppBundleId] isEqualToString:[@"group." stringByAppendingString:baseAppBundleId]] ? nil : baseAppBundleId;
}

+ (NSString *)privateKeychainBundleIdForBaseAppBundleId:(NSString *)baseAppBundleId {
    // PasscodeCore requires the private group to match the selected shared
    // group's suffix. Actual keychain access remains enforced by iOS.
    return [[self identifierForBaseAppBundleId:baseAppBundleId] substringFromIndex:6];
}

@end
