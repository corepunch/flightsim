#import "CityRender.h"
#import "../../city/src/City.h"

static id CoachImage(NSURL *root,NSString *path,size_t width,size_t height,NSError **error) {
    NSURL *url = [root URLByAppendingPathComponent:path];
    CGImageRef image = LCCityImageAtURL(url,0);
    if (!image || CGImageGetWidth(image)!=width || CGImageGetHeight(image)!=height) {
        if (image) CGImageRelease(image);
        if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadCorruptFileError
                                            userInfo:@{NSFilePathErrorKey:url.path}];
        return nil;
    }
    return CFBridgingRelease(image);
}

static NSData *CoachFloats(NSArray *values,NSUInteger expected,float low,float high) {
    if (![values isKindOfClass:NSArray.class] || values.count!=expected) return nil;
    NSMutableData *data = [NSMutableData dataWithLength:expected*sizeof(float)];
    float *out = data.mutableBytes;
    for (NSUInteger i=0;i<expected;++i) {
        if (![values[i] isKindOfClass:NSNumber.class]) return nil;
        float value = [values[i] floatValue];
        if (!isfinite(value) || value<low || value>high) return nil;
        out[i] = value;
    }
    return data;
}

static SCNGeometrySource *CoachSource(NSData *data,NSString *semantic,NSUInteger width,NSUInteger count) {
    return [SCNGeometrySource geometrySourceWithData:data semantic:semantic vectorCount:count floatComponents:YES
                                componentsPerVector:width bytesPerComponent:4 dataOffset:0 dataStride:width*sizeof(float)];
}

static NSDictionary<NSString *,SCNGeometry *> *CoachGeometry(NSArray *parts,NSArray<NSString *> *slots,float pitch) {
    if (![parts isKindOfClass:NSArray.class] || parts.count!=slots.count) return nil;
    NSMutableDictionary *models = [NSMutableDictionary dictionary];
    for (NSDictionary *part in parts) {
        if (![part isKindOfClass:NSDictionary.class]) return nil;
        NSString *slot = part[@"material"];
        if (![slots containsObject:slot] || models[slot]) return nil;
        NSArray *positions = part[@"positions"], *indices = part[@"indices"];
        if (![positions isKindOfClass:NSArray.class] || ![indices isKindOfClass:NSArray.class]) return nil;
        NSUInteger count = positions.count/3;
        if (count<3 || count>UINT16_MAX || !indices.count || indices.count%3) return nil;
        NSData *p = CoachFloats(positions,3*count,-pitch/2,pitch/2);
        NSData *n = CoachFloats(part[@"normals"],3*count,-1.01f,1.01f);
        if (!p || !n) return nil;
        NSMutableArray *sources = [@[CoachSource(p,SCNGeometrySourceSemanticVertex,3,count),
                                     CoachSource(n,SCNGeometrySourceSemanticNormal,3,count)] mutableCopy];
        BOOL textured = [@[@"atlas",@"interior",@"rubber"] containsObject:slot];
        NSArray *texcoords = part[@"uvs"];
        if (textured) {
            NSData *uv = CoachFloats(texcoords,2*count,0,1);
            if (!uv) return nil;
            [sources addObject:CoachSource(uv,SCNGeometrySourceSemanticTexcoord,2,count)];
        } else if (texcoords && texcoords!=(id)NSNull.null) {
            return nil;
        }
        if (![slot isEqualToString:@"window"]) {
            NSData *ao = CoachFloats(part[@"ambientOcclusion"],count,.88f,1);
            if (!ao) return nil;
            NSMutableData *colors = [NSMutableData dataWithLength:count*sizeof(simd_float4)];
            const float *shade = ao.bytes;
            simd_float4 *out = colors.mutableBytes;
            for (NSUInteger i=0;i<count;++i) out[i] = (simd_float4){shade[i],shade[i],shade[i],1};
            [sources addObject:CoachSource(colors,SCNGeometrySourceSemanticColor,4,count)];
        }
        NSMutableData *indexData = [NSMutableData dataWithLength:indices.count*sizeof(uint16_t)];
        uint16_t *out = indexData.mutableBytes;
        for (NSUInteger i=0;i<indices.count;++i) {
            if (![indices[i] isKindOfClass:NSNumber.class]) return nil;
            double index = [indices[i] doubleValue];
            if (index<0 || index>=count || floor(index)!=index) return nil;
            out[i] = (uint16_t)index;
        }
        SCNGeometryElement *element = [SCNGeometryElement geometryElementWithData:indexData primitiveType:SCNGeometryPrimitiveTypeTriangles
                                                                    primitiveCount:indices.count/3 bytesPerIndex:2];
        SCNGeometry *section = [SCNGeometry geometryWithSources:sources elements:@[element]];
        section.name = [@"Rail coach " stringByAppendingString:slot];
        models[slot] = section;
    }
    return models;
}

static NSArray<SCNGeometry *> *CoachLOD(NSDictionary *profile,NSString *nearKey,NSString *farKey,
                                       NSArray<NSString *> *slots,float pitch,NSDictionary *materials) {
    NSDictionary *near = CoachGeometry(profile[nearKey],slots,pitch), *far = CoachGeometry(profile[farKey],slots,pitch);
    if (!near || !far) return nil;
    NSMutableArray *sections = [NSMutableArray arrayWithCapacity:slots.count];
    for (NSString *slot in slots) {
        SCNGeometry *base = near[slot], *fallback = far[slot];
        base.firstMaterial = fallback.firstMaterial = materials[slot];
        base.levelsOfDetail = @[[SCNLevelOfDetail levelOfDetailWithGeometry:fallback worldSpaceDistance:42]];
        [sections addObject:base];
    }
    return sections;
}

@implementation LCRailCoach {
    NSArray<SCNGeometry *> *_geometry,*_truck;
}

- (instancetype)initWithRoots:(NSArray<NSURL *> *)roots error:(NSError **)error {
    if (!(self = [super init])) return nil;
    NSURL *vehicles;
    for (NSURL *root in roots) {
        if ([NSFileManager.defaultManager fileExistsAtPath:root.path]) {
            vehicles = [root URLByAppendingPathComponent:@"vehicles" isDirectory:YES];
            break;
        }
    }
    if (!vehicles) {
        if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileNoSuchFileError userInfo:nil];
        return nil;
    }
    NSURL *url = [vehicles URLByAppendingPathComponent:@"rail/loop-coach.json"];
    NSData *data = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:error];
    if (!data) return nil;
    NSDictionary *profile = [NSJSONSerialization JSONObjectWithData:data options:0 error:error];
    if (!profile) return nil;
    if (![profile isKindOfClass:NSDictionary.class] || ![profile[@"version"] isEqual:@2] ||
        ![profile[@"pitch"] isKindOfClass:NSNumber.class] || ![profile[@"axleSpacing"] isKindOfClass:NSNumber.class] ||
        ![profile[@"halfGauge"] isKindOfClass:NSNumber.class]) {
        LCCityCorrupt(error);
        return nil;
    }
    _pitch = [profile[@"pitch"] floatValue];
    _axleSpacing = [profile[@"axleSpacing"] floatValue];
    _halfGauge = [profile[@"halfGauge"] floatValue];
    NSData *bogies = CoachFloats(profile[@"bogies"],2,-_pitch/2,_pitch/2);
    const float *offsets = bogies.bytes;
    if (!(_pitch>=12 && _pitch<=19 && _axleSpacing>=1 && _axleSpacing<=3 && _halfGauge>=.65f && _halfGauge<=.8f) ||
        !offsets || offsets[0]>-2 || offsets[1]<2) {
        LCCityCorrupt(error);
        return nil;
    }
    _firstBogie = offsets[0];
    _lastBogie = offsets[1];
    id atlas = CoachImage(vehicles,@"rail/loop-coach.png",512,512,error);
    if (!atlas) return nil;
    id interior = CoachImage(vehicles,@"shared/upholstery.jpg",128,128,error);
    if (!interior) return nil;
    id rubber = CoachImage(vehicles,@"shared/window-trim.png",32,4,error);
    if (!rubber) return nil;
    id probe = CoachImage(vehicles,@"harbor-car-reflection.jpg",384,64,error);
    if (!probe) return nil;
    NSMutableArray *reflections = [NSMutableArray arrayWithCapacity:6];
    for (int i=0;i<6;++i) {
        CGImageRef face = CGImageCreateWithImageInRect((__bridge CGImageRef)probe,CGRectMake(i*64,0,64,64));
        if (!face) {
            LCCityCorrupt(error);
            return nil;
        }
        [reflections addObject:CFBridgingRelease(face)];
    }
    NSDictionary *maps = @{@"atlas":atlas,@"interior":interior,@"rubber":rubber};
    NSArray *slots = @[@"atlas",@"chrome",@"interior",@"rubber",@"window"];
    NSMutableDictionary *materials = [NSMutableDictionary dictionaryWithCapacity:slots.count];
    for (NSString *slot in slots) {
        BOOL window = [slot isEqualToString:@"window"];
        SCNMaterial *material = LCCityMaterial(window ? 0x637d83 : 0x797f81,NO);
        material.lightingModelName = SCNLightingModelBlinn;
        if (maps[slot]) material.diffuse.contents = maps[slot];
        material.diffuse.mipFilter = SCNFilterModeLinear;
        material.diffuse.maxAnisotropy = 4;
        if (window || [slot isEqualToString:@"atlas"] || [slot isEqualToString:@"chrome"]) {
            material.specular.contents = [LCPaint colorWithWhite:window ? .62 : .30 alpha:1];
            material.shininess = .62;
            material.reflective.contents = reflections;
            material.reflective.intensity = window ? .21 : .12;
            material.fresnelExponent = 2.4;
        }
        if (window) {
            material.doubleSided = YES;
            material.transparency = .38;
            material.writesToDepthBuffer = NO;
        }
        if (!window) LCUseVertexVisibility(material,NO);
        materials[slot] = material;
    }
    _geometry = CoachLOD(profile,@"parts",@"farParts",slots,_pitch,materials);
    _truck = CoachLOD(profile,@"bogieParts",@"farBogieParts",@[@"chrome",@"rubber"],_pitch,materials);
    if (!_geometry || !_truck) {
        LCCityCorrupt(error);
        return nil;
    }
    return self;
}

- (SCNNode *)mountWithTrucks:(NSArray<SCNNode *> **)trucks {
    SCNNode *root = [SCNNode node];
    root.name = @"Loop coach";
    for (SCNGeometry *section in _geometry) {
        SCNNode *node = [SCNNode nodeWithGeometry:section];
        if ([section.name isEqualToString:@"Rail coach window"]) {
            node.renderingOrder = 2;
            node.castsShadow = NO;
        }
        [root addChildNode:node];
    }
    NSMutableArray *bogies = [NSMutableArray arrayWithCapacity:2];
    for (int i=0;i<2;++i) {
        SCNNode *node = [SCNNode node];
        node.name = @"Loop coach truck";
        for (SCNGeometry *section in _truck) [node addChildNode:[SCNNode nodeWithGeometry:section]];
        [bogies addObject:node];
        [root addChildNode:node];
    }
    *trucks = bogies;
    return root;
}
@end
