#import "Net.h"
#import "DatagramHeader.h"
#import <QuartzCore/QuartzCore.h>
const NSInteger NetChannelMaxDatagram = 1200, NetChannelMaxReliable = 800;
@implementation RaceNetChannel {
    id<DatagramLink> _link;
    DatagramChannelState _sequence;
    NSInteger _bytesSent;
    double _lastReceived;
    NSMutableData *_reliable;
    NSMutableArray<NSData *> *_pending;
}
- (instancetype)initWithLink:(id<DatagramLink>)link {
    if ((self = [super init])) {
        _link = link;
        _sequence = DatagramChannelInitialState();
        _lastReceived = CACurrentMediaTime();
        _reliable = [NSMutableData data];
        _pending = [NSMutableArray array];
    }
    return self;
}
- (id<DatagramLink>)link {
    return _link;
}
- (uint32_t)outgoingSequence {
    return _sequence.outgoingSequence;
}
- (uint32_t)incomingSequence {
    return _sequence.incomingSequence;
}
- (uint32_t)incomingAcknowledged {
    return _sequence.incomingAcknowledged;
}
- (NSInteger)droppedPackets {
    return _sequence.droppedPackets;
}
- (NSInteger)bytesSent {
    return _bytesSent;
}
- (double)lastReceived {
    return _lastReceived;
}
- (double)idle {
    return CACurrentMediaTime() - _lastReceived;
}
- (BOOL)hasPendingReliable {
    return _reliable.length || _pending.count;
}
- (void)queueReliable:(NSData *)message {
    if (!message.length) return;
    NSAssert(message.length <= NetChannelMaxReliable, @"reliable message too large");
    DatagramQueueReliable(_pending, message);
}
- (void)transmit:(NSData *)unreliable {
    BOOL newReliable = DatagramPrepareReliable(_reliable, _pending, NetChannelMaxReliable);
    DatagramHeader header = DatagramChannelTransmit(&_sequence, newReliable);
    RaceMsgWriter *w = [RaceMsgWriter new];
    [w u32:DatagramSequenceWord(header.sequence, header.reliable, false)];
    [w u32:DatagramSequenceWord(header.acknowledged, header.reliableAcknowledged, false)];
    if (header.reliable) [w bytes:_reliable];
    if (w.count + unreliable.length <= NetChannelMaxDatagram) [w bytes:unreliable];
    NSAssert(w.count <= NetChannelMaxDatagram, @"datagram too large");
    _bytesSent += w.count;
    [_link send:w.data];
}
- (NSData *)process:(NSData *)packet {
    RaceMsgReader *r = [[RaceMsgReader alloc] initWithData:packet];
    uint32_t w1 = [r u32], w2 = [r u32];
    if (r.overflow || w1 == DatagramOutOfBandMarker()) return nil;
    DatagramHeader h = DatagramDecodeHeader(w1, w2);
    if (!DatagramChannelReceive(&_sequence, h)) return nil;
    if (DatagramChannelReliableAcknowledged(&_sequence)) _reliable.length = 0;
    _lastReceived = CACurrentMediaTime();
    return [r rest];
}
+ (NSData *)outOfBand:(NSData *)body {
    RaceMsgWriter *w = [RaceMsgWriter new];
    [w u32:DatagramOutOfBandMarker()];
    [w bytes:body];
    return w.data;
}
+ (NSData *)outOfBandBody:(NSData *)packet {
    RaceMsgReader *r = [[RaceMsgReader alloc] initWithData:packet];
    return [r u32] == DatagramOutOfBandMarker() && !r.overflow ? [r rest] : nil;
}
@end
