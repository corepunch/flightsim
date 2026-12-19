#import <SceneKit/SceneKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Outward faces of an axis-aligned box. +Z is the street side of a building.
typedef NS_ENUM(int, LCFace) {
    LCFaceFront = 0,
    LCFaceBack,
    LCFaceRight,
    LCFaceLeft,
    LCFaceTop,
    LCFaceBottom
};

@interface LCMeshBuilder : NSObject

- (NSInteger)addMaterial:(SCNMaterial *)material;

/// CCW quad. If the winding does not face `expected`, it is flipped.
/// UVs stay attached to their corners.
- (void)addQuadA:(SCNVector3)a
               b:(SCNVector3)b
               c:(SCNVector3)c
               d:(SCNVector3)d
             uvA:(CGPoint)uvA
             uvB:(CGPoint)uvB
             uvC:(CGPoint)uvC
             uvD:(CGPoint)uvD
        material:(NSInteger)material
        expected:(SCNVector3)expected;

- (void)addTriangleA:(SCNVector3)a
                   b:(SCNVector3)b
                   c:(SCNVector3)c
                 uvA:(CGPoint)uvA
                 uvB:(CGPoint)uvB
                 uvC:(CGPoint)uvC
            material:(NSInteger)material
            expected:(SCNVector3)expected;

/// Grid on one face of the box [min, max]. Each cell gets UV 0–1.
/// `mirrorOdd` flips U on odd columns so neighboring photo tiles meet on the same edge.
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
      mirrorOdd:(BOOL)mirrorOdd;

- (void)addBoxMin:(SCNVector3)lo max:(SCNVector3)hi material:(NSInteger)material;

- (SCNGeometry *)geometry;

@end

NS_ASSUME_NONNULL_END
