#import "CityMetal.h"
#import "../src/City.h"

_Static_assert(sizeof(LCSignalPack)==28 && sizeof(LCSignalPackBank)==12 &&
               LCSignalWalk+2==LCSignalPaintCount,"Signal pack ABI");

@implementation LCMetalSignals {
    LCCityMap *_city;
    NSData *_storage;
    const LCSignalPack *_header;
    const LCSignalPackBank *_banks;
    NSMutableData *_aspects;
    float _time;
}

- (instancetype)initWithDirectory:(NSString *)directory city:(LCCityMap *)city {
    if (!(self=[super init])) return nil;
    _city=city;
    NSString *path=[directory stringByAppendingPathComponent:@"signals.bin"];
    _storage=[NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:NULL];
    if (_storage.length<sizeof(*_header))
        [NSException raise:@"CityPack" format:@"Missing or truncated signal pack at %@",path];
    _header=_storage.bytes;
    NSUInteger bytes=_storage.length-sizeof(*_header);
    if (_header->magic!=LCSignalPackMagic || bytes%sizeof(*_banks) || bytes/sizeof(*_banks)!=_header->count)
        [NSException raise:@"CityPack" format:@"Invalid signal pack header"];
    _banks=(const LCSignalPackBank *)(_header+1);
    if (_header->count) {
        for (int i=0;i<LCSignalPaintCount;i++)
            for (int j=0;j<i;j++)
                if (_header->paint[i]==_header->paint[j])
                    [NSException raise:@"CityPack" format:@"Signal paints must have distinct material bindings"];
    }

    // Each surveyed junction/stage pair must have exactly one mesh bank.
    // The survey still owns its timing and its pedestrian clearance.
    NSArray<NSDictionary *> *junctions=city.signals;
    NSMutableData *stages=[NSMutableData dataWithLength:junctions.count*sizeof(uint32_t)];
    uint32_t *remaining=stages.mutableBytes;
    NSUInteger expected=0;
    for (NSUInteger i=0;i<junctions.count;i++) {
        uint32_t mask=0;
        for (NSDictionary *head in junctions[i][@"heads"])
            mask|=1u<<([head[@"stage"] intValue]+1);
        remaining[i]=mask;
        expected+=__builtin_popcount(mask);
    }
    if (expected!=_header->count)
        [NSException raise:@"CityPack" format:@"Signal bank count differs from the survey"];
    for (uint32_t i=0;i<_header->count;i++) {
        const LCSignalPackBank *bank=_banks+i;
        if (bank->junction>=junctions.count || bank->stage < -1 || bank->stage > 15 ||
            (i && bank->item<=_banks[i-1].item))
            [NSException raise:@"CityPack" format:@"Invalid signal bank binding"];
        uint32_t mask=1u<<(bank->stage+1);
        if (!(remaining[bank->junction]&mask))
            [NSException raise:@"CityPack" format:@"Signal bank differs from the survey"];
        remaining[bank->junction]&=~mask;
    }
    _aspects=[NSMutableData dataWithLength:_header->count];
    _time=NAN;
    [self updateTime:0];
    return self;
}

- (void)updateTime:(float)time {
    if (_time==time) return;
    _time=time;
    uint8_t *aspects=_aspects.mutableBytes;
    for (uint32_t i=0;i<_header->count;i++) {
        const LCSignalPackBank *bank=_banks+i;
        aspects[i]=(uint8_t)LCSignalAspectAt([_city signalCycle:bank->junction],bank->stage,time);
    }
}

- (uint32_t)resolveMaterial:(uint32_t)material item:(uint32_t)item {
    if (!_header->count || item==UINT32_MAX) return material;
    uint32_t lens=LCSignalRed;
    while (lens<=LCSignalWalk && material!=_header->paint[lens]) lens++;
    if (lens>LCSignalWalk) return material;

    uint32_t low=0,high=_header->count;
    while (low<high) {
        uint32_t mid=low+(high-low)/2;
        if (_banks[mid].item<item) low=mid+1;
        else high=mid;
    }
    if (low==_header->count || _banks[low].item!=item) return material;
    const uint8_t *aspects=_aspects.bytes;
    return aspects[low]==lens ? material : _header->paint[LCSignalWalk+1];
}
@end
