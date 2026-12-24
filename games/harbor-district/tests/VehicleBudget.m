#import "Checks.h"

// Count geometry submitted by a mounted car, including every wheel instance.
// Sections count SceneKit elements before renderer passes and batching.
static void Visit(SCNNode *node, HVehicleBudget *cost) {
    if (node.hidden) return;
    SCNGeometry *geometry = node.geometry;
    for (SCNGeometryElement *element in geometry.geometryElements) {
        NSInteger count = element.primitiveCount;
        if ([geometry.name isEqualToString:@"Vehicle:wheel"]) {
            cost->wheels += count;
        } else {
            cost->body += count;
            if ([node.name isEqualToString:@"Vehicle:beacon"]) cost->trim += count;
            if (simd_angle(node.simdOrientation) > 0.001) cost->moving += count;
        }
        cost->sections++;
    }
    for (SCNNode *child in node.childNodes) Visit(child, cost);
}

HVehicleBudget HMeasureVehicle(SCNNode *root, NSInteger trim) {
    HVehicleBudget cost = {.trim = trim};
    Visit(root, &cost);
    return cost;
}
