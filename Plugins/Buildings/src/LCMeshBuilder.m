#import "LCMeshBuilder.h"
#import "LCMath.h"
#import <stddef.h>

typedef struct {
    float px, py, pz;
    float nx, ny, nz;
    float u, v;
} LCVert;

@implementation LCMeshBuilder {
    NSMutableArray<SCNMaterial *> *_materials;
    NSMutableArray<NSMutableData *> *_buckets;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _materials = [NSMutableArray array];
        _buckets = [NSMutableArray array];
    }
    return self;
}

- (NSInteger)addMaterial:(SCNMaterial *)material {
    [_materials addObject:material];
    [_buckets addObject:[NSMutableData data]];
    return (NSInteger)_materials.count - 1;
}

- (void)append:(LCVert)v material:(NSInteger)material {
    if (material < 0 || material >= (NSInteger)_buckets.count) {
        return;
    }
    [_buckets[material] appendBytes:&v length:sizeof(v)];
}

- (LCVert)vert:(SCNVector3)p normal:(SCNVector3)n uv:(CGPoint)uv {
    LCVert v;
    v.px = p.x;
    v.py = p.y;
    v.pz = p.z;
    v.nx = n.x;
    v.ny = n.y;
    v.nz = n.z;
    v.u = (float)uv.x;
    v.v = (float)uv.y;
    return v;
}

- (void)addTriangleA:(SCNVector3)a
                   b:(SCNVector3)b
                   c:(SCNVector3)c
                 uvA:(CGPoint)uvA
                 uvB:(CGPoint)uvB
                 uvC:(CGPoint)uvC
            material:(NSInteger)material
            expected:(SCNVector3)expected {
    SCNVector3 cr = lc_cross(lc_sub(b, a), lc_sub(c, a));
    if (lc_length(cr) < 1e-8f) {
        return;
    }
    SCNVector3 n = lc_norm(cr);
    if (lc_dot(n, expected) < 0.5f) {
        SCNVector3 tb = b;
        b = c;
        c = tb;
        CGPoint tub = uvB;
        uvB = uvC;
        uvC = tub;
        n = lc_norm(lc_cross(lc_sub(b, a), lc_sub(c, a)));
    }
    NSCAssert(lc_dot(n, expected) > 0.5f, @"triangle winding");
    [self append:[self vert:a normal:n uv:uvA] material:material];
    [self append:[self vert:b normal:n uv:uvB] material:material];
    [self append:[self vert:c normal:n uv:uvC] material:material];
}

- (void)addQuadA:(SCNVector3)a
               b:(SCNVector3)b
               c:(SCNVector3)c
               d:(SCNVector3)d
             uvA:(CGPoint)uvA
             uvB:(CGPoint)uvB
             uvC:(CGPoint)uvC
             uvD:(CGPoint)uvD
        material:(NSInteger)material
        expected:(SCNVector3)expected {
    SCNVector3 cr = lc_cross(lc_sub(b, a), lc_sub(d, a));
    if (lc_length(cr) < 1e-8f) {
        return;
    }
    if (lc_dot(cr, expected) < 0.f) {
        SCNVector3 tb = b;
        b = d;
        d = tb;
        CGPoint tub = uvB;
        uvB = uvD;
        uvD = tub;
    }
    [self addTriangleA:a b:b c:c uvA:uvA uvB:uvB uvC:uvC material:material expected:expected];
    [self addTriangleA:a b:c c:d uvA:uvA uvB:uvC uvC:uvD material:material expected:expected];
}

static void LCSortPair(float *a, float *b) {
    if (*a > *b) {
        float t = *a;
        *a = *b;
        *b = t;
    }
}

- (void)addFace:(LCFace)face
           minX:(float)minX
           maxX:(float)maxX
           minY:(float)minY
           maxY:(float)maxY
           minZ:(float)minZ
           maxZ:(float)maxZ
         tilesU:(int)tilesU
         tilesV:(int)tilesV
       material:(NSInteger)material
        invertU:(BOOL)invertU
      mirrorOdd:(BOOL)mirrorOdd {
    if (material < 0) {
        return;
    }
    LCSortPair(&minX, &maxX);
    LCSortPair(&minY, &maxY);
    LCSortPair(&minZ, &maxZ);
    float dx = maxX - minX;
    float dy = maxY - minY;
    float dz = maxZ - minZ;
    switch (face) {
        case LCFaceFront:
        case LCFaceBack:
            if (dx < 1e-5f || dy < 1e-5f) return;
            break;
        case LCFaceLeft:
        case LCFaceRight:
            if (dz < 1e-5f || dy < 1e-5f) return;
            break;
        case LCFaceTop:
        case LCFaceBottom:
            if (dx < 1e-5f || dz < 1e-5f) return;
            break;
    }
    if (tilesU < 1) tilesU = 1;
    if (tilesV < 1) tilesV = 1;
    if (tilesU > 96) tilesU = 96;
    if (tilesV > 96) tilesV = 96;

    for (int j = 0; j < tilesV; j++) {
        float fv0 = (float)j / (float)tilesV;
        float fv1 = (float)(j + 1) / (float)tilesV;
        for (int i = 0; i < tilesU; i++) {
            float fu0 = (float)i / (float)tilesU;
            float fu1 = (float)(i + 1) / (float)tilesU;
            BOOL flip = invertU ^ (mirrorOdd && (i & 1));
            float u0 = flip ? 1.f : 0.f;
            float u1 = flip ? 0.f : 1.f;
            // NSImage puts texture v=0 at the top. Upright wall photos need v=1
            // on the low edge. Roof faces keep v growing toward the back.
            BOOL wall = (face == LCFaceFront || face == LCFaceBack
                         || face == LCFaceLeft || face == LCFaceRight);
            float vv0 = wall ? 1.f : 0.f;
            float vv1 = wall ? 0.f : 1.f;
            CGPoint uvA = CGPointMake(u0, vv0);
            CGPoint uvB = CGPointMake(u1, vv0);
            CGPoint uvC = CGPointMake(u1, vv1);
            CGPoint uvD = CGPointMake(u0, vv1);

            float x0 = minX + dx * fu0;
            float x1 = minX + dx * fu1;
            float y0 = minY + dy * fv0;
            float y1 = minY + dy * fv1;
            // U on side faces runs from the street (max Z) toward the back.
            float zFront = maxZ + (minZ - maxZ) * fu0;
            float zBack = maxZ + (minZ - maxZ) * fu1;
            float zF = maxZ + (minZ - maxZ) * fv0;
            float zB = maxZ + (minZ - maxZ) * fv1;

            SCNVector3 a, b, c, d, expected;
            switch (face) {
                case LCFaceFront:
                    a = lc_v(x0, y0, maxZ);
                    b = lc_v(x1, y0, maxZ);
                    c = lc_v(x1, y1, maxZ);
                    d = lc_v(x0, y1, maxZ);
                    expected = lc_v(0, 0, 1);
                    break;
                case LCFaceBack:
                    a = lc_v(x1, y0, minZ);
                    b = lc_v(x0, y0, minZ);
                    c = lc_v(x0, y1, minZ);
                    d = lc_v(x1, y1, minZ);
                    expected = lc_v(0, 0, -1);
                    break;
                case LCFaceRight:
                    a = lc_v(maxX, y0, zFront);
                    b = lc_v(maxX, y0, zBack);
                    c = lc_v(maxX, y1, zBack);
                    d = lc_v(maxX, y1, zFront);
                    expected = lc_v(1, 0, 0);
                    break;
                case LCFaceLeft:
                    a = lc_v(minX, y0, zBack);
                    b = lc_v(minX, y0, zFront);
                    c = lc_v(minX, y1, zFront);
                    d = lc_v(minX, y1, zBack);
                    expected = lc_v(-1, 0, 0);
                    break;
                case LCFaceTop:
                    a = lc_v(x0, maxY, zF);
                    b = lc_v(x1, maxY, zF);
                    c = lc_v(x1, maxY, zB);
                    d = lc_v(x0, maxY, zB);
                    expected = lc_v(0, 1, 0);
                    break;
                case LCFaceBottom:
                    a = lc_v(x0, minY, zB);
                    b = lc_v(x1, minY, zB);
                    c = lc_v(x1, minY, zF);
                    d = lc_v(x0, minY, zF);
                    expected = lc_v(0, -1, 0);
                    break;
            }
            [self addQuadA:a b:b c:c d:d uvA:uvA uvB:uvB uvC:uvC uvD:uvD
                  material:material expected:expected];
        }
    }
}

- (void)addBoxMin:(SCNVector3)lo max:(SCNVector3)hi material:(NSInteger)material {
    [self addFace:LCFaceFront minX:lo.x maxX:hi.x minY:lo.y maxY:hi.y minZ:lo.z maxZ:hi.z
           tilesU:1 tilesV:1 material:material invertU:NO mirrorOdd:NO];
    [self addFace:LCFaceBack minX:lo.x maxX:hi.x minY:lo.y maxY:hi.y minZ:lo.z maxZ:hi.z
           tilesU:1 tilesV:1 material:material invertU:NO mirrorOdd:NO];
    [self addFace:LCFaceRight minX:lo.x maxX:hi.x minY:lo.y maxY:hi.y minZ:lo.z maxZ:hi.z
           tilesU:1 tilesV:1 material:material invertU:NO mirrorOdd:NO];
    [self addFace:LCFaceLeft minX:lo.x maxX:hi.x minY:lo.y maxY:hi.y minZ:lo.z maxZ:hi.z
           tilesU:1 tilesV:1 material:material invertU:NO mirrorOdd:NO];
    [self addFace:LCFaceTop minX:lo.x maxX:hi.x minY:lo.y maxY:hi.y minZ:lo.z maxZ:hi.z
           tilesU:1 tilesV:1 material:material invertU:NO mirrorOdd:NO];
    [self addFace:LCFaceBottom minX:lo.x maxX:hi.x minY:lo.y maxY:hi.y minZ:lo.z maxZ:hi.z
           tilesU:1 tilesV:1 material:material invertU:NO mirrorOdd:NO];
}

- (SCNGeometry *)geometry {
    NSMutableData *all = [NSMutableData data];
    NSMutableArray<SCNGeometryElement *> *elements = [NSMutableArray array];
    NSMutableArray<SCNMaterial *> *used = [NSMutableArray array];
    uint32_t base = 0;
    for (NSUInteger i = 0; i < _buckets.count; i++) {
        NSData *bucket = _buckets[i];
        NSUInteger verts = bucket.length / sizeof(LCVert);
        if (verts == 0) {
            continue;
        }
        NSCAssert(verts % 3 == 0, @"triangle list");
        NSMutableData *idx = [NSMutableData dataWithLength:verts * sizeof(uint32_t)];
        uint32_t *ip = idx.mutableBytes;
        for (NSUInteger v = 0; v < verts; v++) {
            ip[v] = base + (uint32_t)v;
        }
        SCNGeometryElement *el = [SCNGeometryElement geometryElementWithData:idx
                                                                primitiveType:SCNGeometryPrimitiveTypeTriangles
                                                               primitiveCount:verts / 3
                                                                bytesPerIndex:sizeof(uint32_t)];
        [elements addObject:el];
        [used addObject:_materials[i]];
        [all appendData:bucket];
        base += (uint32_t)verts;
    }
    if (base == 0) {
        return [SCNGeometry geometry];
    }
    NSUInteger count = base;
    SCNGeometrySource *pos = [SCNGeometrySource geometrySourceWithData:all
                                                              semantic:SCNGeometrySourceSemanticVertex
                                                           vectorCount:count
                                                       floatComponents:YES
                                                   componentsPerVector:3
                                                     bytesPerComponent:sizeof(float)
                                                            dataOffset:offsetof(LCVert, px)
                                                            dataStride:sizeof(LCVert)];
    SCNGeometrySource *nrm = [SCNGeometrySource geometrySourceWithData:all
                                                              semantic:SCNGeometrySourceSemanticNormal
                                                           vectorCount:count
                                                       floatComponents:YES
                                                   componentsPerVector:3
                                                     bytesPerComponent:sizeof(float)
                                                            dataOffset:offsetof(LCVert, nx)
                                                            dataStride:sizeof(LCVert)];
    SCNGeometrySource *uvs = [SCNGeometrySource geometrySourceWithData:all
                                                              semantic:SCNGeometrySourceSemanticTexcoord
                                                           vectorCount:count
                                                       floatComponents:YES
                                                   componentsPerVector:2
                                                     bytesPerComponent:sizeof(float)
                                                            dataOffset:offsetof(LCVert, u)
                                                            dataStride:sizeof(LCVert)];
    SCNGeometry *geo = [SCNGeometry geometryWithSources:@[pos, nrm, uvs] elements:elements];
    geo.materials = used;
    geo.subdivisionLevel = 0;
    return geo;
}

@end
