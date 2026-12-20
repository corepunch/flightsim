#import "BreachActors.h"

// USDZ rigs without an animation can keep the template's bones after -clone.
// Match by position in the copied hierarchy, independent of joint names.
static void MapRigNodes(SCNNode *source, SCNNode *clone, NSMapTable<SCNNode *, SCNNode *> *copies) {
    [copies setObject:clone forKey:source];
    NSArray<SCNNode *> *children = clone.childNodes;
    NSUInteger index = 0;
    for (SCNNode *child in source.childNodes) MapRigNodes(child, children[index++], copies);
}

SCNNode *BreachCloneRig(SCNNode *templateNode) {
    SCNNode *rig = [templateNode clone];
    SCNNode *armor = [templateNode childNodeWithName:@"Armor" recursively:YES];
    SCNSkinner *source = armor.skinner;
    if (!source) return rig;

    NSMapTable *copies = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality
                                              valueOptions:NSPointerFunctionsStrongMemory];
    MapRigNodes(templateNode, rig, copies);
    NSMutableArray<SCNNode *> *bones = [NSMutableArray arrayWithCapacity:source.bones.count];
    for (SCNNode *bone in source.bones) [bones addObject:[copies objectForKey:bone]];
    SCNSkinner *skin = [SCNSkinner skinnerWithBaseGeometry:source.baseGeometry ?: armor.geometry
                                                   bones:bones boneInverseBindTransforms:source.boneInverseBindTransforms
                                             boneWeights:source.boneWeights boneIndices:source.boneIndices];
    skin.baseGeometryBindTransform = source.baseGeometryBindTransform;
    if (source.skeleton) skin.skeleton = [copies objectForKey:source.skeleton];
    SCNNode *copy = [copies objectForKey:armor];
    copy.skinner = skin;
    return rig;
}
