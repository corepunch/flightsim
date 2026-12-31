#import "CityRender.h"
#import "../../buildings/src/LCBuilding.h"

@implementation LCGaragePanelMesh {
    NSMutableData *_positions,*_normals,*_uvs,*_colors;
    NSMutableArray<SCNMaterial *> *_materials;
    NSMutableArray<NSMutableData *> *_triangles;
    LCPanelShade _shade;
    float _step;
}

- (instancetype)initWithStep:(float)step shade:(LCPanelShade)shade {
    if (!(self = [super init])) return nil;
    _step = step;
    _shade = [shade copy];
    _positions = [NSMutableData data];
    _normals = [NSMutableData data];
    _uvs = [NSMutableData data];
    _colors = [NSMutableData data];
    _materials = [NSMutableArray array];
    _triangles = [NSMutableArray array];
    return self;
}

- (void)panel:(simd_float3)origin across:(simd_float3)across up:(simd_float3)up material:(SCNMaterial *)material {
    NSUInteger slot = [_materials indexOfObjectIdenticalTo:material];
    if (slot==NSNotFound) {
        slot = _materials.count;
        [_materials addObject:material];
        [_triangles addObject:[NSMutableData data]];
    }
    simd_float3 normal = simd_normalize(simd_cross(across,up));
    BOOL metric = material.diffuse.wrapS==SCNWrapModeRepeat && material.diffuse.wrapT==SCNWrapModeRepeat;
    simd_float3 uAxis = simd_normalize(across), vAxis = simd_normalize(up);
    int columns = MAX(1,(int)ceilf(simd_length(across)/_step));
    int rows = MAX(1,(int)ceilf(simd_length(up)/_step));
    uint32_t start = (uint32_t)(_positions.length/sizeof(simd_float3)), stride = columns+1;
    for (int row=0;row<=rows;++row) {
        float v = (float)row/rows;
        for (int col=0;col<=columns;++col) {
            float u = (float)col/columns;
            simd_float3 p = origin+across*u+up*v;
            simd_float2 uv = metric ? (simd_float2){simd_dot(p,uAxis),-simd_dot(p,vAxis)} : (simd_float2){u,1-v};
            float light = _shade(p,normal);
            simd_float4 color = {light,light,light,1};
            [_positions appendBytes:&p length:sizeof(p)];
            [_normals appendBytes:&normal length:sizeof(normal)];
            [_uvs appendBytes:&uv length:sizeof(uv)];
            [_colors appendBytes:&color length:sizeof(color)];
        }
    }
    for (int row=0;row<rows;++row) {
        for (int col=0;col<columns;++col) {
            uint32_t a = start+row*stride+col;
            uint32_t indices[] = {a,a+1,a+stride+1,a,a+stride+1,a+stride};
            [_triangles[slot] appendBytes:indices length:sizeof(indices)];
        }
    }
}

- (void)box:(simd_float3)center size:(simd_float3)size surfaces:(NSArray<SCNMaterial *> *)surfaces exteriorHalfWidth:(float)width {
    simd_float3 l = center-size/2, h = center+size/2;
    simd_float3 x = {size.x,0,0}, y = {0,size.y,0}, z = {0,0,size.z};
    [self panel:(simd_float3){l.x,l.y,h.z} across:x up:y material:surfaces[0]];
    if (h.x<width-.001f) [self panel:(simd_float3){h.x,l.y,h.z} across:-z up:y material:surfaces[1]];
    [self panel:(simd_float3){h.x,l.y,l.z} across:-x up:y material:surfaces[2]];
    if (l.x>-width+.001f) [self panel:l across:z up:y material:surfaces[3]];
    [self panel:(simd_float3){l.x,h.y,h.z} across:x up:-z material:surfaces[4]];
    [self panel:l across:x up:z material:surfaces[5]];
}

- (SCNNode *)node {
    NSMutableArray *elements = [NSMutableArray arrayWithCapacity:_triangles.count];
    for (NSData *triangles in _triangles) {
        [elements addObject:[SCNGeometryElement geometryElementWithData:triangles
                                                          primitiveType:SCNGeometryPrimitiveTypeTriangles
                                                         primitiveCount:triangles.length/(3*sizeof(uint32_t))
                                                          bytesPerIndex:sizeof(uint32_t)]];
    }
    NSUInteger count = _positions.length/sizeof(simd_float3);
    NSArray *buffers = @[_positions,_normals,_uvs,_colors];
    NSArray *semantics = @[SCNGeometrySourceSemanticVertex,SCNGeometrySourceSemanticNormal,
                           SCNGeometrySourceSemanticTexcoord,SCNGeometrySourceSemanticColor];
    const unsigned components[] = {3,3,2,4};
    const NSUInteger strides[] = {sizeof(simd_float3),sizeof(simd_float3),sizeof(simd_float2),sizeof(simd_float4)};
    NSMutableArray *sources = [NSMutableArray arrayWithCapacity:4];
    for (NSUInteger i=0;i<buffers.count;++i) {
        [sources addObject:[SCNGeometrySource geometrySourceWithData:buffers[i] semantic:semantics[i] vectorCount:count
                                                    floatComponents:YES componentsPerVector:components[i]
                                                  bytesPerComponent:4 dataOffset:0 dataStride:strides[i]]];
    }
    SCNGeometry *geometry = [SCNGeometry geometryWithSources:sources elements:elements];
    for (SCNMaterial *material in _materials) LCUseVertexVisibility(material,NO);
    geometry.materials = _materials;
    return [SCNNode nodeWithGeometry:geometry];
}
@end

typedef struct { simd_float3 center,size; __unsafe_unretained SCNMaterial *finish; } GarageBlock;

@implementation LCCityGarage {
    id<HCityGate> _gate;
    LCRollingShutter *_shutter;
    float _lastLift;
}

- (instancetype)initWithBay:(LCGarage *)bay gate:(id<HCityGate>)gate parkingLetter:(SCNMaterial *)letter {
    if (!(self = [super init])) return nil;
    _gate = gate;
    float w = bay.width, r = w/2, d = bay.depth;
    float h = bay.lintel-gate.floor;
    simd_float2 center = bay.center, inward = bay.inward;
    _root = [SCNNode node];
    _root.simdPosition = LCAtHeight(center,gate.floor);
    _root.eulerAngles = SCNVector3Make(0,atan2f(-inward.x,-inward.y),0);
    SCNMaterial *concrete = LCArchitecturePhoto(@"concrete_wall_006",YES);
    concrete.multiply.contents = LCCityPaint(0xb6b4ae,1);
    SCNMaterial *trim = LCCityMaterial(0x454949,NO), *light = LCCityMaterial(0xfff3cf,YES);
    SCNMaterial *enamel = LCCityMaterial(0x246aa5,NO), *lipPaint = LCCityMaterial(0xdfd8c6,NO);
    NSMutableData *blocks = [NSMutableData data];
    NSMutableArray *finishes = [NSMutableArray array];
    void (^block)(simd_float3,simd_float3,SCNMaterial *) = ^(simd_float3 c,simd_float3 size,SCNMaterial *finish) {
        [finishes addObject:finish];
        GarageBlock solid = {c,size,finish};
        [blocks appendBytes:&solid length:sizeof(solid)];
    };
    LCFacadeCut cut = {{-r,r,0,h},d,NO};
    LCFacadeCutReveals(cut,^(LCFacadeReveal face) {
        if (face.edge==LCFacadeEdgeBase) return;
        float thickness = face.edge==LCFacadeEdgeHead ? .22f : .18f;
        simd_float3 normal = simd_normalize(simd_cross(face.up,face.across));
        simd_float3 diagonal = face.across+face.up-normal*thickness;
        block((face.origin+diagonal/2)*(simd_float3){1,1,-1},simd_abs(diagonal),concrete);
    });
    block((simd_float3){0,h/2,-d-.09f},(simd_float3){w,h,.18f},concrete);
    for (float z=-1.6f;z>-d;z-=3.6f) {
        block((simd_float3){0,h-.065f,z},(simd_float3){1.72f,.13f,.29f},trim);
        block((simd_float3){0,h-.14f,z},(simd_float3){1.6f,.03f,.21f},light);
    }
    for (int sign=-1;sign<=1;sign+=2) {
        block((simd_float3){sign*(r+.09f),h/2,.06f},(simd_float3){.18f,h,.36f},concrete);
        block((simd_float3){sign*(r-.035f),h/2,.025f},(simd_float3){.07f,h,.15f},trim);
    }
    block((simd_float3){0,h+.11f,.36f},(simd_float3){w+.36f,.22f,.72f},enamel);
    block((simd_float3){0,h+.24f,.37f},(simd_float3){w+.38f,.04f,.74f},lipPaint);
    block((simd_float3){0,h-.075f,.045f},(simd_float3){w,.15f,.18f},trim);
    NSNumber *exit = bay.exit;
    if (exit) block((simd_float3){0,h-.069f,.15f},(simd_float3){.38f,.078f,.035f},LCCityMaterial(exit.boolValue ? 0xa63120 : 0x23614d,NO));
    BOOL parking = !exit.boolValue;
    float x = r+.09f,y = h-.49f;
    if (parking) {
        block((simd_float3){x,y,.70f},(simd_float3){.16f,.90f,.92f},enamel);
        block((simd_float3){x,y+.46f,.70f},(simd_float3){.18f,.035f,.95f},lipPaint);
        block((simd_float3){x,y-.46f,.70f},(simd_float3){.18f,.035f,.95f},lipPaint);
    }
    const GarageBlock *solid = blocks.bytes;
    NSUInteger count = blocks.length/sizeof(*solid);
    NSMutableData *volumes = [NSMutableData dataWithLength:(count+1)*sizeof(HarborAOBox)];
    HarborAOBox *boxes = volumes.mutableBytes;
    for (NSUInteger i=0;i<count;++i) boxes[i] = (HarborAOBox){solid[i].center-solid[i].size/2,solid[i].center+solid[i].size/2};
    boxes[count] = (HarborAOBox){{-r-1,-1,-d},{r+1,0,1}};
    LCPanelShade shade = ^float(simd_float3 p,simd_float3 n) {
        return HarborContactVisibility(p,n,volumes.bytes,(int)count+1)*(1-.57f*simd_clamp(-p.z/5,0.f,1.f));
    };
    LCGaragePanelMesh *mesh = [[LCGaragePanelMesh alloc] initWithStep:.72f shade:shade];
    for (NSUInteger i=0;i<count;++i) {
        SCNMaterial *m = finishes[i];
        [mesh box:solid[i].center size:solid[i].size surfaces:@[m,m,m,m,m,m] exteriorHalfWidth:INFINITY];
    }
    if (parking) {
        for (int sign=-1;sign<=1;sign+=2) {
            [mesh panel:(simd_float3){x+sign*.09f,y-.43f,.70f+sign*.43f} across:(simd_float3){0,0,-sign*.86f}
                     up:(simd_float3){0,.86f,0} material:letter];
        }
    }
    [_root addChildNode:mesh.node];
    SCNMaterial *slats = LCCityMaterial(0x929491,NO), *lip = LCCityMaterial(0xb1b3b2,NO);
    slats.doubleSided = YES;
    LCGaragePanelMesh *curtain = [[LCGaragePanelMesh alloc] initWithStep:.52f shade:shade];
    [curtain panel:(simd_float3){-r,0,0} across:(simd_float3){w,0,0} up:(simd_float3){0,h,0} material:slats];
    for (float level=0;level<h;level+=.15f) {
        [curtain panel:(simd_float3){-r,level+.012f,.005f} across:(simd_float3){w,0,0} up:(simd_float3){0,.012f,0} material:lip];
        [curtain panel:(simd_float3){-r,level,.006f} across:(simd_float3){w,0,0}
                     up:(simd_float3){0,level==0 ? .07f : .012f,0} material:trim];
    }
    _shutter = [[LCRollingShutter alloc] initWithNode:curtain.node height:h];
    [_root addChildNode:_shutter.node];
    return self;
}

- (SCNNode *)shutterNode { return _shutter.node; }

- (void)updateEye:(simd_float3)eye {
    _root.hidden = !LCGarageVisible(eye,_root.simdPosition);
    if (_root.hidden || _lastLift==_gate.lift) return;
    _lastLift = _gate.lift;
    [_shutter setOpen:_lastLift];
}
@end
