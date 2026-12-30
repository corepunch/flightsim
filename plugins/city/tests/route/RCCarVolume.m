#import "Route.h"

// MARK: - Closed parked sedan
// Hand-fit inside the far body of vehicles/harbor-panel-sedan.json. One
// right-side contour in millimetres, mirrored across X. The glazing closes
// the cabin. Wheels, trim and hinges do not form part of the body shell.
static const int16_t side[][3]={
    {686,280,-2240},{697,437,-2290},{745,803,-2220},{827,930,-890},
    {626,1406,-328},{644,1407,955},{826,930,1400},{731,815,2145},
    {692,437,2210},{683,280,2150},{782,280,1400},{782,280,-890}
};
static const uint8_t panel[][3]={
    {11,0,1},{11,1,2},{11,2,3}, {11,3,6},{11,6,10},
    {3,4,5},{3,5,6}, {10,6,7},{10,7,8},{10,8,9}
};
enum { Side=sizeof(side)/sizeof(*side), Vertices=Side*2, Faces=2*Vertices-4 };

static void Validate(BOOL ok) {
    if (!ok) [NSException raise:@"CityCarShadow" format:@"Invalid or open sedan volume"];
}

static void Shell(RCFace faces[Faces]) {
    unsigned n=0;
    for (unsigned i=0;i<sizeof(panel)/sizeof(*panel);i++) {
        const uint8_t *p=panel[i];
        faces[n++]=(RCFace){p[0],p[1],p[2]};
        faces[n++]=(RCFace){p[2]+Side,p[1]+Side,p[0]+Side};
    }
    for (int i=0;i<Side;i++) {
        int j=(i+1)%Side;
        faces[n++]=(RCFace){j,i,i+Side};
        faces[n++]=(RCFace){j,i+Side,j+Side};
    }
    Validate(n==Faces);
}

RCSunVolume *RCParkedVolume(NSData *poses,simd_float3 sun,RCShadowAllocate allocate) {
    Validate(poses.length==4*sizeof(simd_float4x4));
    const simd_float4x4 *transforms=poses.bytes;
    RCFace shell[Faces];
    Shell(shell);
    simd_float3 points[Vertices];
    for (int i=0;i<Vertices;i++) {
        const int16_t *s=side[i%Side];
        points[i]=(simd_float3){i<Side ? s[0] : -s[0],s[1],s[2]}*.001f;
    }
    RCShadowMesh *mesh=[RCShadowMesh points:points count:Vertices faces:shell count:Faces closed:YES];
    RCShadowBatch *batch=[[RCShadowBatch alloc] initWithSun:sun];
    for (unsigned i=0;i<poses.length/sizeof(*transforms);i++) [batch add:mesh transform:transforms[i]];
    Validate(batch.isClosed);
    return [batch upload:allocate];
}
