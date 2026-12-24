#import "LCBuilding.h"

@implementation LCRandom {
    uint32_t _state;
}

- (instancetype)initWithSeed:(uint32_t)seed {
    self = [super init];
    if (self) {
        _seed = seed == 0 ? 1 : seed;
        _state = _seed;
    }
    return self;
}

- (uint32_t)next {
    uint32_t x = _state;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    if (x == 0) {
        x = 0xA3C59AC3u;
    }
    _state = x;
    return x;
}

- (float)unit {
    return (float)([self next] & 0xFFFFFF) / (float)0x1000000;
}

- (float)fBetween:(float)a and:(float)b {
    return a + (b - a) * [self unit];
}

- (int)iBetween:(int)a and:(int)b {
    if (b <= a) {
        return a;
    }
    uint32_t span = (uint32_t)(b - a + 1);
    return a + (int)([self next] % span);
}

- (BOOL)chance:(float)probability {
    return [self unit] < probability;
}

@end
