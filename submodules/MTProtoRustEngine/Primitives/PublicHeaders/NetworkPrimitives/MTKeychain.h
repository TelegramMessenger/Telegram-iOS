

#import <Foundation/Foundation.h>

@protocol MTKeychain <NSObject>

- (void)setObject:(id)object forKey:(NSString *)aKey group:(NSString *)group;
- (NSDictionary *)dictionaryForKey:(NSString *)aKey group:(NSString *)group;
- (NSNumber *)numberForKey:(NSString *)aKey group:(NSString *)group;
- (void)removeObjectForKey:(NSString *)aKey group:(NSString *)group;

@end

@interface MTDeprecated : NSObject

+ (void)performWithObjCTry:(dispatch_block_t)block;
+ (id)unarchiveDeprecatedWithData:(NSData *)data;

@end
