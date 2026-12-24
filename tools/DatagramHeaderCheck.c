#include "DatagramHeader.h"
#include <assert.h>

static void checkReliableRetry(void) {
    DatagramChannelState sender = DatagramChannelInitialState();
    DatagramChannelState receiver = DatagramChannelInitialState();

    DatagramHeader lost = DatagramChannelTransmit(&sender, true);
    assert(lost.sequence == 1 && lost.reliable);
    DatagramHeader probe = DatagramChannelTransmit(&sender, false);
    assert(probe.sequence == 2 && !probe.reliable);
    assert(DatagramChannelReceive(&receiver, probe));
    assert(receiver.droppedPackets == 1);
    assert(!DatagramChannelReceive(&receiver, lost));

    DatagramHeader ack = DatagramChannelTransmit(&receiver, false);
    assert(ack.acknowledged == 2 && !ack.reliableAcknowledged);
    assert(DatagramChannelReceive(&sender, ack));
    assert(!DatagramChannelReliableAcknowledged(&sender));

    probe = DatagramChannelTransmit(&sender, false);
    assert(probe.sequence == 3 && !probe.reliable);
    assert(DatagramChannelReceive(&receiver, probe));
    ack = DatagramChannelTransmit(&receiver, false);
    assert(DatagramChannelReceive(&sender, ack));

    DatagramHeader retry = DatagramChannelTransmit(&sender, false);
    assert(retry.sequence == 4 && retry.reliable);
    assert(DatagramChannelReceive(&receiver, retry));
    assert(!DatagramChannelReceive(&receiver, retry));
    ack = DatagramChannelTransmit(&receiver, false);
    assert(ack.acknowledged == 4 && ack.reliableAcknowledged);
    assert(DatagramChannelReceive(&sender, ack));
    assert(DatagramChannelReliableAcknowledged(&sender));
    assert(!DatagramChannelTransmit(&sender, false).reliable);

    DatagramHeader next = DatagramChannelTransmit(&sender, true);
    assert(next.sequence == 6 && next.reliable);
    assert(DatagramChannelReceive(&receiver, next));
    ack = DatagramChannelTransmit(&receiver, false);
    assert(!ack.reliableAcknowledged);
    assert(DatagramChannelReceive(&sender, ack));
    assert(DatagramChannelReliableAcknowledged(&sender));
}

int main(void) {
    checkReliableRetry();

    // Flight envelope can carry fragments; a Racing header never sets that bit.
    assert(DatagramSequenceWord(7, true, false) == 0x80000007u);
    assert(DatagramSequenceWord(7, true, true) == 0xc0000007u);
    assert(DatagramSequenceWord(0x40000011u, false, false) == 0x11u);
    assert(DatagramOutOfBandMarker() == 0xffffffffu);

    DatagramHeader racing = DatagramDecodeHeader(0x80000007u, 0x80000003u);
    assert(racing.sequence == 7 && racing.acknowledged == 3);
    assert(racing.reliable && racing.reliableAcknowledged && !racing.fragmented);

    DatagramHeader flight = DatagramDecodeHeader(0x40000007u, 0x00000003u);
    assert(flight.sequence == 7 && flight.acknowledged == 3);
    assert(!flight.reliable && !flight.reliableAcknowledged && flight.fragmented);
}
