#pragma once
#import "Review.h"
#import "../../mesh/packed/SceneStatic.h"
#import <objc/runtime.h>

// A test opens its own asset library when it needs an independent source
// model. The real mounted scene owns a different library; sharing is checked
// among actual drawn instances, not via a process-global geometry address.
static inline LCCityPropLibrary *LCReviewProps(LCCityMap *city) {
    static char key;
    LCCityPropLibrary *props=objc_getAssociatedObject(city,&key);
    if (!props) {
        props=[[LCCityPropLibrary alloc]initWithRoots:city.roots device:MTLCreateSystemDefaultDevice()];
        ReviewRequire(props!=nil,@"Native prop device missing");
        objc_setAssociatedObject(city,&key,props,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return props;
}
