#import "App.h"
#import <GameKit/GameKit.h>

// Apple's recommended maximum for GameKit's unreliable sends.
enum { DatagramLimit = 1000, FragmentHeaderSize = 12, ReceiveQueueLimit = 256 };

@interface GameCenterMatch () <GKMatchDelegate>
@property (atomic, readwrite, getter=isDisconnected) BOOL disconnected;
@end

@implementation GameCenterMatch {
    GKMatch *_match;
    GKPlayer *_peer;
    NSArray<GKPlayer *> *_recipients;
    NSMutableArray<NSData *> *_received;
    BOOL _closed;
}

- (instancetype)initWithMatch:(GKMatch *)match {
    NSArray<GKPlayer *> *players = match.players;
    GKLocalPlayer *local = GKLocalPlayer.localPlayer;
    GKPlayer *peer = players.firstObject;
    NSString *localID = local.gamePlayerID, *peerID = peer.gamePlayerID;
    if (match.expectedPlayerCount || players.count != GameCenterPilotCount - 1 ||
        !localID.length || !peerID.length || [localID isEqualToString:peerID]) return nil;
    if ((self = [super init])) {
        _match = match;
        _peer = peer;
        _recipients = @[peer];
        _opponent = [NetAddress peer:@"game-center"];
        _pilotName = [local.displayName copy];
        // Both machines elect the same host without exchanging a separate packet.
        _hosting = [localID compare:peerID options:NSLiteralSearch] == NSOrderedAscending;
        _received = [NSMutableArray array];
        match.delegate = self;
    }
    return self;
}

- (NSUInteger)fragmentSize { return DatagramLimit - FragmentHeaderSize; }

- (void)send:(NSData *)packet to:(NetAddress *)to {
    if (self.isDisconnected || packet.length > DatagramLimit || ![to isEqual:_opponent]) return;
    [_match sendData:packet toPlayers:_recipients dataMode:GKMatchSendDataUnreliable error:nil];
}

- (NSData *)receiveFrom:(NetAddress *__autoreleasing *)from {
    @synchronized (_received) {
        NSData *packet = _received.firstObject;
        if (!packet) return nil;
        [_received removeObjectAtIndex:0];
        *from = _opponent;
        return packet;
    }
}

- (void)match:(GKMatch *)match didReceiveData:(NSData *)data fromRemotePlayer:(GKPlayer *)player {
    if (match != _match || ![player.gamePlayerID isEqualToString:_peer.gamePlayerID] || data.length > DatagramLimit) return;
    @synchronized (_received) {
        if (_closed) return;
        if (_received.count == ReceiveQueueLimit) [_received removeObjectAtIndex:0];
        [_received addObject:data];
    }
}

- (void)match:(GKMatch *)match player:(GKPlayer *)player didChangeConnectionState:(GKPlayerConnectionState)state {
    if (match == _match && state == GKPlayerStateDisconnected && [player.gamePlayerID isEqualToString:_peer.gamePlayerID])
        self.disconnected = YES;
}

- (void)match:(GKMatch *)match didFailWithError:(NSError *)error {
    if (match != _match) return;
    NSLog(@"Game Center match: %@", error.localizedDescription);
    self.disconnected = YES;
}

- (void)close {
    @synchronized (_received) {
        if (_closed) return;
        _closed = YES;
        [_received removeAllObjects];
    }
    self.disconnected = YES;
    GKMatch *match = _match;
    dispatch_async(dispatch_get_main_queue(), ^{
        match.delegate = nil;
        [match disconnect];
    });
}
@end
