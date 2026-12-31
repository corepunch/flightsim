#import "../../render/CityRender.h"
#import "../../../city/src/City.h"

@implementation LCMetalMotionCook {
    LCMetalMotionHeader _header;
    NSData *_covers;
    NSMutableData *_parts,*_bindings;
    NSMapTable<SCNNode *,NSNumber *> *_nodes;
    NSMutableIndexSet *_usedParts,*_usedGarages;
    BOOL _valid;
}

- (instancetype)initWithPresentation:(id<HCityPresentation>)presentation city:(LCCityMap *)city {
    if (!(self=[super init])) return nil;
    if (![presentation conformsToProtocol:@protocol(LCCityMotionSource)]) return nil;
    id<LCCityMotionSource> source=(id<LCCityMotionSource>)presentation;
    LCElevatedRail *rail=source.motionRail;
    NSArray<LCCityGarage *> *garages=source.motionGarages;
    if ((city.elevatedRail!=nil)!=(rail!=nil) || garages.count>UINT16_MAX) return nil;
    _parts=[NSMutableData data];
    _bindings=[NSMutableData data];
    _nodes=[NSMapTable strongToStrongObjectsMapTable];
    _usedParts=[NSMutableIndexSet indexSet];
    _usedGarages=[NSMutableIndexSet indexSet];
    _valid=YES;
    _header.magic=LCMetalMotionMagic;
    _header.version=LCMetalMotionVersion;
    if (rail) _header.coach=rail.coachMotion;
    _covers=rail.covers;
    if (_covers.length%sizeof(LCRailCover) || _covers.length/sizeof(LCRailCover)>UINT32_MAX) return nil;
    _header.coverCount=(uint32_t)(_covers.length/sizeof(LCRailCover));
    _header.garageCount=(uint32_t)garages.count;
    [rail enumerateCoachAnchors:^(SCNNode *body,SCNNode *front,SCNNode *rear) {
        for (SCNNode *anchor in @[body,front,rear]) {
            if (self->_header.partCount==UINT16_MAX) {
                self->_valid=NO;
                return;
            }
            simd_float4x4 inverse=simd_inverse(anchor.simdWorldTransform);
            LCMetalMotionPart part;
            for (int c=0;c<4;++c) memcpy(part.inverse[c],&inverse.columns[c],sizeof(part.inverse[c]));
            [self->_parts appendBytes:&part length:sizeof(part)];
            [self->_nodes setObject:@(self->_header.partCount++) forKey:anchor];
        }
    }];
    for (NSUInteger i=0;i<garages.count;++i) {
        LCCityGarage *garage=garages[i];
        [_nodes setObject:@((LCMetalGarageShell<<16)|i) forKey:garage.root];
        [_nodes setObject:@((LCMetalGarageShutter<<16)|i) forKey:garage.shutterNode];
    }
    return _valid ? self : nil;
}

- (BOOL)recordNode:(SCNNode *)node item:(uint32_t)index {
    for (SCNNode *ancestor=node;ancestor;ancestor=ancestor.parentNode) {
        NSNumber *role=[_nodes objectForKey:ancestor];
        if (!role) continue;
        if (_header.bindingCount) {
            const LCMetalMotionBinding *existing=_bindings.bytes;
            if (index<=existing[_header.bindingCount-1].item || _header.bindingCount==UINT32_MAX)
                _valid=NO;
        }
        if (!_valid) return NO;
        uint32_t value=role.unsignedIntValue;
        LCMetalMotionBinding binding={index,(uint16_t)value,(uint16_t)(value>>16)};
        [_bindings appendBytes:&binding length:sizeof(binding)];
        ++_header.bindingCount;
        if (binding.kind==LCMetalRailPart) [_usedParts addIndex:binding.index];
        else [_usedGarages addIndex:2*(NSUInteger)binding.index+(binding.kind==LCMetalGarageShutter)];
        return YES;
    }
    return NO;
}

- (BOOL)writeToDirectory:(NSString *)directory {
    if (!_valid || _usedParts.count!=_header.partCount || _usedGarages.count!=2*_header.garageCount) return NO;
    NSMutableData *file=[NSMutableData dataWithCapacity:sizeof(_header)+_parts.length+_bindings.length+_covers.length];
    [file appendBytes:&_header length:sizeof(_header)];
    [file appendData:_parts];
    [file appendData:_bindings];
    // Omit compiler padding from the output, including in otherwise identical cooks.
    const LCRailCover *covers=_covers.bytes;
    for (NSUInteger i=0;i<_header.coverCount;++i) {
        uint8_t bytes[sizeof(LCRailCover)]={0};
        memcpy(bytes,&covers[i],offsetof(LCRailCover,underside)+sizeof(float));
        [file appendBytes:bytes length:sizeof(bytes)];
    }
    return [file writeToFile:[directory stringByAppendingPathComponent:LC_METAL_MOTION_FILE] atomically:YES];
}
@end
