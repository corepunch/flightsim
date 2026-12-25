#import <SceneKit/SceneKit.h>
#import <Metal/Metal.h>
NSArray<SCNGeometry *> *LCPackedPropFile(NSArray<NSURL *> *roots,NSString *path,NSDictionary<NSNumber *,SCNMaterial *> *finishes,id<MTLDevice> device);
NSArray<SCNGeometry *> *LCBuildPropLevels(NSArray<NSURL *> *roots,NSString *path,NSDictionary<NSNumber *,SCNMaterial *> *finishes,id<MTLDevice> device);
NSArray<SCNGeometry *> *LCBuildPlantKit(NSArray<NSURL *> *roots,id<MTLDevice> device);
