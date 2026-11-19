#import <WidgetRuntimeIOS/WRPolicy.h>

#include <string>

#include "twidget/json.h"
#include "twidget/sdk_policy.h"

using twidget::Json;
namespace sdk = twidget::sdk;

namespace {

/// The string's UTF-8, whole: a U+0000 inside it stays (`UTF8String` would end the string there, and the check would
/// pass a prefix of what is then forwarded). A string that is not valid Unicode gives nothing, which every check refuses.
std::string utf8(NSString* string) {
    NSData* data = [string dataUsingEncoding:NSUTF8StringEncoding];
    return data ? std::string(static_cast<const char*>(data.bytes), data.length) : std::string();
}

NSString* stringOf(const std::string& value) {
    return [[NSString alloc] initWithBytes:value.data() length:value.size() encoding:NSUTF8StringEncoding];
}

} // namespace

@implementation WRPolicy

+ (NSString*)checkLink:(NSString*)url telegram:(BOOL)telegram {
    try {
        const auto checked = sdk::checkLink(telegram ? "openTelegramLink" : "openLink", utf8(url));
        return checked ? stringOf(*checked) : nil;
    } catch (...) {
        return nil;
    }
}

+ (BOOL)checkRequestData:(NSData*)data {
    try {
        return sdk::checkRequestData(std::string_view(static_cast<const char*>(data.bytes), data.length)).has_value();
    } catch (...) {
        return NO;
    }
}

+ (BOOL)checkCopyText:(NSString*)text {
    try {
        return sdk::checkCopyText(utf8(text)).has_value();
    } catch (...) {
        return NO;
    }
}

+ (NSString*)checkWalletTransactionJSON:(NSString*)json {
    try {
        const auto parsed = Json::parse(utf8(json));
        if (!parsed) {
            return nil;
        }
        const auto checked = sdk::checkWalletTransaction(*parsed);
        return checked ? stringOf(checked->toJson().dump()) : nil;
    } catch (...) {
        return nil;
    }
}

+ (NSString*)checkSignDataJSON:(NSString*)json {
    try {
        const auto parsed = Json::parse(utf8(json));
        if (!parsed) {
            return nil;
        }
        const auto checked = sdk::checkSignDataPayload(*parsed);
        return checked ? stringOf(checked->toJson().dump()) : nil;
    } catch (...) {
        return nil;
    }
}

+ (BOOL)checkHapticKind:(NSString*)kind value:(NSString*)value {
    try {
        Json::Array args{Json(utf8(kind))};
        if (value) {
            args.push_back(Json(utf8(value)));
        }
        return sdk::checkHaptic(Json(std::move(args))).has_value();
    } catch (...) {
        return NO;
    }
}

+ (BOOL)checkStorageArea:(NSString*)area entries:(NSArray<NSArray<NSString*>*>*)entries {
    try {
        Json::Object values;
        for (NSArray<NSString*>* pair in entries) {
            if (pair.count != 2 || ![pair[0] isKindOfClass:[NSString class]] || ![pair[1] isKindOfClass:[NSString class]]) {
                return NO;
            }
            values.emplace_back(utf8(pair[0]), Json(utf8(pair[1])));
        }
        Json::Object commit;
        commit.emplace_back(utf8(area), Json(std::move(values)));
        return sdk::checkStorageCommit(Json(std::move(commit))).has_value();
    } catch (...) {
        return NO;
    }
}

@end
