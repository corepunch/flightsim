#import "Input.h"

#if TARGET_OS_IOS || TARGET_OS_TV
#import <GameController/GameController.h>

NSArray *InputObserveControllers(NSOperationQueue *queue, void (^changed)(GCController *disconnected)) {
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    id connect = [center addObserverForName:GCControllerDidConnectNotification object:nil queue:queue
                                usingBlock:^(NSNotification *note) {
        changed(nil);
    }];
    id disconnect = [center addObserverForName:GCControllerDidDisconnectNotification object:nil queue:queue
                                   usingBlock:^(NSNotification *note) {
        changed([note.object isKindOfClass:GCController.class] ? note.object : nil);
    }];
    return @[connect, disconnect];
}

GCController *InputFindController(GCController *disconnected, GCController *virtualController,
                                  GCController *preferred, BOOL (^supports)(GCController *)) {
    GCController *first = nil;
    for (GCController *controller in GCController.controllers) {
        if (controller == disconnected || controller == virtualController || !supports(controller)) continue;
        if (controller == preferred) return controller;
        if (!preferred) return controller;
        if (!first) first = controller;
    }
    return first;
}
#endif
