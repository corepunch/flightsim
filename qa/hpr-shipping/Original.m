#import "CityRender.h"
#import "LCBuilding.h"
static void RequireProp(BOOL valid,NSString *path) {
    if (!valid) [NSException raise:NSInternalInconsistencyException format:@"Missing or invalid prop: %@",path];
}

static uint32_t PropWord(NSData *data,NSUInteger *cursor,NSString *path) {
    RequireProp(*cursor<=data.length && data.length-*cursor>=4,path);
    uint32_t value;
    memcpy(&value,(const uint8_t *)data.bytes+*cursor,4);
    *cursor += 4;
    return value;
}

NSArray<SCNGeometry *> *OriginalPropModels(NSArray<NSURL *> *roots,NSString *path,NSDictionary<NSNumber *,SCNMaterial *> *finishes) {
    NSData *data;
    for (NSURL *root in roots) {
        data = [NSData dataWithContentsOfURL:[root URLByAppendingPathComponent:[path stringByAppendingPathExtension:@"hprop"]]
                                    options:NSDataReadingMappedIfSafe error:NULL];
        if (data) break;
    }
    RequireProp(data.length>=4 && !memcmp(data.bytes,"HPR5",4),path);
    for (SCNMaterial *material in finishes.allValues) LCUseVertexVisibility(material,NO);
    NSMutableArray *models = [NSMutableArray arrayWithCapacity:2];
    NSUInteger cursor = 4;
    while (cursor<data.length) {
        NSUInteger vertices = PropWord(data,&cursor,path), groups = PropWord(data,&cursor,path), stride = 32;
        RequireProp(vertices && vertices<=65536 && groups && groups<=finishes.count,path);
        NSMutableArray<NSNumber *> *counts = [NSMutableArray arrayWithCapacity:groups];
        NSMutableArray *materials = [NSMutableArray arrayWithCapacity:groups];
        NSUInteger total = 0;
        for (NSUInteger i=0;i<groups;++i) {
            NSNumber *slot = @(PropWord(data,&cursor,path));
            NSUInteger indices = PropWord(data,&cursor,path);
            RequireProp(indices && indices%3==0 && finishes[slot],path);
            [counts addObject:@(indices)];
            [materials addObject:finishes[slot]];
            total += indices;
        }
        NSUInteger indexStart = cursor+stride*vertices;
        NSUInteger colorStart = indexStart+2*total;
        NSUInteger end = (colorStart+vertices+3)&~(NSUInteger)3;
        RequireProp(end<=data.length,path);
        NSArray *semantics = @[SCNGeometrySourceSemanticVertex,SCNGeometrySourceSemanticNormal,SCNGeometrySourceSemanticTexcoord];
        NSMutableArray *sources = [NSMutableArray arrayWithCapacity:4];
        for (NSUInteger i=0;i<semantics.count;++i) {
            [sources addObject:[SCNGeometrySource geometrySourceWithData:data semantic:semantics[i] vectorCount:vertices
                                                        floatComponents:YES componentsPerVector:i==2 ? 2 : 3
                                                      bytesPerComponent:4 dataOffset:cursor+12*i dataStride:stride]];
        }
        [sources addObject:LCVertexAO([data subdataWithRange:NSMakeRange(colorStart,vertices)])];
        NSMutableArray *elements = [NSMutableArray arrayWithCapacity:groups];
        for (NSNumber *count in counts) {
            NSUInteger indices = count.unsignedIntegerValue;
            const uint8_t *raw = (const uint8_t *)data.bytes+indexStart;
            for (NSUInteger i=0;i<indices;++i) {
                uint16_t index;
                memcpy(&index,raw+i*sizeof(index),sizeof(index));
                RequireProp(index<vertices,path);
            }
            NSData *indexData = [data subdataWithRange:NSMakeRange(indexStart,indices*2)];
            [elements addObject:[SCNGeometryElement geometryElementWithData:indexData primitiveType:SCNGeometryPrimitiveTypeTriangles
                                                           primitiveCount:indices/3 bytesPerIndex:2]];
            indexStart += indices*2;
        }
        SCNGeometry *geometry = [SCNGeometry geometryWithSources:sources elements:elements];
        geometry.materials = materials;
        [models addObject:geometry];
        cursor = end;
    }
    RequireProp(models.count==1 || models.count==2,path);
    return models;
}
