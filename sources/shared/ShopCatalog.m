#import "Shared.h"

static const ShopCatalog *ReadShopCatalog(NSDictionary *data, NSURL *url) {
    NSMutableArray *problems = [NSMutableArray array];
    ShopCatalog catalog = {
        .startingCredits = MAX(0, JSONInt(data, @"startingCredits", 0)),
        .missionCredits = MAX(0, JSONInt(data, @"missionCredits", 0)),
        .starCredits = MAX(0, JSONInt(data, @"starCredits", 0)),
        .startingShip = JSONInt(data, @"startingShip", 0),
    };
    uint32_t ids = 0, artCells = 0;
    for (id row in JSONArray(data, @"items")) {
        int identifier = JSONInt(row, @"id", -1);
        NSString *title = JSONString(row, @"title"), *detail = JSONString(row, @"detail");
        int price = JSONInt(row, @"price", -1);
        if (identifier < 0 || identifier >= ShopMaxItems || ids & (1u << identifier) ||
            !title.length || !detail.length || price < 0) {
            [problems addObject:[NSString stringWithFormat:@"Invalid shop item %d", identifier]];
            continue;
        }
        ids |= 1u << identifier;
        NSMutableDictionary<NSString *, NSNumber *> *parameters = [NSMutableDictionary dictionary];
        NSDictionary *raw = JSONObject(row, @"parameters");
        for (NSString *key in raw) {
            NSNumber *value = JSONNumber(raw, key);
            if (value && isfinite(value.floatValue)) parameters[key] = value;
            else [problems addObject:[NSString stringWithFormat:@"Invalid parameter %@ on item %d", key, identifier]];
        }
        NSString *art = JSONString(row, @"art");
        int cell = -1;
        if (!art.length) {
            cell = JSONInt(row, @"artCell", -1);
            if (cell < 0 || cell >= ShopArtColumns * ShopArtRows || artCells & (1u << cell)) {
                [problems addObject:[NSString stringWithFormat:@"Invalid atlas cell on item %d", identifier]];
                cell = -1;
            } else artCells |= 1u << cell;
        }
        catalog.items[catalog.count++] = (ShopItem){
            .identifier = identifier, .title = title, .detail = detail, .price = price,
            .choice = JSONString(row, @"choice"), .artCell = cell, .art = art,
            .slot = JSONString(row, @"slot"), .category = JSONString(row, @"category"),
            .unlock = MAX(0, JSONInt(row, @"unlock", 0)), .parameters = [parameters copy],
        };
    }
    for (NSString *problem in problems) NSLog(@"Shop %@: %@", url.lastPathComponent, problem);
    if (!catalog.count) return NULL;
    ShopCatalog *stored = calloc(1, sizeof(*stored));
    *stored = catalog;
    return stored;
}

const ShopItem *ShopCatalogShip(const ShopCatalog *catalog, int selection) {
    for (int i = 0; catalog && i < catalog->count; i++) {
        const ShopItem *item = &catalog->items[i];
        if (item->choice && item->identifier == selection) return item;
    }
    return NULL;
}

const ShopCatalog *ShopCatalogCurrent(void) {
    static NSMutableDictionary<NSString *, NSValue *> *catalogs;
    @synchronized (NSBundle.mainBundle) {
        if (!catalogs) catalogs = [NSMutableDictionary dictionary];
        NSString *game = FSGame();
        NSValue *cached = catalogs[game];
        if (cached) return cached.pointerValue;
        // A campaign opts in with its own catalog and wallet.
        NSURL *url = [NSBundle.mainBundle URLForResource:@"shop" withExtension:@"json"
                                              subdirectory:[FSGameDirectory(game) stringByAppendingPathComponent:@"data"]];
        const ShopCatalog *catalog = url ? ReadShopCatalog(FSJSON(url), url) : NULL;
        catalogs[game] = [NSValue valueWithPointer:catalog];
        return catalog;
    }
}
