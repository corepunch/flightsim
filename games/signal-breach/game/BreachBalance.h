// Generated from config/balance.json by tools/compile_balance.py. Do not edit.
#ifndef BREACH_BALANCE_H
#define BREACH_BALANCE_H
enum { BreachTacticsMaxAP=4, BreachTacticsMaxHP=5, BreachMarineHP=5, BreachTacticsEnemyAP=4, BreachTacticsAttackCost=2, BreachHostileAttackCost=2, BreachPulseDamage=2, BreachPulseCoverDamage=1, BreachBurstCount=3, BreachEnemyCoverCap=1, BreachGuaranteedManhattan=2, BreachLinearCells=5, BreachLossPerCell=10, BreachMinimumHitPct=1, BreachLanternSupportRange=4, BreachLanternBonus=12, BreachClampNextTurnAPLoss=1 };
#define BreachBurstInterval 0.100f
#define BreachPulseAimSeconds 0.500f
#define BreachTracerSpeed 26.0f
#define BREACH_ENEMY_ROWS(X) \
    X(Sentry, "sentry", "Sentry", 3, 4, 255, 2, 1, BreachProjectile, 4) \
    X(Skitter, "skitter", "Skitter", 2, 4, 5, 1, 1, BreachProjectile, 4) \
    X(Roller, "roller", "Roller", 3, 4, 1, 2, 1, BreachContact, 4) \
    X(Titan, "titan", "Titan", 5, 2, 1, 3, 2, BreachContact, 3) \
    X(Lantern, "lantern", "Lantern", 2, 3, 7, 1, 1, BreachProjectile, 4) \
    X(Clamp, "clamp", "Clamp", 4, 4, 1, 2, 2, BreachContact, 4) \
    X(Prism, "prism", "Prism", 3, 0, 15, 3, 1, BreachCharged, 2) \
    X(Burrower, "burrower", "Burrower", 3, 4, 1, 2, 2, BreachContact, 4) \
    X(Harrier, "harrier", "Harrier", 2, 4, 1, 2, 1, BreachContact, 4) \
    X(Regent, "regent", "Regent", 5, 2, 1, 3, 3, BreachContact, 4) \
    X(Crawler, "crawler", "Crawler", 2, 4, 1, 1, 1, BreachContact, 4)
#endif
