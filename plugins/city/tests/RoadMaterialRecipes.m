#import "../../city-authoring/render/CityRender.h"
#import <stdlib.h>

static void Require(BOOL ok,NSString *message) {
    if (!ok) { fprintf(stderr,"FAIL: %s\n",message.UTF8String); exit(1); }
}
static BOOL Equal3(SCNVector3 a,SCNVector3 b) {
    return fabs(a.x-b.x)<1e-6 && fabs(a.y-b.y)<1e-6 && fabs(a.z-b.z)<1e-6;
}
static NSDictionary *Palette(NSArray *roots,simd_float2 low,id image,SCNMaterial *base) {
    LCStreetFinishes *library=[[LCStreetFinishes alloc] initWithRoots:roots low:low landCover:image];
    NSMutableDictionary *results=[NSMutableDictionary dictionary];
    for (NSString *name in @[@"lanes",@"bikeLane",@"paint",@"yellow",@"lot",@"asphaltLot",
                              @"sidewalk",@"trail",@"earth",@"lawn"])
        results[name]=[library finish:name deck:base cast:base];
    return results;
}
int main(int argc,const char *argv[]) { @autoreleasepool {
    if(argc!=2) return 2;
    NSArray *roots=@[[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]];
    // Exercise production texture bindings. These tests inspect configurations,
    // not rendered imagery; no complete city/simulation or graphics device required.
    id image=LCCityImage(roots,@"street-block/asphalt.jpg",0);
    SCNMaterial *base=LCCityMaterial(0xffffff,NO); base.diffuse.contents=image;
    simd_float2 low[]={ {-1000,-1000},{-750,-320} };
    NSDictionary *first=Palette(roots,low[0],image,base),*second=Palette(roots,low[1],image,base);
    NSArray *roads=@[@"lanes",@"bikeLane",@"paint",@"yellow",@"lot",@"asphaltLot"];
    NSMutableSet *recipes=[NSMutableSet set];
    for(NSString *name in roads) {
        SCNMaterial *m=first[name];
        Require(m!=nil,[@"Missing " stringByAppendingString:name]);
        Require([m.shaderModifiers isEqual:[second[name] shaderModifiers]],@"Road source depends on map");
        [recipes addObject:m.shaderModifiers];
        Require([m.lightingModelName isEqual:SCNLightingModelLambert] && m.writesToDepthBuffer,@"Lost lighting or depth");
    }
    Require(recipes.count==4,@"Six road styles should share four distinct shader recipes");
    SCNMaterial *white=first[@"paint"],*yellow=first[@"yellow"],*lot=first[@"lot"],*asphaltLot=first[@"asphaltLot"];
    Require([white.shaderModifiers isEqual:yellow.shaderModifiers] && [lot.shaderModifiers isEqual:asphaltLot.shaderModifiers],@"Duplicate tinted shader source");
    Require(white!=yellow && lot!=asphaltLot,@"Merged mutable material state");
    Require([white valueForKey:@"marking"]==[yellow valueForKey:@"marking"],@"Duplicate marking sampler");
    SCNVector3 wt=[[white valueForKey:@"markingTint"] SCNVector3Value],yt=[[yellow valueForKey:@"markingTint"] SCNVector3Value];
    Require(Equal3(wt,SCNVector3Make(1,1,1)) && Equal3(yt,SCNVector3Make(1,.62,.035)),@"Invalid road paint tints");
    Require(fabsf([[lot valueForKey:@"lotBlend"] floatValue]-.72f)<1e-6 && fabsf([[asphaltLot valueForKey:@"lotBlend"] floatValue]-.12f)<1e-6,@"Invalid parking finish");
    for(NSString *name in @[@"sidewalk",@"trail",@"earth",@"lawn"]) {
        SCNMaterial *m=first[name],*n=second[name];
        Require([m.shaderModifiers isEqual:n.shaderModifiers],@"Land source depends on map coordinates");
        for (NSUInteger i=0;i<2;++i) {
            SCNMaterial *material=i?n:m;
            // Street and building lighting palettes copy a base before adding a stage.
            NSValue *value=[[material copy] valueForKey:@"landCoverBounds"];
            SCNVector4 b=value.SCNVector4Value;
            Require(b.x==low[i].x && b.y==low[i].y && b.z==-2*low[i].x && b.w==-2*low[i].y,@"Copied material lost map registration");
        }
    }
    puts("PASS: six real road materials, four programs at the recipe boundary; two map extents share land sources and preserve independent bounds.");
    return 0;
} }
