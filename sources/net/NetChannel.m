#import "Net.h"
#include "packet-core/DatagramHeader.h"
#import <QuartzCore/QuartzCore.h>

#define FRAGMENT_SIZE 1200          // default payload per datagram
#define MAX_RELIABLE 4000           // one reliable block

@implementation NetChannel {
    DatagramChannelState _sequence;
    NSMutableData *_reliable;               // in flight
    NSMutableArray<NSData *> *_pending;     // queued behind it

    uint32_t _fragmentSequence;
    NSUInteger _fragmentSize;
    NSMutableData *_fragments;
}

- (instancetype)initWithTransport:(id<NetTransport>)transport address:(NetAddress *)address {
    if ((self = [super init])) {
        _transport = transport;
        NSUInteger size = [transport respondsToSelector:@selector(fragmentSize)] ? transport.fragmentSize : 0;
        _fragmentSize = size ?: FRAGMENT_SIZE;
        _address = address;
        _sequence = DatagramChannelInitialState();
        _reliable = [NSMutableData data];
        _pending = [NSMutableArray array];
        _fragments = [NSMutableData data];
        _lastReceived = CACurrentMediaTime();
    }
    return self;
}

- (uint32_t)outgoingSequence { return _sequence.outgoingSequence; }
- (uint32_t)incomingSequence { return _sequence.incomingSequence; }
- (uint32_t)incomingAcknowledged { return _sequence.incomingAcknowledged; }
- (NSUInteger)droppedPackets { return _sequence.droppedPackets; }

- (BOOL)hasPendingReliable { return _reliable.length > 0 || _pending.count > 0; }

- (void)queueReliable:(NSData *)message {
    DatagramQueueReliable(_pending, message);
}

- (void)transmit:(NSData *)unreliable {
    BOOL newReliable = DatagramPrepareReliable(_reliable, _pending, MAX_RELIABLE);
    DatagramHeader header = DatagramChannelTransmit(&_sequence, newReliable);
    uint32_t w2 = DatagramSequenceWord(header.acknowledged, header.reliableAcknowledged, false);
    NSMutableData *payload = [NSMutableData data];
    if (header.reliable) [payload appendData:_reliable];
    if (unreliable) [payload appendData:unreliable];
    _lastSent = CACurrentMediaTime();

    if (payload.length <= _fragmentSize) {
        MsgWriter *w = [MsgWriter new];
        [w u32:DatagramSequenceWord(header.sequence, header.reliable, false)];
        [w u32:w2];
        [w bytes:payload];
        [_transport send:w.data to:_address];
        _bytesSent += w.length;
        _packetsSent++;
        return;
    }
    // Fragments: every one but the last is full, so a short one ends the
    // packet (an empty one if the payload is an exact multiple).
    for (NSUInteger start = 0;; start += _fragmentSize) {
        NSUInteger len = MIN(_fragmentSize, payload.length - start);
        MsgWriter *w = [MsgWriter new];
        [w u32:DatagramSequenceWord(header.sequence, header.reliable, true)];
        [w u32:w2];
        [w u16:(uint16_t)(start / _fragmentSize)];
        [w u16:(uint16_t)len];
        [w bytes:[payload subdataWithRange:NSMakeRange(start, len)]];
        [_transport send:w.data to:_address];
        _bytesSent += w.length;
        _packetsSent++;
        if (len < _fragmentSize) break;
    }
}

- (NSData *)process:(NSData *)packet {
    MsgReader *r = [[MsgReader alloc] initWithData:packet];
    uint32_t w1 = [r u32], w2 = [r u32];
    if (r.overflow) return nil;
    DatagramHeader header = DatagramDecodeHeader(w1, w2);
    uint32_t seq = header.sequence;
    NSData *payload;

    if (header.fragmented) {
        uint16_t index = [r u16], len = [r u16];
        NSData *chunk = [r bytes:len];
        if (r.overflow || len > _fragmentSize) return nil;
        if (seq != _fragmentSequence) {
            _fragmentSequence = seq;
            _fragments.length = 0;
        }
        if ((NSUInteger)index * _fragmentSize != _fragments.length) return nil;   // a fragment went missing
        [_fragments appendData:chunk];
        if (len == _fragmentSize) return nil;                                    // more to come
        payload = [_fragments copy];
        _fragments.length = 0;
    } else {
        payload = [r rest];
    }

    if (!DatagramChannelReceive(&_sequence, header)) return nil;
    if (DatagramChannelReliableAcknowledged(&_sequence)) _reliable.length = 0;
    _lastReceived = CACurrentMediaTime();
    return payload;
}

+ (void)sendOutOfBand:(NSString *)text transport:(id<NetTransport>)t to:(NetAddress *)to {
    MsgWriter *w = [MsgWriter new];
    [w u32:DatagramOutOfBandMarker()];
    [w bytes:[text dataUsingEncoding:NSUTF8StringEncoding]];
    [t send:w.data to:to];
}

+ (NSString *)outOfBandText:(NSData *)packet {
    if (packet.length < 4 || *(const uint32_t *)packet.bytes != DatagramOutOfBandMarker()) return nil;
    return [[NSString alloc] initWithData:[packet subdataWithRange:NSMakeRange(4, packet.length - 4)] encoding:NSUTF8StringEncoding];
}

@end
