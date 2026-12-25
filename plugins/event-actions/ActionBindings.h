#pragma once
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
// An action registry belongs to one game/mission domain. No globals, scripting
// language, renderer dependency or required set of flight/game selectors.
typedef void (^FSActionHandler)(id value, id context);
typedef void (^FSBoundActions)(id context);
@interface FSActionBindings : NSObject
- (instancetype)initWithHandlers:(NSDictionary<NSString *,FSActionHandler> *)handlers;
- (void)registerName:(NSString *)name handler:(FSActionHandler)handler;
- (nullable FSActionHandler)handlerNamed:(NSString *)name;
- (NSArray<NSString *> *)names;
// Bind an ordered [{actionName: immutableValue}, ...] recipe at load. A bad
// name/shape rejects the whole plan before any action runs.
- (nullable FSBoundActions)bind:(NSArray *)actions error:(NSString * _Nullable * _Nullable)error;
@end
NS_ASSUME_NONNULL_END
