#import "Driftline.h"
#import "Common.h"

@implementation DHUD {
    DWorld *_world;
    SKLabelNode *_title, *_status, *_inspect, *_nav, *_prompt, *_toast, *_market;
}

- (instancetype)initWithWorld:(DWorld *)world {
    if (!(self = [super initWithSize:CGSizeMake(1280, 720)])) return nil;
    _world = world;
    self.scaleMode = SKSceneScaleModeResizeFill;
    self.backgroundColor = [SKColor clearColor];
    _title = [self label:22];
    _status = [self label:16];
    _inspect = [self label:15];
    _nav = [self label:15];
    _prompt = [self label:16];
    _toast = [self label:18];
    _market = [self label:14];
    _inspect.horizontalAlignmentMode = SKLabelHorizontalAlignmentModeLeft;
    _nav.horizontalAlignmentMode = SKLabelHorizontalAlignmentModeRight;
    _market.horizontalAlignmentMode = SKLabelHorizontalAlignmentModeLeft;
    _market.verticalAlignmentMode = SKLabelVerticalAlignmentModeTop;
    _market.numberOfLines = 20;
    for (SKLabelNode *label in @[_title, _status, _inspect, _nav, _prompt, _toast, _market])
        [self addChild:label];
    return self;
}

- (SKLabelNode *)label:(CGFloat)size {
    SKLabelNode *label = [SKLabelNode labelNodeWithFontNamed:@"Menlo-Bold"];
    label.fontSize = size;
    label.fontColor = [SKColor colorWithWhite:0.92 alpha:1];
    label.horizontalAlignmentMode = SKLabelHorizontalAlignmentModeCenter;
    return label;
}

- (void)didChangeSize:(CGSize)oldSize {
    [self refresh];
}

- (NSString *)localized:(NSString *)key {
    if (!key.length) return @"";
    if ([key isEqualToString:@"driftline.error.lot"]) return L10n(@"driftline.error.lot");
    if ([key isEqualToString:@"driftline.error.short"]) return L10n(@"driftline.error.short");
    if ([key isEqualToString:@"driftline.error.full"]) return L10n(@"driftline.error.full");
    if ([key isEqualToString:@"driftline.error.credits"]) return L10n(@"driftline.error.credits");
    if ([key isEqualToString:@"driftline.error.hold"]) return L10n(@"driftline.error.hold");
    if ([key isEqualToString:@"driftline.error.ship"]) return L10n(@"driftline.error.ship");
    if ([key isEqualToString:@"driftline.error.overflow"]) return L10n(@"driftline.error.overflow");
    if ([key isEqualToString:@"driftline.error.unowned"]) return L10n(@"driftline.error.unowned");
    if ([key isEqualToString:@"driftline.error.owned"]) return L10n(@"driftline.error.owned");
    return L10n(key);
}

- (NSString *)economyName:(NSString *)economy {
    if ([economy isEqualToString:@"refinery"]) return L10n(@"driftline.economy.refinery");
    if ([economy isEqualToString:@"mining"]) return L10n(@"driftline.economy.mining");
    if ([economy isEqualToString:@"highTech"]) return L10n(@"driftline.economy.hightech");
    if ([economy isEqualToString:@"anarchy"]) return L10n(@"driftline.economy.anarchy");
    return L10n(@"driftline.economy.industrial");
}

- (void)refresh {
    CGSize size = self.size;
    _title.position = CGPointMake(size.width * 0.5, size.height - 36);
    _status.position = CGPointMake(size.width * 0.5, size.height - 60);
    _inspect.position = CGPointMake(28, size.height - 92);
    _nav.position = CGPointMake(size.width - 28, size.height - 92);
    _prompt.position = CGPointMake(size.width * 0.5, 36);
    _toast.position = CGPointMake(size.width * 0.5, 64);
    _market.position = CGPointMake(28, size.height - 118);
    DTrade *trade = _world.trade;
    NSString *stationId = _world.dockedStation ?: ((_world.activity == DOnFoot) ? @"drift" : nil);
    DStationDef *station = stationId ? [trade stationNamed:stationId] : nil;
    int load = [trade.ledger tonnageOnShip:trade.ledger.ship];
    int hold = [trade cargoCapacityForShip:trade.ledger.ship];
    _title.text = L10n(@"driftline.title");
    _status.text = [NSString stringWithFormat:@"%@  %d CR   %@  %d / %d t   %@  %@",
                    L10n(@"driftline.hud.credits"), trade.ledger.credits,
                    trade.ledger.ship, load, hold,
                    station ? L10nExpand(station.name) : L10n(@"driftline.hud.sector"),
                    station ? [self economyName:station.economy] : @""];
    _prompt.text = [self localized:_world.prompt];
    _toast.text = [self localized:_world.toast];

    DCraft *near = _world.activity == DOnFoot ? [_world nearestParkedShip] : nil;
    if (near) {
        DShipFit *nearFit = [trade fitNamed:near.identifier];
        const ShipDef *def = ShipDefNamed(near.identifier);
        NSString *name = def ? [NSString stringWithUTF8String:def->displayName] : near.identifier;
        NSString *owned = [trade ownsShip:near.identifier] ? L10n(@"driftline.inspect.owned")
            : [NSString stringWithFormat:@"%@ %d", L10n(@"driftline.inspect.price"), nearFit.price];
        _inspect.text = [NSString stringWithFormat:@"%@  %@  %@\n%@ %.0f   %@ %.2f   %@ %d t   %@ %d t",
                         name, L10nExpand(nearFit.role), owned,
                         L10n(@"driftline.inspect.speed"), [trade maxSpeedForShip:near.identifier],
                         L10n(@"driftline.inspect.turn"), [trade turnRateForShip:near.identifier],
                         L10n(@"driftline.inspect.hold"), [trade cargoCapacityForShip:near.identifier],
                         L10n(@"driftline.inspect.aboard"), [trade.ledger tonnageOnShip:near.identifier]];
        _inspect.numberOfLines = 2;
        _inspect.hidden = NO;
    } else {
        _inspect.hidden = YES;
    }

    DBody *nav = [_world navTarget];
    if (nav && _world.activity != DOnFoot) {
        simd_float3 delta = nav.position - _world.cameraFocus;
        float dist = simd_length(delta);
        simd_float3 forward = QuatForward(_world.shipOrientation);
        simd_float3 right = simd_cross(forward, simd_make_float3(0, 1, 0));
        if (simd_length(right) > 0.01f) right = simd_normalize(right);
        float bearing = atan2f(simd_dot(delta, right), simd_dot(delta, forward)) * 180.0f / (float)M_PI;
        _nav.text = [NSString stringWithFormat:@"%@  %@\n%.0f m   %+.0f°\n%@",
                     L10n(@"driftline.nav.target"), L10nExpand(nav.name ?: nav.identifier),
                     dist, bearing, L10n(@"driftline.nav.cycle")];
        _nav.numberOfLines = 3;
        _nav.hidden = NO;
    } else {
        _nav.hidden = YES;
    }

    if (_world.marketOpen) {
        NSString *marketId = _world.dockedStation ?: @"drift";
        DStationDef *marketStation = [trade stationNamed:marketId];
        DMarket *market = [trade marketAt:marketId];
        NSMutableString *text = [NSMutableString stringWithFormat:@"%@  %@\n%@  %d CR   %@  %d / %d t\n",
                                 L10n(@"driftline.market.title"), [self economyName:marketStation.economy],
                                 L10n(@"driftline.hud.credits"), trade.ledger.credits,
                                 L10n(@"driftline.market.hold"), load, hold];
        [trade.commodities enumerateObjectsUsingBlock:^(DCommodity *good, NSUInteger i, BOOL *stop) {
            DQuote *quote = [market quoteFor:good.identifier];
            int held = [trade.ledger quantityOf:good.identifier onShip:trade.ledger.ship];
            int avg = [trade averagePrice:good.identifier];
            NSString *tone = quote.price < avg ? L10n(@"driftline.market.cheap")
                : quote.price > avg ? L10n(@"driftline.market.dear") : L10n(@"driftline.market.fair");
            [text appendFormat:@"%@ %@  %@ %d  %@ %d  %@ %d  %@  %@ %d  %@ %d\n",
             i == (NSUInteger)_world.marketIndex ? @">" : @" ",
             L10nExpand(good.name),
             L10n(@"driftline.market.buy"), quote.price,
             L10n(@"driftline.market.sell"), quote.price,
             L10n(@"driftline.market.avg"), avg, tone,
             L10n(@"driftline.market.stock"), quote.stock,
             L10n(@"driftline.market.hold"), held];
        }];
        NSDictionary *route = [trade bestRouteFrom:marketId];
        if (route) {
            DCommodity *good = [trade commodityNamed:route[@"commodity"]];
            DStationDef *dest = [trade stationNamed:route[@"to"]];
            [text appendFormat:@"%@  %@  %@  %+d CR/t  %d t  %+d CR\n",
             L10n(@"driftline.market.route"), L10nExpand(good.name), L10nExpand(dest.name),
             [route[@"profit"] intValue], [route[@"tonnes"] intValue], [route[@"trip"] intValue]];
        }
        [text appendString:L10n(@"driftline.market.help")];
        _market.text = text;
        _market.hidden = NO;
    } else if (_world.shipyardOpen) {
        NSMutableString *text = [NSMutableString stringWithFormat:@"%@\n%@  %d CR   %@  %d / %d t\n",
                                 L10n(@"driftline.yard.title"),
                                 L10n(@"driftline.hud.credits"), trade.ledger.credits,
                                 L10n(@"driftline.market.hold"), load, hold];
        [trade.fleet enumerateObjectsUsingBlock:^(DShipFit *row, NSUInteger i, BOOL *stop) {
            const ShipDef *def = ShipDefNamed(row.identifier);
            NSString *name = def ? [NSString stringWithUTF8String:def->displayName] : row.identifier;
            NSString *state = [trade.ledger.ship isEqualToString:row.identifier] ? L10n(@"driftline.yard.active")
                : [trade ownsShip:row.identifier] ? L10n(@"driftline.inspect.owned")
                : [NSString stringWithFormat:@"%d CR", row.price];
            [text appendFormat:@"%@ %@  %@  %@ %.0f  %@ %.2f  %@ %d t  %@\n",
             i == (NSUInteger)_world.shipyardIndex ? @">" : @" ",
             name, L10nExpand(row.role),
             L10n(@"driftline.inspect.speed"), [trade maxSpeedForShip:row.identifier],
             L10n(@"driftline.inspect.turn"), [trade turnRateForShip:row.identifier],
             L10n(@"driftline.inspect.hold"), [trade cargoCapacityForShip:row.identifier], state];
        }];
        [trade.upgrades enumerateObjectsUsingBlock:^(DUpgrade *upgrade, NSUInteger i, BOOL *stop) {
            NSUInteger index = trade.fleet.count + i;
            NSString *state = [trade hasUpgrade:upgrade.identifier onShip:trade.ledger.ship]
                ? L10n(@"driftline.yard.fitted")
                : [NSString stringWithFormat:@"%d CR", upgrade.price];
            [text appendFormat:@"%@ %@  %@\n",
             index == (NSUInteger)_world.shipyardIndex ? @">" : @" ",
             L10nExpand(upgrade.name), state];
        }];
        [text appendString:L10n(@"driftline.yard.help")];
        _market.text = text;
        _market.hidden = NO;
    } else {
        _market.hidden = YES;
    }
}

@end
