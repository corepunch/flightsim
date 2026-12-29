#import "Driftline.h"
#import "Common.h"

static NSString *DFactionName(NSString *faction) {
    if ([faction isEqual:@"union"]) return L10n(@"driftline.faction.union");
    if ([faction isEqual:@"syndicate"]) return L10n(@"driftline.faction.syndicate");
    return L10n(@"driftline.faction.concord");
}

@implementation DHUD {
    DWorld *_world;
    SKLabelNode *_title, *_status, *_inspect, *_nav, *_prompt, *_toast, *_market, *_zone, *_radar;
    SKShapeNode *_pip, *_radarRing, *_mini, *_scanBack, *_scanFill;
    SKNode *_radarBlips, *_miniMarks;
    SKLabelNode *_heat, *_scan, *_job, *_help, *_hint;
    SKShapeNode *_helpBack,*_marketBack;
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
    _inspect.verticalAlignmentMode = SKLabelVerticalAlignmentModeTop;
    _nav.horizontalAlignmentMode = SKLabelHorizontalAlignmentModeRight;
    _nav.verticalAlignmentMode = SKLabelVerticalAlignmentModeTop;
    _market.horizontalAlignmentMode = SKLabelHorizontalAlignmentModeLeft;
    _market.verticalAlignmentMode = SKLabelVerticalAlignmentModeTop;
    _market.numberOfLines = 20;
    _marketBack=[SKShapeNode node];_marketBack.fillColor=[SKColor colorWithWhite:.025 alpha:.88];
    _marketBack.strokeColor=[SKColor colorWithRed:.25 green:.65 blue:.75 alpha:.66];_marketBack.lineWidth=1;
    _marketBack.zPosition=-1;_marketBack.hidden=YES;[self addChild:_marketBack];
    _zone = [self label:15];
    _zone.horizontalAlignmentMode = SKLabelHorizontalAlignmentModeLeft;
    _radar = [self label:13];
    _radar.horizontalAlignmentMode = SKLabelHorizontalAlignmentModeLeft;
    _radar.verticalAlignmentMode = SKLabelVerticalAlignmentModeTop;
    _radar.numberOfLines = 8;
    _nav.numberOfLines = 5;
    _pip = [SKShapeNode shapeNodeWithCircleOfRadius:9];
    _pip.strokeColor = [SKColor colorWithRed:0.35 green:0.95 blue:1 alpha:1];
    _pip.fillColor = [SKColor colorWithRed:0.2 green:0.7 blue:0.85 alpha:0.35];
    _pip.lineWidth = 2;
    _radarRing = [SKShapeNode shapeNodeWithCircleOfRadius:54];
    _radarRing.strokeColor = [SKColor colorWithWhite:0.75 alpha:0.85];
    _radarRing.fillColor = [SKColor colorWithWhite:0.05 alpha:0.45];
    _radarRing.lineWidth = 1.5;
    _radarBlips = [SKNode node];
    [_radarRing addChild:_radarBlips];
    _mini = [SKShapeNode shapeNodeWithRectOfSize:CGSizeMake(132, 92) cornerRadius:4];
    _mini.strokeColor = [SKColor colorWithWhite:0.8 alpha:0.9];
    _mini.fillColor = [SKColor colorWithWhite:0.04 alpha:0.55];
    _miniMarks = [SKNode node];
    [_mini addChild:_miniMarks];
    _heat = [self label:16];
    _heat.horizontalAlignmentMode = SKLabelHorizontalAlignmentModeRight;
    _scan = [self label:14];
    _job = [self label:14];
    _job.horizontalAlignmentMode = SKLabelHorizontalAlignmentModeLeft;
    _job.numberOfLines = 3;
    _help = [self label:13];
    _help.horizontalAlignmentMode = SKLabelHorizontalAlignmentModeLeft;
    _help.verticalAlignmentMode = SKLabelVerticalAlignmentModeTop;
    _help.numberOfLines = 0;
    _help.zPosition=11;
    _hint = [self label:13];
    _hint.horizontalAlignmentMode = SKLabelHorizontalAlignmentModeLeft;
    _hint.fontColor = [SKColor colorWithWhite:0.78 alpha:1];
    _helpBack = [SKShapeNode shapeNodeWithRectOfSize:CGSizeMake(760, 520) cornerRadius:8];
    _helpBack.fillColor = [SKColor colorWithWhite:0.04 alpha:0.88];
    _helpBack.strokeColor = [SKColor colorWithRed:0.35 green:0.85 blue:1 alpha:0.7];
    _helpBack.lineWidth = 1.5;
    _helpBack.zPosition=10;
    _help.hidden = YES;
    _helpBack.hidden = YES;
    _scanBack = [SKShapeNode shapeNodeWithRectOfSize:CGSizeMake(220, 12) cornerRadius:3];
    _scanBack.fillColor = [SKColor colorWithWhite:0.08 alpha:0.7];
    _scanBack.strokeColor = [SKColor colorWithRed:1 green:0.45 blue:0.2 alpha:0.9];
    _scanFill = [SKShapeNode shapeNodeWithRectOfSize:CGSizeMake(4, 8) cornerRadius:2];
    _scanFill.fillColor = [SKColor colorWithRed:1 green:0.55 blue:0.18 alpha:0.95];
    _scanFill.strokeColor = [SKColor clearColor];
    _scanFill.lineWidth = 0;
    for (SKNode *node in @[_title, _status, _inspect, _nav, _prompt, _toast, _market, _zone, _radar, _pip, _radarRing, _mini, _heat, _scan, _job, _scanBack, _scanFill, _helpBack, _help, _hint])
        [self addChild:node];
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

- (NSString *)rankTitle:(NSString *)key {
    if ([key isEqualToString:@"driftline.rank.mostly"]) return L10n(@"driftline.rank.mostly");
    if ([key isEqualToString:@"driftline.rank.poor"]) return L10n(@"driftline.rank.poor");
    if ([key isEqualToString:@"driftline.rank.average"]) return L10n(@"driftline.rank.average");
    if ([key isEqualToString:@"driftline.rank.above"]) return L10n(@"driftline.rank.above");
    if ([key isEqualToString:@"driftline.rank.competent"]) return L10n(@"driftline.rank.competent");
    if ([key isEqualToString:@"driftline.rank.dangerous"]) return L10n(@"driftline.rank.dangerous");
    if ([key isEqualToString:@"driftline.rank.deadly"]) return L10n(@"driftline.rank.deadly");
    if ([key isEqualToString:@"driftline.rank.elite"]) return L10n(@"driftline.rank.elite");
    return L10n(@"driftline.rank.harmless");
}

- (NSString *)localized:(NSString *)key {
    if (!key.length) return @"";
    if ([key isEqual:@"driftline.toast.captured"])
        return [NSString stringWithFormat:L10n(@"driftline.toast.captured"),
                L10nExpand([_world.trade stationNamed:_world.recoveryStation].name)];
    if ([key isEqualToString:@"driftline.toast.rank"])
        return [NSString stringWithFormat:L10n(@"driftline.toast.rank"), [self rankTitle:_world.trade.ratingKey]];
    if ([key isEqualToString:@"driftline.error.lot"]) return L10n(@"driftline.error.lot");
    if ([key isEqualToString:@"driftline.error.short"]) return L10n(@"driftline.error.short");
    if ([key isEqualToString:@"driftline.error.full"]) return L10n(@"driftline.error.full");
    if ([key isEqualToString:@"driftline.error.credits"]) return L10n(@"driftline.error.credits");
    if ([key isEqualToString:@"driftline.error.hold"]) return L10n(@"driftline.error.hold");
    if ([key isEqualToString:@"driftline.error.ship"]) return L10n(@"driftline.error.ship");
    if ([key isEqualToString:@"driftline.error.overflow"]) return L10n(@"driftline.error.overflow");
    if ([key isEqualToString:@"driftline.error.unowned"]) return L10n(@"driftline.error.unowned");
    if ([key isEqualToString:@"driftline.error.owned"]) return L10n(@"driftline.error.owned");
    if ([key isEqualToString:@"driftline.error.clean"]) return L10n(@"driftline.error.clean");
    if ([key isEqualToString:@"driftline.error.busy"]) return L10n(@"driftline.error.busy");
    if ([key isEqualToString:@"driftline.error.contract"]) return L10n(@"driftline.error.contract");
    if ([key isEqualToString:@"driftline.error.sound"]) return L10n(@"driftline.error.sound");
    return L10n(key);
}

- (NSString *)liveryTitle:(NSString *)identifier {
    if ([identifier isEqualToString:@"cinder"]) return L10n(@"driftline.livery.cinder");
    if ([identifier isEqualToString:@"helix"]) return L10n(@"driftline.livery.helix");
    if ([identifier isEqualToString:@"freeport"]) return L10n(@"driftline.livery.freeport");
    if ([identifier isEqualToString:@"hazard"]) return L10n(@"driftline.livery.hazard");
    if ([identifier isEqualToString:@"raider"]) return L10n(@"driftline.livery.raider");
    return L10n(@"driftline.livery.concord");
}

- (NSString *)heatStars:(int)level {
    NSMutableString *stars = [NSMutableString string];
    for (int i = 0; i < 5; i++) [stars appendString:i < level ? @"*" : @"-"];
    return stars;
}

- (NSString *)contractTitle:(NSDictionary *)job {
    NSString *type = job[@"type"];
    NSString *kind = L10n(@"driftline.contract.cargo");
    if ([type isEqualToString:@"smuggle"]) kind = L10n(@"driftline.contract.smuggle");
    else if ([type isEqualToString:@"courier"]) kind = L10n(@"driftline.contract.courier");
    else if ([type isEqualToString:@"patrol"]) kind = L10n(@"driftline.contract.patrol");
    else if ([type isEqualToString:@"bounty"]) kind = L10n(@"driftline.contract.bounty");
    DStationDef *dest = [_world.trade stationNamed:job[@"to"]];
    NSString *where = dest ? L10nExpand(dest.name) : job[@"to"];
    if ([type isEqualToString:@"patrol"] || [type isEqualToString:@"bounty"]) {
        NSString *mark = job[@"waypoint"];
        if ([mark isEqualToString:@"relay"]) where = L10n(@"driftline.landmark.relay");
        else if ([mark isEqualToString:@"beacon"]) where = L10n(@"driftline.landmark.beacon");
        else where = L10n(@"driftline.landmark.gate");
    }
    NSString *good = @"";
    if ([type isEqualToString:@"bounty"] && [job[@"commodity"] length]) {
        good = [NSString stringWithFormat:@"  %@", job[@"commodity"]];
    } else if ([job[@"commodity"] length]) {
        DCommodity *item = [_world.trade commodityNamed:job[@"commodity"]];
        good = [NSString stringWithFormat:@"  %@ %dt", L10nExpand(item.name), [job[@"tonnes"] intValue]];
    }
    return [NSString stringWithFormat:@"%@  %@%@  %d CR", kind, where, good, [job[@"reward"] intValue]];
}

- (NSString *)economyName:(NSString *)economy {
    if ([economy isEqualToString:@"refinery"]) return L10n(@"driftline.economy.refinery");
    if ([economy isEqualToString:@"mining"]) return L10n(@"driftline.economy.mining");
    if ([economy isEqualToString:@"highTech"]) return L10n(@"driftline.economy.hightech");
    if ([economy isEqualToString:@"anarchy"]) return L10n(@"driftline.economy.anarchy");
    return L10n(@"driftline.economy.industrial");
}

static NSString *DShipName(NSString *fit) {
    const ShipDef *def = ShipDefNamed(fit);
    return def ? L10nExpand([NSString stringWithUTF8String:def->displayName]) : fit;
}

static NSString *DColumn(NSString *value, NSUInteger width) {
    return [value stringByPaddingToLength:MAX(width,value.length) withString:@" " startingAtIndex:0];
}

- (NSString *)shipyardText {
    DTrade *trade = _world.trade;
    NSString *active = trade.ledger.ship;
    NSUInteger selected = (NSUInteger)_world.shipyardIndex;
    BOOL ships = selected < trade.fleet.count;
    NSMutableString *text = [NSMutableString stringWithFormat:@"%@   %@   %d CR   %@\n",
        L10n(@"driftline.yard.title"), DShipName(active), trade.ledger.credits,
        ships ? L10n(@"driftline.yard.ships") : L10n(@"driftline.yard.services")];
    if (ships) {
        NSString *here = _world.dockedStation ?: _world.interior;
        [text appendFormat:@"  %@  %@  %@   %@  %@  %@  %@\n",
            DColumn(L10n(@"driftline.help.ship"),14), DColumn(L10n(@"driftline.yard.role"),15),
            L10n(@"driftline.inspect.speed"), L10n(@"driftline.inspect.turn"),
            L10n(@"driftline.inspect.hold"), L10n(@"driftline.hull.label"), L10n(@"driftline.yard.stock")];
        [trade.fleet enumerateObjectsUsingBlock:^(DShipFit *row, NSUInteger i, BOOL *stop) {
            NSString *fit = row.identifier;
            NSString *location = [_world shipyardStationForFit:fit];
            BOOL local = [location isEqual:here];
            NSString *state = [trade ownsShip:fit] ? L10n(@"driftline.inspect.owned")
                : [NSString stringWithFormat:@"%d CR", row.price];
            if (!location) state = L10n(@"driftline.yard.unavailable");
            else if (!local) state = [NSString stringWithFormat:@"%@  %@",state,L10nExpand([trade stationNamed:location].name)];
            else if ([fit isEqual:active]) state = L10n(@"driftline.yard.active");
            [text appendFormat:@"%@ %@  %@  %3.0f   %4.2f  %3dt  %4.0f  %@\n",
                i == selected ? @">" : @" ", DColumn(DShipName(fit),14), DColumn(L10nExpand(row.role),15),
                [trade maxSpeedForShip:fit], [trade turnRateForShip:fit],
                [trade cargoCapacityForShip:fit], [trade maxHullForShip:fit], state];
        }];
        NSString *fit = trade.fleet[selected].identifier;
        DWeapon gun=trade.fleet[selected].weapon;
        [text appendFormat:@"%@   %d × %.0f %@   %.2f s   %.0f m   ±%.1f°\n",
            L10nExpand(trade.fleet[selected].weaponName),gun.pellets,gun.damage,
            L10n(@"driftline.weapon.damage"),gun.interval,gun.speed*gun.life,gun.spread];
        [text appendFormat:@"%@ %@   %@ %+.0f   %@ %+.2f   %@ %+d t   %@ %+.0f\n",
            L10n(@"driftline.yard.compare"),DShipName(active),
            L10n(@"driftline.inspect.speed"),[trade maxSpeedForShip:fit]-[trade maxSpeedForShip:active],
            L10n(@"driftline.inspect.turn"),[trade turnRateForShip:fit]-[trade turnRateForShip:active],
            L10n(@"driftline.inspect.hold"),[trade cargoCapacityForShip:fit]-[trade cargoCapacityForShip:active],
            L10n(@"driftline.hull.label"),[trade maxHullForShip:fit]-[trade maxHullForShip:active]];
        [text appendString:L10n(@"driftline.yard.help")];
    } else {
        [trade.upgrades enumerateObjectsUsingBlock:^(DUpgrade *upgrade, NSUInteger i, BOOL *stop) {
            NSUInteger index = trade.fleet.count + i;
            NSString *state = [trade hasUpgrade:upgrade.identifier onShip:trade.ledger.ship]
                ? L10n(@"driftline.yard.fitted")
                : [NSString stringWithFormat:@"%d CR", upgrade.price];
            [text appendFormat:@"%@ %@  %@\n",
             index == (NSUInteger)_world.shipyardIndex ? @">" : @" ",
             L10nExpand(upgrade.name), state];
        }];
        int repair = [trade repairCostForShip:trade.ledger.ship];
        NSUInteger repairIndex = trade.fleet.count + trade.upgrades.count;
        [text appendFormat:@"%@ %@  %@\n",
         repairIndex == (NSUInteger)_world.shipyardIndex ? @">" : @" ",
         L10n(@"driftline.yard.repair"),
         repair > 0 ? [NSString stringWithFormat:@"%d CR", repair] : L10n(@"driftline.yard.sound")];
        [trade.liveries enumerateObjectsUsingBlock:^(NSDictionary *livery, NSUInteger i, BOOL *stop) {
            NSUInteger index = trade.fleet.count + trade.upgrades.count + 1 + i;
            BOOL fitted = [[trade liveryForShip:trade.ledger.ship] isEqualToString:livery[@"id"]];
            [text appendFormat:@"%@ %@  %@\n",
             index == (NSUInteger)_world.shipyardIndex ? @">" : @" ",
             [self liveryTitle:livery[@"id"]],
             fitted ? L10n(@"driftline.yard.fitted") : [NSString stringWithFormat:@"%d CR", [trade paintCost]]];
        }];
        [text appendString:L10n(@"driftline.yard.refithelp")];
    }
    return text;
}

- (void)refresh {
    CGSize size = self.size;
    _title.position = CGPointMake(size.width * 0.5, size.height - 36);
    _status.position = CGPointMake(size.width * 0.5, size.height - 60);
    _inspect.position = CGPointMake(28, size.height - 97);
    _nav.position = CGPointMake(size.width - 28, size.height - 99);
    _prompt.position = CGPointMake(size.width * 0.5, 36);
    _toast.position = CGPointMake(size.width * 0.5, 64);
    _prompt.fontSize=16;_toast.fontSize=18;
    _prompt.numberOfLines=1;_toast.numberOfLines=1;
    _prompt.preferredMaxLayoutWidth=0;_toast.preferredMaxLayoutWidth=0;
    _prompt.verticalAlignmentMode=SKLabelVerticalAlignmentModeBaseline;
    _toast.verticalAlignmentMode=SKLabelVerticalAlignmentModeBaseline;
    _scan.verticalAlignmentMode=SKLabelVerticalAlignmentModeBaseline;
    _zone.position = CGPointMake(28, size.height - 76);
    _radar.position = CGPointMake(28, 168);
    _radarRing.position = CGPointMake(size.width - 86, 92);
    _mini.position = CGPointMake(size.width - 92, 86);
    _pip.position = CGPointMake(size.width * 0.5, size.height * 0.5);
    _heat.position = CGPointMake(size.width - 28, size.height - 78);
    _job.position = CGPointMake(28, 214);
    _job.fontSize=14;_job.numberOfLines=3;_job.preferredMaxLayoutWidth=0;
    _job.verticalAlignmentMode=SKLabelVerticalAlignmentModeBaseline;
    _scan.position = CGPointMake(size.width * 0.5, 92);
    _scanBack.position = CGPointMake(size.width * 0.5, 74);
    _scanFill.position = CGPointMake(size.width * 0.5 - 108, 74);
    _hint.position = CGPointMake(28, 22);
    _helpBack.position = CGPointMake(size.width * 0.5, size.height * 0.5);
    _help.position = CGPointMake(size.width * 0.5 - 360, size.height * 0.5 + 240);
    DTrade *trade = _world.trade;
    NSString *stationId = _world.dockedStation ?: ((_world.activity == DOnFoot) ? @"drift" : nil);
    DStationDef *station = stationId ? [trade stationNamed:stationId] : nil;
    int load = [trade.ledger tonnageOnShip:trade.ledger.ship];
    int hold = [trade cargoCapacityForShip:trade.ledger.ship];
    _title.text = L10n(@"driftline.title");
    _status.text = [NSString stringWithFormat:@"%@  %d CR   %@  %d / %d t   %@  %@   %@ %.0f/%.0f",
                    L10n(@"driftline.hud.credits"), trade.ledger.credits,
                    DShipName(trade.ledger.ship), load, hold,
                    station ? L10nExpand(station.name) : L10n(@"driftline.hud.sector"),
                    station ? [NSString stringWithFormat:@"%@  %@ %+d",[self economyName:station.economy],
                               DFactionName(station.faction),[trade reputationForFaction:station.faction]]
                        : (_world.utilityMode ? L10n(@"driftline.weapon.utility") :
                           L10nExpand([trade fitNamed:trade.ledger.ship].weaponName)),
                    L10n(@"driftline.hull.label"), _world.hull, _world.maxHull];
    _prompt.text = [self localized:_world.prompt];
    DBody *lock=_world.utilityTarget;
    if (lock) {
        NSString *detail=lock.pirate
            ? [NSString stringWithFormat:@"%@  %.0f%%",lock.prizeFit.length?DShipName(lock.prizeFit):lock.callsign,
               100.f*lock.hull/fmaxf(1,lock.maxHull)]
            : [NSString stringWithFormat:@"%@  %d t",L10nExpand(lock.name),lock.oreLeft];
        _prompt.text=[NSString stringWithFormat:@"%@  ·  %.0f m  ·  %@",
                      detail,simd_distance(_world.cameraFocus,lock.position),_prompt.text];
    }
    if (_world.actionProgress>0)
        _prompt.text=[_prompt.text stringByAppendingFormat:@"   %.0f%%",100*_world.actionProgress];
    if (_world.dialogue.length) {
        _toast.text = _world.dialogue;
        _toast.alpha = MIN(1.f, MAX(0.15f, _world.dialogueAge / 0.35f));
    } else {
        _toast.text = [self localized:_world.toast];
        _toast.alpha = _world.toast.length ? MIN(1.f, MAX(0.15f, _world.toastAge / 0.35f)) : 0;
    }
    _prompt.alpha = _world.prompt.length ? 1.f : 0.f;
    if([_toast.text isEqual:_prompt.text])_toast.alpha=0;
    _status.fontSize=16;
    if(_status.frame.size.width>size.width-56)
        _status.fontSize=fmax(10,16*(size.width-56)/_status.frame.size.width);
    _heat.text = [NSString stringWithFormat:@"%@  %@", L10n(@"driftline.heat.label"), [self heatStars:_world.heat]];
    _heat.fontColor = _world.heat >= 3 ? [SKColor colorWithRed:1 green:0.35 blue:0.28 alpha:1]
        : _world.heat > 0 ? [SKColor colorWithRed:1 green:0.78 blue:0.28 alpha:1]
        : [SKColor colorWithWhite:0.75 alpha:1];
    _heat.hidden = _world.marketOpen || _world.shipyardOpen || _world.contractsOpen || _world.helpOpen;
    _hint.text = L10n(@"driftline.hud.help");
    _hint.hidden = _world.helpOpen;
    NSDictionary *job = trade.activeContract;
    if (job) {
        // contractTitle already includes the actual reward.
        _job.text = [NSString stringWithFormat:@"%@\n%@  %.0fs%@",
                     L10n(@"driftline.contract.active"), [self contractTitle:job],
                     trade.contractLeft,
                     trade.contractReady ? [NSString stringWithFormat:@"  %@", L10n(@"driftline.contract.ready")] : @""];
        _job.hidden = _heat.hidden;
    } else {
        _job.hidden = YES;
    }
    BOOL scanning = _world.scanActive;
    _scan.hidden = !scanning;
    _scanBack.hidden = !scanning;
    _scanFill.hidden = !scanning;
    if (scanning) {
        _scan.text = [NSString stringWithFormat:@"%@  %.0f%%", L10n(@"driftline.scan.label"), _world.scanProgress * 100.f];
        // Position/size after the actual radar and prompt bounds are known.
    }

    BOOL onFoot = _world.activity == DOnFoot;
    _zone.hidden = !onFoot || _world.marketOpen || _world.shipyardOpen || _world.contractsOpen || _world.helpOpen;
    _zone.text = onFoot ? [self localized:_world.zoneName] : @"";
    _mini.hidden = _zone.hidden;
    _radarRing.hidden = onFoot || _world.helpOpen;
    _radar.hidden = onFoot || _world.helpOpen;
    _pip.hidden = onFoot || _world.helpOpen;
    if (onFoot) [self refreshMini];
    else [self refreshRadar];

    DCraft *near = _world.activity == DOnFoot ? [_world nearestParkedShip] : nil;
    if (near && !_world.marketOpen && !_world.shipyardOpen && !_world.contractsOpen && !_world.helpOpen) {
        DShipFit *nearFit = [trade fitNamed:near.identifier];
        NSString *name = DShipName(near.identifier);
        NSString *owned = [_world ownsCraft:near] ? L10n(@"driftline.inspect.owned")
            : [trade ownsShip:near.identifier] ? L10n(@"driftline.yard.remote")
            : [NSString stringWithFormat:@"%@ %d", L10n(@"driftline.inspect.price"), nearFit.price];
        _inspect.text = [NSString stringWithFormat:@"%@  %@  %@\n%@ %.0f   %@ %.2f   %@ %d t   %@ %d t",
                         name, L10nExpand(nearFit.role), owned,
                         L10n(@"driftline.inspect.speed"), [trade maxSpeedForShip:near.identifier],
                         L10n(@"driftline.inspect.turn"), [trade turnRateForShip:near.identifier],
                         L10n(@"driftline.inspect.hold"), [trade cargoCapacityForShip:near.identifier],
                         L10n(@"driftline.inspect.aboard"), [_world ownsCraft:near]?[trade.ledger tonnageOnShip:near.identifier]:0];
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
        simd_float3 up = simd_make_float3(0, 1, 0);
        if (simd_length(right) > 0.01f) right = simd_normalize(right);
        float bearing = atan2f(simd_dot(delta, right), simd_dot(delta, forward)) * 180.0f / (float)M_PI;
        DStationDef *station = [trade stationNamed:nav.identifier];
        NSDictionary *spread = station ? [_world spreadHintForStation:station.identifier] : nil;
        NSString *hint = @"";
        if (spread) {
            DCommodity *good = [trade commodityNamed:spread[@"commodity"]];
            DStationDef *dest = [trade stationNamed:spread[@"to"]];
            hint = [NSString stringWithFormat:@"%@  %@ → %@  %+d",
                    L10n(@"driftline.nav.spread"), L10nExpand(good.name), L10nExpand(dest.name),
                    [spread[@"profit"] intValue]];
        }
        _nav.text = [NSString stringWithFormat:@"%@  %@\n%@\n%.0f m   %+.0f°\n%@\n%@",
                     L10n(@"driftline.nav.target"), L10nExpand(nav.name ?: nav.identifier),
                     station ? [self economyName:station.economy] : @"",
                     dist, bearing, hint, L10n(@"driftline.nav.cycle")];
        _nav.numberOfLines = 5;
        _nav.hidden = NO;
        float x = simd_dot(delta, right);
        float y = simd_dot(delta, up);
        float z = simd_dot(delta, forward);
        float sx = size.width * 0.5f + clampf(x / MAX(40.f, fabsf(z) + 40.f) * 220.f, -size.width * 0.38f, size.width * 0.38f);
        float sy = size.height * 0.5f + clampf(y / MAX(40.f, fabsf(z) + 40.f) * 160.f, -size.height * 0.32f, size.height * 0.32f);
        if (z < 0) {
            sx = size.width * 0.5f + (bearing >= 0 ? size.width * 0.38f : -size.width * 0.38f);
            sy = size.height * 0.42f;
        }
        _pip.position = CGPointMake(sx, sy);
        _pip.hidden = NO;
    } else {
        _nav.hidden = YES;
        _pip.hidden = YES;
    }

    if (_world.marketOpen) {
        NSString *marketId = _world.dockedStation ?: @"drift";
        DStationDef *marketStation = [trade stationNamed:marketId];
        DMarket *market = [trade marketAt:marketId];
        NSMutableString *text = [NSMutableString stringWithFormat:@"%@  %@\n",
                                 L10n(@"driftline.market.title"), [self economyName:marketStation.economy]];
        [trade.commodities enumerateObjectsUsingBlock:^(DCommodity *good, NSUInteger i, BOOL *stop) {
            DQuote *quote = [market quoteFor:good.identifier];
            int held = [trade.ledger quantityOf:good.identifier onShip:trade.ledger.ship];
            int avg = [trade averagePrice:good.identifier];
            NSString *tone = quote.price < avg ? L10n(@"driftline.market.cheap")
                : quote.price > avg ? L10n(@"driftline.market.dear") : L10n(@"driftline.market.fair");
            NSString *badgeKey = [trade legalityBadge:good.identifier at:marketId];
            NSString *badge = L10n(@"driftline.legal.legal");
            if ([badgeKey isEqualToString:@"driftline.legal.contraband"]) badge = L10n(@"driftline.legal.contraband");
            else if ([badgeKey isEqualToString:@"driftline.legal.restricted"]) badge = L10n(@"driftline.legal.restricted");
            else if ([badgeKey isEqualToString:@"driftline.legal.illegal"]) badge = L10n(@"driftline.legal.illegal");
            [text appendFormat:@"%@ %@  %@  %@ %d  %@ %d  %@ %d  %@  %@ %d  %@ %d\n",
             i == (NSUInteger)_world.marketIndex ? @">" : @" ",
             L10nExpand(good.name),
             badge,
             L10n(@"driftline.market.buy"), quote.price,
             L10n(@"driftline.market.sell"), quote.price,
             L10n(@"driftline.market.avg"), avg, tone,
             L10n(@"driftline.market.stock"), quote.stock,
             L10n(@"driftline.market.hold"), held];
        }];
        NSString *rumor = [trade eventRumor];
        if ([rumor isEqualToString:@"driftline.event.oreboom"]) rumor = L10n(@"driftline.event.oreboom");
        else if ([rumor isEqualToString:@"driftline.event.medshortage"]) rumor = L10n(@"driftline.event.medshortage");
        else if ([rumor isEqualToString:@"driftline.event.fuelcrunch"]) rumor = L10n(@"driftline.event.fuelcrunch");
        else if ([rumor isEqualToString:@"driftline.event.smugglerrun"]) rumor = L10n(@"driftline.event.smugglerrun");
        else rumor = L10n(@"driftline.event.techexpo");
        [text appendFormat:@"%@  %@\n", L10n(@"driftline.market.rumor"), rumor];
        NSDictionary *route = [trade bestRouteFrom:marketId];
        if (route) {
            DCommodity *good = [trade commodityNamed:route[@"commodity"]];
            DStationDef *dest = [trade stationNamed:route[@"to"]];
            [text appendFormat:@"%@  %@  %@  %+d CR/t  %d t  %+lld CR\n",
             L10n(@"driftline.market.route"), L10nExpand(good.name), L10nExpand(dest.name),
             [route[@"profit"] intValue], [route[@"tonnes"] intValue], [route[@"trip"] longLongValue]];
        }
        DCommodity *selected = trade.commodities[_world.marketIndex];
        int price = [market quoteFor:selected.identifier].price;
        int buy = [_world marketUnitsForSale:NO], sell = [_world marketUnitsForSale:YES];
        NSString *lot = _world.marketLot ? [NSString stringWithFormat:@"%d t",_world.marketLot] : L10n(@"driftline.market.max");
        [text appendFormat:@"%@  ◀ %@ ▶   %@ %d t / %lld CR   %@ %d t / %lld CR\n",
            L10nExpand(selected.name),lot,L10n(@"driftline.market.buy"),buy,(long long)buy*price,
            L10n(@"driftline.market.sell"),sell,(long long)sell*price];
        [text appendString:L10n(@"driftline.market.help")];
        _market.text = text;
        _market.hidden = NO;
    } else if (_world.shipyardOpen) {
        _market.text = [self shipyardText];
        _market.hidden = NO;
    } else if (_world.contractsOpen) {
        NSString *stationId = _world.dockedStation ?: @"drift";
        NSMutableString *text = [NSMutableString stringWithFormat:@"%@  %@\n%@  %d CR\n",
                                 L10n(@"driftline.contract.title"), L10nExpand([trade stationNamed:stationId].name),
                                 L10n(@"driftline.hud.credits"), trade.ledger.credits];
        NSString *faction=[trade stationNamed:stationId].faction;
        [text appendFormat:@"%@ %+d   %@  %+d%%\n",DFactionName(faction),[trade reputationForFaction:faction],
             L10n(@"driftline.faction.offers"),[trade contractBonusPercentAt:stationId]];
        if (trade.activeContract) {
            [text appendFormat:@"%@  %@  %.0fs%@\n", L10n(@"driftline.contract.active"),
             [self contractTitle:trade.activeContract], trade.contractLeft,
             [trade contractCompletableAt:stationId waypointReady:trade.contractReady]
                ? [NSString stringWithFormat:@"  %@", L10n(@"driftline.contract.turnin")] : @""];
        }
        [_world.contractBoard enumerateObjectsUsingBlock:^(NSDictionary *job, NSUInteger i, BOOL *stop) {
            [text appendFormat:@"%@ %@  %.0fs\n",
             i == (NSUInteger)_world.contractIndex ? @">" : @" ",
             [self contractTitle:job], [job[@"seconds"] floatValue]];
        }];
        [text appendString:L10n(@"driftline.contract.help")];
        _market.text = text;
        _market.hidden = NO;
    } else {
        _market.hidden = YES;
    }
    [self refreshHelp];
    _marketBack.hidden=_market.hidden;
    if(!_market.hidden){
        // Keep panel padding clear of both the status and the message stack.
        // Reserve the toast line even when quiet so a sale doesn't shift rows.
        CGFloat top=CGRectGetMinY(_status.frame)-18;
        CGFloat bottom=fmax(CGRectGetMaxY(_prompt.frame),_toast.position.y+_toast.fontSize)+18;
        CGFloat width=size.width-56,height=top-bottom;
        _market.position=CGPointMake(28,top);
        _market.fontSize=14;
        CGRect f=_market.frame;
        // SpriteKit rounds individual line heights. Verify the actual frame
        // after scaling instead of assuming proportional multiline metrics.
        while((f.size.width>width||f.size.height>height)&&_market.fontSize>9){
            CGFloat scale=fmin(width/fmax(1,f.size.width),height/fmax(1,f.size.height));
            _market.fontSize=fmax(9,floor(_market.fontSize*scale));
            f=_market.frame;
        }
        f=CGRectInset(_market.frame,-12,-12);
        CGPathRef shape=CGPathCreateWithRoundedRect(f,6,6,NULL);_marketBack.path=shape;CGPathRelease(shape);
    }
    [self layoutActiveContract:size];
    if(scanning)[self layoutScan:size];
    else if (!onFoot && _world.utilityMode && !_world.helpOpen) {
        CGFloat left=CGRectGetMaxX(_radar.frame)+10,right=CGRectGetMinX(_radarRing.frame)-10;
        if (right-left>=300) [self layoutMessageStack:right-left center:(left+right)*.5 bottom:26];
        else [self layoutMessageStack:MAX(160,size.width-32) center:size.width*.5
                              bottom:MAX(CGRectGetMaxY(_radar.frame),CGRectGetMaxY(_radarRing.frame))+12];
    }
    else if(onFoot&&_mini&&!_mini.hidden)[self layoutFootMessages:size];
}

- (void)layoutActiveContract:(CGSize)size {
    if(_job.hidden)return;
    CGRect box=_job.frame,nav=_nav.frame;
    BOOL overlaps=!_nav.hidden&&CGRectIntersectsRect(box,nav);
    if(!overlaps&&CGRectGetMaxX(box)<=size.width-28)return;
    CGFloat width=MAX(160,size.width-56);
    // On a short landscape viewport the NAV readout shares this row.
    // Wrap the existing active job within its true left-hand area instead
    // of crossing the NAV labels. Tall viewports keep the full width.
    CGFloat side=CGRectGetMinX(nav)-40;
    if(overlaps&&side>=160)width=MIN(width,side);
    _job.fontSize=width<300?13:14;
    _job.numberOfLines=0;_job.preferredMaxLayoutWidth=width;
    _job.lineBreakMode=NSLineBreakByWordWrapping;
    _job.verticalAlignmentMode=SKLabelVerticalAlignmentModeBottom;
    _job.position=CGPointMake(28,_radar.hidden?190:CGRectGetMaxY(_radar.frame)+10);
}

// Shared measured prompt/toast stack; scan keeps its existing bar layout.
- (CGFloat)layoutMessageStack:(CGFloat)width center:(CGFloat)center bottom:(CGFloat)bottom {
    _prompt.fontSize=width<300?14:16;
    _toast.fontSize=width<300?16:18;
    for(SKLabelNode *label in @[_prompt,_toast]){
        label.numberOfLines=0;
        label.preferredMaxLayoutWidth=width;
        label.lineBreakMode=NSLineBreakByWordWrapping;
        label.verticalAlignmentMode=SKLabelVerticalAlignmentModeBottom;
    }
    _prompt.position=CGPointMake(center,bottom);
    CGFloat y=CGRectGetMaxY(_prompt.frame)+8;
    _toast.position=CGPointMake(center,y);
    if(_toast.alpha>.001f)y=CGRectGetMaxY(_toast.frame)+8;
    else y+=8;
    return y;
}
- (void)layoutFootMessages:(CGSize)size {
    // Preserve the original single-line positions unless a visible on-foot
    // message really intersects the minimap/hint or extends off the viewport.
    // The full localized escape-pod notice is a real example at 1280x720.
    CGRect bounds=CGRectMake(8,8,MAX(0,size.width-16),MAX(0,size.height-16));
    BOOL move=NO;
    for(SKLabelNode *label in @[_prompt,_toast]){
        if(label.hidden||label.alpha<=.001f||!label.text.length)continue;
        if(!CGRectContainsRect(bounds,label.frame)||
           CGRectIntersectsRect(label.frame,CGRectInset(_mini.frame,-4,-4))||
           (!_hint.hidden&&CGRectIntersectsRect(label.frame,_hint.frame)))move=YES;
    }
    if(_prompt.alpha>.001f&&_toast.alpha>.001f&&CGRectIntersectsRect(_prompt.frame,_toast.frame))move=YES;
    if(!move)return;
    CGFloat left=12,right=CGRectGetMinX(_mini.frame)-12;
    CGFloat width=right-left,center=size.width*.5,bottom=26;
    if(!_hint.hidden)bottom=MAX(bottom,CGRectGetMaxY(_hint.frame)+8);
    if(width>=232){
        CGFloat symmetric=2*MIN(center-left,right-center);
        if(symmetric>=320)width=symmetric;
        else center=(left+right)*.5;
    }else{
        // A portrait-width map leaves too little horizontal space beside it.
        // Use the entire usable width above its actual top, and above any
        // visible active job occupying that same band.
        width=MAX(160,size.width-32);
        bottom=MAX(bottom,CGRectGetMaxY(_mini.frame)+12);
        if(!_job.hidden)bottom=MAX(bottom,CGRectGetMaxY(_job.frame)+12);
    }
    [self layoutMessageStack:width center:center bottom:bottom];
}

- (void)layoutScan:(CGSize)size {
    // The scan is a stack above the actual prompt and current toast rather
    // than a fixed y=74 bar over the toast's font. Reserve the existing
    // radar's true label/ring bounds, with a vertical fallback when a narrow
    // window cannot fit the 220px bar between them.
    CGFloat left=CGRectGetMaxX(_radar.frame)+12, right=CGRectGetMinX(_radarRing.frame)-12;
    CGFloat center=size.width*.5, width=right-left, bottom=26;
    BOOL fitsBetweenRadar=width>=232;
    if(fitsBetweenRadar){
        CGFloat symmetric=2*MIN(center-left,right-center);
        if(symmetric>=320)width=symmetric;
        else center=(left+right)*.5;
    }else{
        width=MAX(160,size.width-40);
        bottom=MAX(CGRectGetMaxY(_radar.frame),CGRectGetMaxY(_radarRing.frame))+12;
        if(!_job.hidden)bottom=MAX(bottom,CGRectGetMaxY(_job.frame)+12);
    }
    CGFloat y=[self layoutMessageStack:width center:center bottom:bottom];
    CGFloat barY=y+8;
    _scanBack.position=CGPointMake(center,barY);
    // Keep the fill in the 216px inner track; size the actual path (not a
    // scaled stroked shape), including true empty and full endpoints.
    CGFloat fill=216*clampf(_world.scanProgress,0,1);
    _scanFill.hidden=fill<=0;
    if(fill>0){
        CGFloat radius=MIN(2,fill*.5f);
        CGPathRef path=CGPathCreateWithRoundedRect(CGRectMake(-fill*.5,-4,fill,8),radius,radius,NULL);
        _scanFill.path=path;CGPathRelease(path);
        _scanFill.position=CGPointMake(center-108+fill*.5,barY);
    }
    _scan.verticalAlignmentMode=SKLabelVerticalAlignmentModeBottom;
    _scan.position=CGPointMake(center,CGRectGetMaxY(_scanBack.frame)+7);
    // A longer destination alert on a short landscape window can reach
    // the bottom of the NAV text. Use any spare lower margin as a whole
    // stack, preserving the measured spacing between its elements.
    CGRect stack=CGRectUnion(CGRectUnion(_prompt.frame,_scanBack.frame),_scan.frame),nav=_nav.frame;
    if(_toast.alpha>.001)stack=CGRectUnion(stack,_toast.frame);
    CGFloat shift=CGRectGetMaxY(stack)+6-CGRectGetMinY(nav);
    if(!_nav.hidden&&fitsBetweenRadar&&shift>0&&CGRectGetMinY(nav)>bottom&&
       CGRectGetMinX(stack)<CGRectGetMaxX(nav)&&CGRectGetMaxX(stack)>CGRectGetMinX(nav)){
        shift=MIN(shift,bottom-10);
        for(SKNode *n in @[_prompt,_toast,_scan,_scanBack,_scanFill])
            n.position=CGPointMake(n.position.x,n.position.y-shift);
    }
}

- (NSString *)eventTitle:(NSString *)key {
    if ([key isEqualToString:@"driftline.event.oreboom"]) return L10n(@"driftline.event.oreboom");
    if ([key isEqualToString:@"driftline.event.medshortage"]) return L10n(@"driftline.event.medshortage");
    if ([key isEqualToString:@"driftline.event.fuelcrunch"]) return L10n(@"driftline.event.fuelcrunch");
    if ([key isEqualToString:@"driftline.event.smugglerrun"]) return L10n(@"driftline.event.smugglerrun");
    return L10n(@"driftline.event.techexpo");
}

- (void)refreshHelp {
    _helpBack.hidden = !_world.helpOpen;
    _help.hidden = !_world.helpOpen;
    if (!_world.helpOpen) return;
    DTrade *trade = _world.trade;
    NSMutableString *text = [NSMutableString stringWithFormat:@"%@\n%@\n%@\n%@\n%@\n%@\n\n%@\n",
                             L10n(@"driftline.help.title"),
                             L10n(@"driftline.help.foot"),
                             L10n(@"driftline.help.flight"),
                             L10n(@"driftline.help.menus"),
                             L10n(@"driftline.help.utility"),
                             L10n(@"driftline.help.prize"),
                             L10n(@"driftline.help.sector")];
    NSDictionary *event = [trade activeEvent];
    simd_float3 origin = _world.cameraFocus;
    for (DStationDef *station in trade.stations) {
        float dist = simd_distance(origin, station.position);
        NSString *law = [trade lawfulStation:station.identifier] ? L10n(@"driftline.help.lawful") : L10n(@"driftline.help.open");
        NSString *rumor = [event[@"station"] isEqualToString:station.identifier] ? [self eventTitle:event[@"name"]] : L10n(@"driftline.help.quiet");
        [text appendFormat:@"%@  %@  %.0fm   %@ %+d   %@ %+d%%\n%@  ·  %@\n",
         L10nExpand(station.name), [self economyName:station.economy], dist,
         DFactionName(station.faction),[trade reputationForFaction:station.faction],
         L10n(@"driftline.faction.offers"),[trade contractBonusPercentAt:station.identifier],law,rumor];
    }
    for (NSString *identifier in @[@"belt", @"wreck"]) {
        DBody *mark = [_world bodyNamed:identifier];
        if (!mark) continue;
        [text appendFormat:@"%@  %.0fm\n", L10nExpand(mark.name), simd_distance(origin, mark.position)];
    }
    NSMutableArray *fits = [NSMutableArray array];
    for (DUpgrade *upgrade in trade.upgrades) {
        if ([trade hasUpgrade:upgrade.identifier onShip:trade.ledger.ship]) [fits addObject:L10nExpand(upgrade.name)];
    }
    [text appendFormat:@"\n%@\n%@  %@   %d\n%@  %d CR   %@  %@   %@  %.0f/%.0f\n%@  %@\n%@  %lu   %@  %d   %@  %d\n%@  %d   %@  %d   %@  %d\n%@  %d   %@  %d\n%@",
     L10n(@"driftline.help.career"),
     L10n(@"driftline.help.rank"), [self rankTitle:trade.ratingKey], trade.ratingPoints,
     L10n(@"driftline.hud.credits"), trade.ledger.credits,
     L10n(@"driftline.help.ship"), DShipName(trade.ledger.ship),
     L10n(@"driftline.hull.label"), _world.hull, _world.maxHull,
     L10n(@"driftline.help.livery"), [self liveryTitle:[trade liveryForShip:trade.ledger.ship]],
     L10n(@"driftline.help.fleet"), (unsigned long)trade.ledger.owned.count,
     L10n(@"driftline.help.trades"), trade.trades,
     L10n(@"driftline.help.profit"), trade.profit,
     L10n(@"driftline.help.contracts"), trade.contractsDone,
     L10n(@"driftline.help.pirates"), trade.piratesDestroyed,
     L10n(@"driftline.help.bounties"), trade.bountiesClaimed,
     L10n(@"driftline.heat.label"), trade.heat,
     L10n(@"driftline.help.bounty"), trade.bounty,
     fits.count ? [fits componentsJoinedByString:@", "] : L10n(@"driftline.help.stock")];
    _help.text = text;
    _help.fontSize=13;
    CGFloat width=MAX(160,self.size.width-52),height=MAX(160,self.size.height-52);
    while ((_help.frame.size.width>width || _help.frame.size.height>height) && _help.fontSize>8)
        _help.fontSize-=.5;
    CGSize box=_help.frame.size;
    _help.position=CGPointMake((self.size.width-box.width)*.5,(self.size.height+box.height)*.5);
    CGPathRef panel=CGPathCreateWithRoundedRect(CGRectInset(_help.frame,-14,-12),8,8,NULL);
    _helpBack.position=CGPointZero;
    _helpBack.path=panel;
    CGPathRelease(panel);
    _market.hidden = YES;
}

- (void)refreshRadar {
    [_radarBlips removeAllChildren];
    simd_float3 origin = _world.cameraFocus;
    simd_float3 forward = QuatForward(_world.shipOrientation);
    simd_float3 right = simd_cross(forward, simd_make_float3(0, 1, 0));
    if (simd_length(right) > 0.01f) right = simd_normalize(right);
    NSMutableString *text = [NSMutableString stringWithFormat:@"%@\n", L10n(@"driftline.nav.radar")];
    int listed = 0;
    for (DBody *body in [_world radarContacts]) {
        simd_float3 delta = body.position - origin;
        float dist = simd_length(delta);
        float x = simd_dot(delta, right) / 900.f * 50.f;
        float y = simd_dot(delta, forward) / 900.f * 50.f;
        SKShapeNode *blip = [SKShapeNode shapeNodeWithCircleOfRadius:body.station ? 3.4 : 2.2];
        blip.fillColor = body.pirate ? [SKColor colorWithRed:1 green:0.22 blue:0.18 alpha:1]
            : body.oreCapacity ? [SKColor colorWithRed:.35 green:1 blue:.74 alpha:1]
            : body.canister ? [SKColor colorWithRed:1 green:0.82 blue:0.28 alpha:1]
            : body.station ? [SKColor colorWithRed:0.35 green:0.9 blue:1 alpha:1]
            : body.traffic ? [SKColor colorWithRed:1 green:0.78 blue:0.28 alpha:1]
            : [SKColor colorWithWhite:0.8 alpha:1];
        blip.strokeColor = blip.fillColor;
        blip.position = CGPointMake(clampf(x, -50, 50), clampf(y, -50, 50));
        [_radarBlips addChild:blip];
        if (listed < 5 && (body.station || body.traffic || body.pirate || body.canister)) {
            NSString *label = body.callsign.length ? body.callsign : L10nExpand(body.name ?: body.identifier);
            NSString *role = body.pirate ? L10n(@"driftline.traffic.pirate")
                : body.role.length ? L10nExpand(body.role) : @"";
            [text appendFormat:@"%@  %@  %.0fm\n", label, role, dist];
            listed++;
        }
    }
    DBody *target = _world.combatTarget;
    if (target) {
        [text appendFormat:@"%@  %@  %.0f/%.0f\n", L10n(@"driftline.hull.target"),
         target.callsign ?: target.identifier, target.hull, target.maxHull];
    }
    _radar.text = text;
}

- (void)refreshMini {
    [_miniMarks removeAllChildren];
    simd_float3 p = _world.player.position;
    BOOL ship = [_world.interior isEqualToString:@"ship"];
    float minx = ship ? -5.2f : -36.f, maxx = ship ? 5.2f : 36.f;
    float minz = ship ? -1.2f : -48.f, maxz = ship ? 30.4f : 86.f;
    if (!ship && ![_world.interior isEqualToString:@"drift"]) {
        minx=-24;maxx=24;minz=-44;maxz=42;
    }
    CGPoint (^map)(simd_float3) = ^CGPoint(simd_float3 v) {
        float x = ((v.x - minx) / MAX(1.f, maxx - minx) - 0.5f) * 120.f;
        float y = ((v.z - minz) / MAX(1.f, maxz - minz) - 0.5f) * 80.f;
        return CGPointMake(x, y);
    };
    SKShapeNode *you = [SKShapeNode shapeNodeWithCircleOfRadius:3.2];
    you.fillColor = [SKColor colorWithRed:0.4 green:0.95 blue:0.5 alpha:1];
    you.strokeColor = you.fillColor;
    you.position = map(p);
    [_miniMarks addChild:you];
    // Mark actual local parked hulls (owned, available stock, or a duplicate
    // of an already owned remote fit) rather than generic hangar decoration.
    if(!_world.aboard)for(DCraft *craft in [_world parkedCraftAt:_world.interior]){
        SKShapeNode *mark=[SKShapeNode shapeNodeWithCircleOfRadius:2.6];
        BOOL owned=[_world ownsCraft:craft];
        mark.fillColor=owned?[SKColor colorWithRed:.25 green:.95 blue:.65 alpha:1]:
            [_world.trade ownsShip:craft.identifier]?[SKColor colorWithWhite:.4 alpha:1]:[SKColor colorWithRed:.4 green:.7 blue:1 alpha:1];
        mark.strokeColor=mark.fillColor;mark.position=map([_world localPositionForCraft:craft]);[_miniMarks addChild:mark];
    }
    NSDictionary *mapJSON = FSJSON(FSURL(@"maps", _world.interior, @"json")) ?: @{};
    for (NSDictionary *terminal in JSONArray(mapJSON, @"terminals")) {
        NSString *kind = JSONString(terminal, @"kind");
        SKShapeNode *mark = [SKShapeNode shapeNodeWithRectOfSize:CGSizeMake(6, 6)];
        if ([kind isEqualToString:@"market"]) mark.fillColor = [SKColor colorWithRed:1 green:0.78 blue:0.28 alpha:1];
        else if ([kind isEqualToString:@"shipyard"]) mark.fillColor = [SKColor colorWithRed:0.45 green:0.75 blue:1 alpha:1];
        else if ([kind isEqualToString:@"contracts"]) mark.fillColor = [SKColor colorWithRed:0.45 green:0.95 blue:0.55 alpha:1];
        else if ([kind isEqualToString:@"security"]) mark.fillColor = [SKColor colorWithRed:0.95 green:0.55 blue:0.2 alpha:1];
        else mark.fillColor = [SKColor colorWithRed:0.95 green:0.4 blue:0.35 alpha:1];
        mark.strokeColor = mark.fillColor;
        mark.position = map(JSONVec3(terminal, @"pos", p));
        [_miniMarks addChild:mark];
    }
}

@end
