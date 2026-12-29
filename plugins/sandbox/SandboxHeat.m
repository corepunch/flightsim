#import "Sandbox.h"

SandboxHeat SandboxHeatMake(void) {
    return (SandboxHeat){0};
}

int SandboxHeatClamp(int level) {
    if (level < 0) return 0;
    if (level > 5) return 5;
    return level;
}

void SandboxHeatRaise(SandboxHeat *heat, int amount, int bounty) {
    if (!heat || amount <= 0) return;
    heat->level = SandboxHeatClamp(heat->level + amount);
    heat->bounty = MAX(0, heat->bounty + MAX(0, bounty));
    heat->cool = 0;
}

void SandboxHeatClear(SandboxHeat *heat) {
    if (!heat) return;
    heat->level = 0;
    heat->bounty = 0;
    heat->cool = 0;
}

bool SandboxHeatCool(SandboxHeat *heat, float dt, float secondsPerStar) {
    if (!heat || heat->level <= 0 || dt <= 0) return false;
    float span = secondsPerStar > 0.5f ? secondsPerStar : 0.5f;
    heat->cool += dt;
    if (heat->cool < span) return false;
    heat->cool = 0;
    heat->level -= 1;
    if (heat->level <= 0) {
        SandboxHeatClear(heat);
        return true;
    }
    heat->bounty = MAX(0, heat->bounty - MAX(20, heat->bounty / 5));
    return true;
}
