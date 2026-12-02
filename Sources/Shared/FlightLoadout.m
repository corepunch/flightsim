#import "Shared.h"

NSString *CampaignHangarShip(int selection) {
    const ShopCatalog *catalog = ShopCatalogCurrent();
    for (int i = 0; catalog && i < catalog->count; i++)
        if (catalog->items[i].choice && catalog->items[i].identifier == selection) return catalog->items[i].choice;
    return nil;
}

CampaignHangarEffects CampaignHangarStats(unsigned upgrades) {
    CampaignHangarEffects effects = {
        .gunSpeed = 1, .gunInterval = 1, .gunEnergy = 1, .gunDamage = 1,
        .boostRecharge = 1, .secondaryDamage = 1,
    };
    const ShopCatalog *catalog = ShopCatalogCurrent();
    for (int i = 0; catalog && i < catalog->count; i++) {
        const ShopItem *item = &catalog->items[i];
        if (item->choice || !(upgrades & (1u << item->identifier))) continue;
        NSDictionary<NSString *, NSNumber *> *p = item->parameters;
        effects.gunSpeed *= (p[@"gunSpeed"] ?: @1).floatValue;
        effects.gunInterval *= (p[@"gunInterval"] ?: @1).floatValue;
        effects.gunEnergy *= (p[@"gunEnergy"] ?: @1).floatValue;
        effects.gunDamage *= (p[@"gunDamage"] ?: @1).floatValue;
        effects.boostRecharge *= (p[@"boostRecharge"] ?: @1).floatValue;
        effects.secondaryDamage *= (p[@"secondaryDamage"] ?: @1).floatValue;
        effects.hull += p[@"hull"].floatValue;
        effects.shield += p[@"shield"].floatValue;
        effects.secondaryRounds += p[@"secondaryRounds"].intValue;
    }
    return effects;
}

ShipGun CampaignHangarGun(ShipGun gun, CampaignHangarEffects effects) {
    gun.speed *= effects.gunSpeed;
    gun.interval *= effects.gunInterval;
    gun.energy *= effects.gunEnergy;
    gun.damage *= effects.gunDamage;
    gun.capitalDamage *= effects.gunDamage;
    return gun;
}
