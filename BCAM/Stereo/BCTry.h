#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
/// Runs the block; returns the reason if the system refused with an Objective-C exception (Swift can't catch those).
NSString * _Nullable BCTry(void (NS_NOESCAPE ^block)(void));
NS_ASSUME_NONNULL_END
