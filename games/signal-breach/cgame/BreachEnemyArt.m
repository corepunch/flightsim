#import "BreachEnemyArt.h"
#import "BreachCampaignRig.h"
#import "BreachFlyingInsect.h"
#import "BreachArachnid.h"
#import "BreachRollingMonster.h"
#import "Shared.h"

typedef NS_ENUM(uint8_t, Family) { Beetle, Skitter, Roller, Titan, Campaign };
typedef struct { __unsafe_unretained NSString *asset; Family family; BreachCampaignMorph morph; float scale; NSUInteger cells; } Entry;
static const Entry Roles[] = {
    {@"Sentry",Beetle,0,.64f,1}, {@"Skitter",Skitter,0,.34f,1}, {@"Roller",Roller,0,.52f,1}, {@"Titan",Titan,0,1.18f,2},
    {@"Lantern",Campaign,BreachLantern,1,1}, {@"Clamp",Campaign,BreachClamp,2,2},
    {@"Prism",Campaign,BreachPrism,1,1}, {@"Burrower",Campaign,BreachBurrower,2,2},
    {@"Harrier",Campaign,BreachHarrier,1,1}, {@"Regent",Campaign,BreachRegent,3,3},
    {@"Crawler",Campaign,BreachCrawler,1,1}
};
static const Entry *EntryForRole(NSString *role) {
    if (!role.length) return NULL;
    for (size_t i=0;i<sizeof(Roles)/sizeof(Roles[0]);i++)
        if ([role caseInsensitiveCompare:Roles[i].asset]==NSOrderedSame) return Roles+i;
    return NULL;
}
@implementation BreachEnemyArt {
    NSMutableDictionary<NSString *,id> *_templates;
}
- (instancetype)init {
    if ((self=[super init])) _templates=[NSMutableDictionary dictionary];
    return self;
}
- (BOOL)prepareRole:(NSString *)role {
    const Entry *e=EntryForRole(role);
    if (!e) return NO;
    if (_templates[e->asset]) return YES;
    NSURL *url=FSURL(@"models",e->asset,@"usdz");
    if (!url) return NO;
    id art=nil;
    switch(e->family) {
        case Beetle: case Skitter:
            art=[[BreachInsectArt alloc] initWithURL:url kind:e->family==Beetle ? BreachSentry : BreachScout]; break;
        case Roller: art=[[BreachRollingArt alloc] initWithURL:url]; break;
        case Titan: art=[[BreachSpiderArt alloc] initWithURL:url]; break;
        case Campaign: art=[[BreachCampaignArt alloc] initWithURL:url morph:e->morph]; break;
    }
    if (art) _templates[e->asset]=art;
    return art!=nil;
}
- (id<BreachActorView>)actorForRole:(NSString *)role {
    return [self actorForRole:role footprintSide:1];
}
- (id<BreachActorView>)actorForRole:(NSString *)role footprintSide:(NSUInteger)side {
    const Entry *e=EntryForRole(role);
    if (!e || e->cells!=side || ![self prepareRole:role]) return nil;
    id art=_templates[e->asset];
    switch(e->family) {
        case Beetle: return [[BreachBeetle alloc] initWithArt:art radius:e->scale];
        case Skitter: return [[BreachDragonfly alloc] initWithArt:art radius:e->scale];
        case Roller: return [[BreachRoller alloc] initWithArt:art radius:e->scale];
        case Titan: return [[BreachTitan alloc] initWithArt:art radius:e->scale];
        case Campaign: return [(BreachCampaignArt *)art makeActorAtScale:e->scale];
    }
    return nil;
}
@end
