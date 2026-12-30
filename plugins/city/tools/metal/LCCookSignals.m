#import "CityCook.h"

@implementation LCMetalSignalCook {
    LCSignalPack _header;
    NSMutableData *_banks;
}

- (instancetype)initWithScenery:(LCCityScenery *)scenery materials:(RCCookMaterials *)materials {
    if (!(self=[super init])) return nil;
    _header.magic=LCSignalPackMagic;
    _banks=[NSMutableData data];
    NSArray<SCNMaterial *> *paints=[scenery.signals prepareForMetalCook];
    if (paints.count && paints.count!=LCSignalPaintCount)
        [NSException raise:@"CityPack" format:@"Invalid signal paint count"];
    for (NSUInteger i=0;i<paints.count;i++) _header.paint[i]=[materials materialID:paints[i]];
    return self;
}

- (void)recordNode:(SCNNode *)node item:(uint32_t)item {
    LCSignalPackBank bank={.item=item};
    if (!LCMetalCookSignalBank(node,&bank.junction,&bank.stage)) return;
    if (_header.count==UINT32_MAX)
        [NSException raise:@"CityPack" format:@"Too many signal banks"];
    if (_header.count && item<=((const LCSignalPackBank *)_banks.bytes)[_header.count-1].item)
        [NSException raise:@"CityPack" format:@"Signal bank items must be in world pack order"];
    [_banks appendBytes:&bank length:sizeof(bank)];
    _header.count++;
}

- (void)writeToDirectory:(NSString *)directory {
    NSMutableData *data=[NSMutableData dataWithBytes:&_header length:sizeof(_header)];
    [data appendData:_banks];
    if (![data writeToFile:[directory stringByAppendingPathComponent:@"signals.bin"] atomically:YES])
        [NSException raise:@"CityPack" format:@"Cannot write signal bank bindings"];
}
@end
