#pragma once

#include <stdbool.h>
#include <stdint.h>

// Quake-style datagram envelope shared by the native channels.
typedef struct {
    uint32_t sequence;
    uint32_t acknowledged;
    bool reliable;
    bool reliableAcknowledged;
    bool fragmented;
} DatagramHeader;

static inline uint32_t DatagramSequenceWord(uint32_t sequence, bool reliable, bool fragmented) {
    return (sequence & UINT32_C(0x3fffffff))
        | (reliable ? UINT32_C(0x80000000) : 0)
        | (fragmented ? UINT32_C(0x40000000) : 0);
}

static inline DatagramHeader DatagramDecodeHeader(uint32_t sequenceWord, uint32_t acknowledgmentWord) {
    DatagramHeader header = {
        .sequence = sequenceWord & UINT32_C(0x3fffffff),
        .acknowledged = acknowledgmentWord & UINT32_C(0x3fffffff),
        .reliable = (sequenceWord & UINT32_C(0x80000000)) != 0,
        .reliableAcknowledged = (acknowledgmentWord & UINT32_C(0x80000000)) != 0,
        .fragmented = (sequenceWord & UINT32_C(0x40000000)) != 0,
    };
    return header;
}

static inline uint32_t DatagramOutOfBandMarker(void) {
    return UINT32_C(0xffffffff);
}

// MARK: - Channel sequencing

typedef struct {
    uint32_t outgoingSequence;
    uint32_t incomingSequence;
    uint32_t incomingAcknowledged;
    uint32_t lastReliableSequence;
    uint64_t droppedPackets;
    bool reliableSequence;
    bool incomingReliableAcknowledged;
    bool incomingReliableSequence;
} DatagramChannelState;

static inline DatagramChannelState DatagramChannelInitialState(void) {
    return (DatagramChannelState){ .outgoingSequence = 1 };
}

static inline DatagramHeader DatagramChannelTransmit(DatagramChannelState *state, bool newReliable) {
    // Retry once a later packet is acknowledged without the reliable bit flipping.
    bool retry = state->incomingAcknowledged > state->lastReliableSequence
              && state->incomingReliableAcknowledged != state->reliableSequence;
    if (newReliable) state->reliableSequence = !state->reliableSequence;
    DatagramHeader header = {
        .sequence = state->outgoingSequence++,
        .acknowledged = state->incomingSequence,
        .reliable = newReliable || retry,
        .reliableAcknowledged = state->incomingReliableSequence,
    };
    if (header.reliable) state->lastReliableSequence = state->outgoingSequence;
    return header;
}

static inline bool DatagramChannelReceive(DatagramChannelState *state, DatagramHeader header) {
    if (header.sequence <= state->incomingSequence) return false;
    state->droppedPackets += header.sequence - state->incomingSequence - 1;
    state->incomingSequence = header.sequence;
    state->incomingAcknowledged = header.acknowledged;
    state->incomingReliableAcknowledged = header.reliableAcknowledged;
    if (header.reliable) state->incomingReliableSequence = !state->incomingReliableSequence;
    return true;
}

static inline bool DatagramChannelReliableAcknowledged(const DatagramChannelState *state) {
    return state->incomingReliableAcknowledged == state->reliableSequence;
}

#ifdef __OBJC__
#import <Foundation/Foundation.h>

// MARK: - Reliable payloads

static inline void DatagramQueueReliable(NSMutableArray<NSData *> *pending, NSData *message) {
    if (message.length) [pending addObject:[message copy]];
}

static inline BOOL DatagramPrepareReliable(NSMutableData *reliable, NSMutableArray<NSData *> *pending,
                                            NSUInteger limit) {
    if (reliable.length || !pending.count) return NO;
    do {
        [reliable appendData:pending.firstObject];
        [pending removeObjectAtIndex:0];
    } while (pending.count && reliable.length + pending.firstObject.length <= limit);
    return YES;
}
#endif
