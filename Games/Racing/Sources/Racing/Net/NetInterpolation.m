#import "../Racing.h"

const double SnapshotBufferMaxExtrapolation = 0.25;
typedef struct {
    double time;
    NetCarState state;
} Snapshot;
@implementation SnapshotBuffer {
    NSMutableData *_samples;
}
- (instancetype)init {
    if ((self = [super init]))
        _samples = [NSMutableData data];
    return self;
}
- (NSNumber *)newestTime {
    NSUInteger n = _samples.length / sizeof(Snapshot);
    return n ? @(((Snapshot *)_samples.bytes)[n - 1].time) : nil;
}
- (void)insert:(NetCarState)state at:(double)time {
    NSUInteger n = _samples.length / sizeof(Snapshot);
    Snapshot *p = _samples.mutableBytes;
    if (n) {
        Snapshot last = p[n - 1];
        if (time <= last.time)
            return;
        float dt = (float)(time - last.time);
        float reach = fmaxf(simd_length(state.velocity), simd_length(last.state.velocity)) * dt * 1.5f + 3;
        if (dt > 1 || simd_distance(state.position, last.state.position) > reach) {
            _samples.length = 0;
            n = 0;
        }
    }
    Snapshot s = {time, state};
    [_samples appendBytes:&s length:sizeof(s)];
    n++;
    while (n > 2 && time - ((Snapshot *)_samples.bytes)[0].time > 1) {
        [_samples replaceBytesInRange:NSMakeRange(0, sizeof(Snapshot)) withBytes:NULL length:0];
        n--;
    }
}
- (BOOL)remoteSampleAt:(double)t result:(RemoteCarSample *)result {
    NSNumber *newest = self.newestTime;
    NetCarState s;
    if (!newest || ![self sampleAt:t result:&s])
        return NO;
    if (result)
        *result = (RemoteCarSample){s, t - newest.doubleValue <= SnapshotBufferMaxExtrapolation};
    return YES;
}
- (BOOL)sampleAt:(double)t result:(NetCarState *)result {
    NSUInteger n = _samples.length / sizeof(Snapshot);
    if (!n)
        return NO;
    Snapshot *p = _samples.mutableBytes, newest = p[n - 1], oldest = p[0];
    NetCarState s;
    if (t >= newest.time) {
        s = newest.state;
        s.position += s.velocity * (float)fmin(t - newest.time, SnapshotBufferMaxExtrapolation);
    } else if (t <= oldest.time)
        s = oldest.state;
    else {
        NSUInteger i = n - 1;
        while (i > 1 && p[i - 1].time > t)
            i--;
        Snapshot a = p[i - 1], b = p[i];
        float span = (float)(b.time - a.time), u = (float)((t - a.time) / (b.time - a.time)), u2 = u * u, u3 = u2 * u;
        float h00 = 2 * u3 - 3 * u2 + 1, h10 = u3 - 2 * u2 + u, h01 = -2 * u3 + 3 * u2, h11 = u3 - u2;
        s = a.state;
        s.position = h00 * a.state.position + h10 * span * a.state.velocity + h01 * b.state.position +
                     h11 * span * b.state.velocity;
        s.velocity = simd_mix(a.state.velocity, b.state.velocity, (simd_float3){u, u, u});
        s.orientation = simd_slerp(a.state.orientation, b.state.orientation, u);
        s.progress = a.state.progress + (b.state.progress - a.state.progress) * u;
        s.steer = a.state.steer + (b.state.steer - a.state.steer) * u;
        s.boosting = u < 0.5f ? a.state.boosting : b.state.boosting;
    }
    if (result)
        *result = s;
    return YES;
}
@end
typedef struct {
    double rtt, offset;
} ClockSample;
@implementation ClockSync {
    ClockSample _samples[16];
    NSUInteger _count;
    double _offset, _rtt;
    BOOL _synced;
}
- (double)offset {
    return _offset;
}
- (double)rtt {
    return _rtt;
}
- (BOOL)synced {
    return _synced;
}
- (void)seedServerTime:(double)serverTime localTime:(double)localTime {
    if (!_synced)
        _offset = serverTime - localTime;
}
- (void)addSent:(double)sent serverTime:(double)serverTime received:(double)received {
    double rtt = fmax(0, received - sent);
    if (_count == 16) {
        memmove(_samples, _samples + 1, 15 * sizeof(ClockSample));
        _count--;
    }
    _samples[_count++] = (ClockSample){rtt, serverTime + rtt / 2 - received};
    ClockSample best = _samples[0];
    for (NSUInteger i = 1; i < _count; i++)
        if (_samples[i].rtt < best.rtt)
            best = _samples[i];
    if (_synced) {
        _offset += (best.offset - _offset) * 0.25;
        _rtt += (rtt - _rtt) * 0.2;
    } else {
        _offset = best.offset;
        _rtt = rtt;
        _synced = YES;
    }
}
@end
