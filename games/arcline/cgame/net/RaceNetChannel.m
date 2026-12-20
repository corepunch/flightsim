#import "Net.h"
#import "DatagramHeader.h"
#import <QuartzCore/QuartzCore.h>
const NSInteger NetChannelMaxDatagram = 1200, NetChannelMaxReliable = 800;
@implementation RaceNetChannel {
    id<DatagramLink> _link;
    uint32_t _outgoingSequence, _incomingSequence, _incomingAcknowledged, _lastReliableSequence;
    NSInteger _droppedPackets, _bytesSent;
    double _lastReceived;
    BOOL _reliableSequence, _incomingReliableAcknowledged, _incomingReliableSequence;
    NSMutableData *_reliable;
    NSMutableArray<NSData *> *_pending;
}
- (instancetype)initWithLink:(id<DatagramLink>)link {
    if ((self = [super init])) {
        _link = link;
        _outgoingSequence = 1;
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
    return _outgoingSequence;
}
- (uint32_t)incomingSequence {
    return _incomingSequence;
}
- (uint32_t)incomingAcknowledged {
    return _incomingAcknowledged;
}
- (NSInteger)droppedPackets {
    return _droppedPackets;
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
    [_pending addObject:[message copy]];
}
- (void)transmit:(NSData *)unreliable {
    BOOL send =
        _incomingAcknowledged > _lastReliableSequence && _incomingReliableAcknowledged != _reliableSequence;
    if (!_reliable.length && _pending.count) {
        while (_pending.count && (!_reliable.length ||
                                  _reliable.length + _pending.firstObject.length <= NetChannelMaxReliable)) {
            [_reliable appendData:_pending.firstObject];
            [_pending removeObjectAtIndex:0];
        }
        _reliableSequence = !_reliableSequence;
        send = YES;
    }
    uint32_t sequence = _outgoingSequence++;
    RaceMsgWriter *w = [RaceMsgWriter new];
    [w u32:DatagramSequenceWord(sequence, send, false)];
    [w u32:DatagramSequenceWord(_incomingSequence, _incomingReliableSequence, false)];
    if (send) {
        [w bytes:_reliable];
        _lastReliableSequence = _outgoingSequence;
    }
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
    if (h.sequence <= _incomingSequence) return nil;
    _droppedPackets += h.sequence - _incomingSequence - 1;
    if (h.reliableAcknowledged == _reliableSequence) _reliable.length = 0;
    _incomingSequence = h.sequence;
    _incomingAcknowledged = h.acknowledged;
    _incomingReliableAcknowledged = h.reliableAcknowledged;
    if (h.reliable) _incomingReliableSequence = !_incomingReliableSequence;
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
