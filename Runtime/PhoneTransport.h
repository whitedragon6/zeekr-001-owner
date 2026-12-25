#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
NS_SWIFT_SENDABLE
@interface PhoneExchange : NSObject
- (nullable NSData *)performRequest:(NSData *)payload;
- (void)cancel;
@end
NS_ASSUME_NONNULL_END
