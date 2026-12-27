// Standalone measurement after all VM samples. Only introspect application
// records and public collection views. Report lengths, never data contents.
#import <objc/runtime.h>
#import "../../plugins/city/src/CitySolid.h"
static void PacketWalk(id obj,NSString *owner,NSHashTable *visited,NSMutableDictionary *totals) {
    if (!obj || [visited containsObject:obj]) return;
    [visited addObject:obj];
    if ([obj isKindOfClass:NSData.class]) {
        NSUInteger bytes=[(NSData *)obj length];
        NSArray *v=totals[owner];
        totals[owner]=@[@([v[0] unsignedIntegerValue]+1),@([v[1] unsignedIntegerValue]+bytes),@(MAX(bytes,[v[2] unsignedIntegerValue]))];
        return;
    }
    const char *exe=class_getImageName(HWorld.class);
    Class cls=object_getClass(obj);
    if (class_isMetaClass(cls)) return;
    const char *image=class_getImageName(cls);
    if (image && exe && !strcmp(image,exe)) {
        for(Class c=cls;c;c=class_getSuperclass(c)) {
            const char *path=class_getImageName(c);
            if(!path || strcmp(path,exe))break;
            unsigned n=0;Ivar *fields=class_copyIvarList(c,&n);
            for(unsigned i=0;i<n;++i) {
                Ivar field=fields[i];
                const char *type=ivar_getTypeEncoding(field);
                if(!type || type[0]!='@' || type[1]=='?')continue;
                id child=object_getIvar(obj,field);
                if(!child)continue;
                NSString *tag=[NSString stringWithFormat:@"%s.%s",class_getName(c),ivar_getName(field)];
                PacketWalk(child,tag,visited,totals);
            }
            free(fields);
        }
    } else if ([obj isKindOfClass:NSDictionary.class]) {
        for (id key in obj) PacketWalk([(NSDictionary *)obj objectForKey:key],owner,visited,totals);
    } else if ([obj isKindOfClass:NSArray.class] || [obj isKindOfClass:NSSet.class]) {
        for(id child in obj) PacketWalk(child,owner,visited,totals);
    }
}
static void PacketReport(HSession *session) {
    NSMutableDictionary *totals=[NSMutableDictionary dictionary];
    NSHashTable *seen=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    LCSolidPointStore *points=((LCCityMap *)session.world.city).solidPointStore;
    printf("SOLID logical=%lu capacity=%lu points=%u ends=%u\n",points.logicalBytes,points.allocatedBytes,points.pointCount,points.loopEndCount);
    PacketWalk(session.world.city,@"survey",seen,totals);
    PacketWalk(session.world,@"world",seen,totals);
    PacketWalk(session,@"session",seen,totals);
    for(NSString *owner in [totals.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        NSArray *v=totals[owner];
        printf("PACKET %s count=%lu length=%lu largest=%lu\n",owner.UTF8String,[v[0] unsignedIntegerValue],
               [v[1] unsignedIntegerValue],[v[2] unsignedIntegerValue]);
    }
}
