#import "BreachDepotServices.h"
#import "BreachDepotMesh.h"
#import "../Game/BreachRules.h"
#import "Shared.h"

typedef enum { ServiceGrille, ServiceManifold, ServiceHatch, ServiceCatwalk } ServiceCell;
typedef struct { simd_float3 face; BOOL warm; } ServiceBay;
static const float MaxProjection = .56f;

// A textured insert sits at the back of a real metal frame. Borders pick up
// the same 3D key light as the joints; no new light is needed per bay.
static void Insert(DepotBatch *sheet, DepotBatch *recess, DepotBatch *metal,
                   simd_float3 mount, simd_float2 size, ServiceCell cell, BOOL atlas) {
    const simd_float3 up = {0,1,0}, across = {0,0,-1}, normal = {1,0,0};
    const float rim = .045f;
    const simd_float3 u = across*size.x*.5f, v = up*size.y*.5f;
    [recess boxAt:mount+normal*.037f size:(simd_float3){.075f,size.y+2*rim,size.x+2*rim}];
    const simd_float3 center = mount+normal*.078f;
    const simd_float3 p[] = {center-u-v,center+u-v,center+u+v,center-u+v};
    // The atlas is a 2×2 sheet (top row grille/manifold, bottom row hatch/catwalk).
    // Stay three texels inside a cell so filtering does not pull in the neighbor.
    const float pad = 3.f/512, left = atlas ? (cell%2)*.5f+pad : 0, top = atlas ? (cell/2)*.5f+pad : 0;
    const float right = atlas ? left+.5f-2*pad : 1, bottom = atlas ? top+.5f-2*pad : 1;
    const simd_float2 uv[] = {{left,bottom},{right,bottom},{right,top},{left,top}};
    [sheet quad:p textureCoordinates:uv];
    const simd_float3 lip = mount+normal*.086f;
    for (int sign=-1; sign<=1; sign+=2) {
        [metal boxAt:lip+sign*(v+up*rim*.5f) size:(simd_float3){.11f,rim,size.x+2*rim}];
        [metal boxAt:lip+sign*(u+across*rim*.5f) size:(simd_float3){.11f,size.y,rim}];
    }
}

// The curves share tangents with the straights. A pipe ends inside its mounts,
// so the swept mesh needs no end caps even when viewed from above.
static void Run(DepotBatch *metal, DepotBatch *joints, simd_float3 origin,
                float height, float halfSpan, float radius, int side) {
    enum { Steps=4, Points=2*(Steps+1)+2 };
    const float elbow=.23f, tail=.087f;
    const simd_float3 head={.30f,height,halfSpan}, foot={.30f,height,-halfSpan};
    const simd_float3 rise={0,side*elbow,0}, forward={0,0,-elbow};
    const DepotQuadratic bends[] = {{{head-rise,head,head+forward}},
                                    {{foot-forward,foot,foot-rise}}};
    simd_float3 p[Points], t[Points];
    int n=0;
    p[n]=origin+head-rise*(1+tail/elbow); t[n++]=simd_normalize(rise);
    for (int turn=0; turn<2; turn++) {
        const DepotQuadratic bend=bends[turn];
        for (int i=0; i<=Steps; i++) {
            const float s=(float)i/Steps;
            p[n]=origin+DepotCurvePoint(bend,s);
            t[n++]=simd_normalize(simd_mix(bend.points[1]-bend.points[0],
                                          bend.points[2]-bend.points[1],s));
        }
    }
    p[n]=origin+foot-rise*(1+tail/elbow); t[n++]=-simd_normalize(rise);
    [metal pipeThrough:p tangents:t count:n radius:radius];
    for (int sign=-1; sign<=1; sign+=2) {
        const simd_float3 socket=origin+(simd_float3){.15f,height-side*(elbow+tail),halfSpan*sign};
        [joints boxAt:socket size:(simd_float3){.49f,.15f,radius*2.7f}];
        // Squared collars keep the joints legible at gameplay distance.
        [joints boxAt:origin+(simd_float3){.30f,height,sign*(halfSpan-.44f)}
                  size:(simd_float3){radius*2.35f,radius*2.35f,.13f}];
    }
}

static SCNNode *BayNode(ServiceBay bay, SCNMaterial *inserts, BOOL atlas, SCNMaterial *metal,
                         SCNMaterial *recess, SCNMaterial *signal) {
    DepotBatch *art=[DepotBatch new], *trim=[DepotBatch new];
    DepotBatch *dark=[DepotBatch new], *lamp=[DepotBatch new];
    const simd_float3 p=bay.face;
    Insert(art,dark,trim,p+(simd_float3){0,.01f,1.12f},(simd_float2){.86f,.83f},
           bay.warm ? ServiceHatch : ServiceManifold,atlas);
    Insert(art,dark,trim,p+(simd_float3){0,0,0},(simd_float2){.96f,.86f},
           bay.warm ? ServiceGrille : ServiceHatch,atlas);
    Insert(art,dark,trim,p+(simd_float3){0,.015f,-1.13f},(simd_float2){.87f,.82f},
           bay.warm ? ServiceManifold : ServiceCatwalk,atlas);
    // Real louvers in their own slim exhaust gaps, separate from the illustrated cartridges.
    for (int side=-1; side<=1; side+=2) {
        const simd_float3 at=p+(simd_float3){.038f,.04f,side*.579f};
        [dark boxAt:at size:(simd_float3){.07f,.70f,.105f}];
        const simd_quatf slope=simd_quaternion(.28f,(simd_float3){0,0,1});
        for (int i=-2; i<=2; i++)
            [trim boxAt:at+(simd_float3){.05f,i*.119f,0}
                   size:(simd_float3){.075f,.036f,.105f} rotation:slope];
    }
    Run(trim,dark,p,.60f,1.82f,.090f,1);
    Run(trim,dark,p,-.55f,1.61f,.061f,-1);
    [dark boxAt:p+(simd_float3){.14f,-.21f,-1.83f} size:(simd_float3){.28f,.22f,.19f}];
    [lamp boxAt:p+(simd_float3){.290f,-.21f,-1.83f} size:(simd_float3){.024f,.085f,.097f}];
    SCNNode *node=[SCNNode node];
    NSArray<SCNMaterial *> *materials=@[inserts,metal,recess,signal];
    NSArray<DepotBatch *> *batches=@[art,trim,dark,lamp];
    for (int i=0; i<4; i++) {
        SCNNode *mesh=[batches[i] nodeWithMaterial:materials[i]];
        mesh.castsShadow=NO;
        [node addChildNode:mesh];
    }
    return node;
}

SCNNode *BreachDepotServices(NSURL *placements, SCNMaterial *inserts, BOOL atlas, SCNMaterial *metal,
                            SCNMaterial *recess, SCNMaterial *cool, SCNMaterial *warm) {
    SCNNode *root=[SCNNode node];
    root.name=@"Depot wall services";
    NSData *source=placements?[NSData dataWithContentsOfURL:placements]:nil;
    id layout=source?[NSJSONSerialization JSONObjectWithData:source options:0 error:NULL]:nil;
    for (id row in JSONArray(layout,@"bays")) {
        NSArray *face=JSONArray(row,@"face");
        if (face.count!=3 || ![face[0] isKindOfClass:NSNumber.class] ||
            ![face[1] isKindOfClass:NSNumber.class] || ![face[2] isKindOfClass:NSNumber.class]) continue;
        const ServiceBay bay={JSONVec3(row,@"face",(simd_float3){NAN,NAN,NAN}),JSONBool(row,@"warm",NO)};
        if (!isfinite(bay.face.x) || !isfinite(bay.face.y) || !isfinite(bay.face.z) ||
            bay.face.x+MaxProjection >= -BreachRouteHalfX) continue;
        [root addChildNode:BayNode(bay,inserts,atlas,metal,recess,bay.warm?warm:cool)];
    }
    return root;
}
