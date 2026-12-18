#pragma once
#import <SpriteKit/SpriteKit.h>
#import "../Game/BreachRules.h"

typedef struct {
    int health, ammo, coins;
    float healthFraction, weaponFraction;
    BreachWeapon weapon;
    BOOL reloading;
} BreachCombatReadout;

BreachCombatReadout BreachCombatReadoutMake(const BreachPlayer *player);

// Draws the passive combat readouts over the playfield.
@interface BreachCombatHUD : SKNode
- (void)layoutIn:(CGRect)playfield;
- (void)showReadout:(BreachCombatReadout)readout;
@end
