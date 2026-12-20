#import "../src/City.h"

id<HCity> HCityOpen(NSURL *directory, NSArray<NSURL *> *roots, NSData *layout, NSError **error) {
    return [LCCityMap open:directory roots:roots layout:layout error:error];
}
