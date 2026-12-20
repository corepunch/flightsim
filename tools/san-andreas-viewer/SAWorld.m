#import "Viewer.h"

@implementation SAPlacement
@end

// MARK: - Prepared data

static BOOL Numbers(NSArray *values, NSUInteger count) {
    if (![values isKindOfClass:NSArray.class] || values.count != count) return NO;
    for (id value in values) if (![value isKindOfClass:NSNumber.class]) return NO;
    return YES;
}

static simd_float3 Triple(NSArray<NSNumber *> *values, NSUInteger i) {
    return (simd_float3){values[i].floatValue, values[i+1].floatValue, values[i+2].floatValue};
}

static SAPlacement *ReadPlacement(NSArray *row) {
    if (![row isKindOfClass:NSArray.class] || (row.count != 9 && row.count != 12) ||
        ![row[0] isKindOfClass:NSString.class] || ![row[1] isKindOfClass:NSString.class]) return nil;
    for (NSUInteger i = 2; i < row.count; i++) if (![row[i] isKindOfClass:NSNumber.class]) return nil;
    SAPlacement *item = [SAPlacement new];
    item.model = row[0];
    item.dictionary = row[1];
    item.position = Triple(row, 2);
    item.rotation = simd_quaternion(-[row[5] floatValue], -[row[6] floatValue],
                                    -[row[7] floatValue], [row[8] floatValue]);
    item.scale = row.count == 12 ? Triple(row, 9) : (simd_float3){1, 1, 1};
    return item;
}

@implementation SAWorld {
    NSMutableDictionary<NSString *, SCNNode *> *_models;
}

- (instancetype)initWithDirectory:(NSURL *)directory error:(NSError **)error {
    if (!(self = [super init])) return nil;
    _directory = directory;
    NSURL *url = [directory URLByAppendingPathComponent:@"world.plist"];
    NSData *data = [NSData dataWithContentsOfURL:url options:0 error:error];
    if (!data) return nil;
    NSDictionary *world = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:error];
    if (!world) return nil;
    NSArray *rows = [world isKindOfClass:NSDictionary.class] ? world[@"instances"] : nil;
    NSMutableArray<SAPlacement *> *items = [NSMutableArray array];
    if ([rows isKindOfClass:NSArray.class]) {
        for (NSArray *row in rows) {
            SAPlacement *item = ReadPlacement(row);
            if (item) [items addObject:item];
        }
    }
    if (!items.count) {
        if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadCorruptFileError
            userInfo:@{NSLocalizedDescriptionKey: @"The selected folder does not contain a valid viewer world."}];
        return nil;
    }
    _placements = [items copy];
    _models = [NSMutableDictionary dictionary];
    _city = [world[@"city"] isKindOfClass:NSString.class] ? world[@"city"] : @"San Andreas";
    _spawn = (simd_float3){2495, -1685, 35};
    if (Numbers(world[@"spawn"], 3)) {
        _spawn = Triple(world[@"spawn"], 0);
    } else if ([world[@"area"] isKindOfClass:NSNumber.class] && [world[@"area"] integerValue]) {
        _spawn = _placements.firstObject.position + (simd_float3){0, -20, 10};
    }
    return self;
}

// MARK: - Meshes and materials

static SCNGeometrySource *Source(NSData *data, SCNGeometrySourceSemantic semantic, NSUInteger components) {
    NSUInteger stride = components * sizeof(float);
    return [SCNGeometrySource geometrySourceWithData:data semantic:semantic vectorCount:data.length / stride
        floatComponents:YES componentsPerVector:components bytesPerComponent:sizeof(float) dataOffset:0 dataStride:stride];
}

- (SCNMaterial *)materialForMesh:(NSDictionary *)mesh dictionary:(NSString *)txd {
    SCNMaterial *material = [SCNMaterial material];
    material.lightingModelName = SCNLightingModelConstant;
    material.doubleSided = YES;
    material.fillMode = _wireframe ? SCNFillModeLines : SCNFillModeFill;
    NSString *texture = mesh[@"texture"];
    if ([texture isKindOfClass:NSString.class] && texture.length) {
        material.name = texture;
        for (NSString *folder in @[txd, @"_shared"]) {
            NSString *file = [NSString stringWithFormat:@"textures/%@/%@.png", folder, texture];
            NSImage *image = [[NSImage alloc] initWithContentsOfURL:[_directory URLByAppendingPathComponent:file]];
            if (image) {
                material.diffuse.contents = image;
                break;
            }
        }
    }
    material.diffuse.wrapS = SCNWrapModeRepeat;
    material.diffuse.wrapT = SCNWrapModeRepeat;
    NSArray<NSNumber *> *color = mesh[@"color"];
    if (!material.diffuse.contents && Numbers(color, 4)) {
        material.diffuse.contents = [NSColor colorWithSRGBRed:color[0].floatValue / 255.f green:color[1].floatValue / 255.f
            blue:color[2].floatValue / 255.f alpha:color[3].floatValue / 255.f];
    }
    return material;
}

- (SCNNode *)partForMesh:(NSDictionary *)mesh dictionary:(NSString *)txd {
    NSData *positions = mesh[@"positions"], *indices = mesh[@"indices"];
    if (![positions isKindOfClass:NSData.class] || ![indices isKindOfClass:NSData.class] ||
        positions.length % 12 || indices.length % 12) return nil;
    NSUInteger count = positions.length / 12;
    NSMutableArray *sources = [NSMutableArray arrayWithObject:Source(positions, SCNGeometrySourceSemanticVertex, 3)];
    NSData *normals = mesh[@"normals"], *uv = mesh[@"uv"], *colors = mesh[@"colors"];
    if ([normals isKindOfClass:NSData.class] && normals.length == count * 12)
        [sources addObject:Source(normals, SCNGeometrySourceSemanticNormal, 3)];
    if ([uv isKindOfClass:NSData.class] && uv.length == count * 8)
        [sources addObject:Source(uv, SCNGeometrySourceSemanticTexcoord, 2)];
    if ([colors isKindOfClass:NSData.class] && colors.length == count * 4) {
        // Liberty City prelights are additive. Preserve the original opacity.
        float ambient = [_city isEqualToString:@"Liberty City"] ? 0.62f : 0;
        NSMutableData *expanded = [NSMutableData dataWithLength:colors.length * sizeof(float)];
        const uint8_t *bytes = colors.bytes;
        float *values = expanded.mutableBytes;
        for (NSUInteger i = 0; i < colors.length; i++)
            values[i] = fminf(1, bytes[i] / 255.f + (i % 4 == 3 ? 0 : ambient));
        [sources addObject:Source(expanded, SCNGeometrySourceSemanticColor, 4)];
    }
    SCNGeometryElement *element = [SCNGeometryElement geometryElementWithData:indices
        primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:indices.length / 12 bytesPerIndex:4];
    SCNGeometry *geometry = [SCNGeometry geometryWithSources:sources elements:@[element]];
    geometry.materials = @[[self materialForMesh:mesh dictionary:txd]];
    SCNNode *part = [SCNNode nodeWithGeometry:geometry];
    NSArray<NSNumber *> *matrix = mesh[@"transform"];
    if (Numbers(matrix, 16)) {
        simd_float4x4 transform;
        for (int i = 0; i < 16; i++) transform.columns[i / 4][i % 4] = matrix[i].floatValue;
        part.simdTransform = transform;
    }
    return part;
}

// MARK: - Model cache

static NSString *ModelKey(SAPlacement *item) {
    return [NSString stringWithFormat:@"%@:%@", item.model, item.dictionary];
}

- (SCNNode *)modelForPlacement:(SAPlacement *)item {
    NSString *key = ModelKey(item);
    SCNNode *root = _models[key];
    if (root) return root;
    NSString *path = [NSString stringWithFormat:@"models/%@.plist", item.model];
    NSArray *meshes = [NSArray arrayWithContentsOfURL:[_directory URLByAppendingPathComponent:path] error:NULL];
    if (!meshes) return nil;
    root = [SCNNode node];
    for (NSDictionary *mesh in meshes) {
        if (![mesh isKindOfClass:NSDictionary.class]) continue;
        SCNNode *part = [self partForMesh:mesh dictionary:item.dictionary];
        if (part) [root addChildNode:part];
    }
    _models[key] = root;
    return root;
}

- (void)trimModelsToIndexes:(NSIndexSet *)indexes {
    if (_models.count <= 800) return;
    NSMutableSet *nearby = [NSMutableSet set];
    [indexes enumerateIndexesUsingBlock:^(NSUInteger index, BOOL *unused __unused) {
        [nearby addObject:ModelKey(self->_placements[index])];
    }];
    for (NSString *key in _models.allKeys) if (![nearby containsObject:key]) [_models removeObjectForKey:key];
}

- (void)setWireframe:(BOOL)wireframe {
    _wireframe = wireframe;
    // Cloned instances share the template's geometry and materials.
    for (SCNNode *root in _models.objectEnumerator) {
        for (SCNNode *node in root.childNodes) {
            for (SCNMaterial *material in node.geometry.materials)
                material.fillMode = wireframe ? SCNFillModeLines : SCNFillModeFill;
        }
    }
}
@end
