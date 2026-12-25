#import "../ActionBindings.h"
@implementation FSActionBindings {
    NSMutableDictionary<NSString *,FSActionHandler> *_handlers;
}
- (instancetype)initWithHandlers:(NSDictionary<NSString *,FSActionHandler> *)handlers {
    if((self=[super init]))_handlers=[handlers mutableCopy];
    return self;
}
- (instancetype)init { return [self initWithHandlers:@{}]; }
- (void)registerName:(NSString *)name handler:(FSActionHandler)handler {
    @synchronized(_handlers) { _handlers[name]=[handler copy]; }
}
- (FSActionHandler)handlerNamed:(NSString *)name {
    @synchronized(_handlers) { return _handlers[name]; }
}
- (NSArray<NSString *> *)names {
    @synchronized(_handlers) { return [_handlers.allKeys sortedArrayUsingSelector:@selector(compare:)]; }
}
- (FSBoundActions)bind:(NSArray *)actions error:(NSString **)error {
    if(![actions isKindOfClass:NSArray.class]||!actions.count) {
        if(error)*error=@"Expected a nonempty action list"; return nil;
    }
    NSMutableArray<FSBoundActions> *steps=[NSMutableArray arrayWithCapacity:actions.count];
    for(id entry in actions) {
        if(![entry isKindOfClass:NSDictionary.class]||[entry count]!=1) {
            if(error)*error=@"Each action must have exactly one name"; return nil;
        }
        id name=[entry allKeys].firstObject;
        FSActionHandler handler=[name isKindOfClass:NSString.class]?[self handlerNamed:name]:nil;
        if(!handler) { if(error)*error=[NSString stringWithFormat:@"Unknown action: %@",name]; return nil; }
        id value=entry[name]; [steps addObject:^(id ctx){ handler(value,ctx); }];
    }
    NSArray<FSBoundActions> *ordered=[steps copy];
    return ^(id ctx){ for(FSBoundActions step in ordered)step(ctx); };
}
@end
