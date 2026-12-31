#import "Checks.h"
#import <Metal/Metal.h>

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 2) {
            fputs("Run games/harbor-district/tests/check.sh to check all groups.\n", stderr);
            return 2;
        }
        const char *group = argv[1];
        if (!strcmp(group,"character-actions")) { HCheckCharacterActions(); return 0; }
        if (!strcmp(group, "pedestrian-traffic")) {
            HCheckPedestrianTraffic();
            return 0;
        }
        if (!strcmp(group, "geometry")) {
            HCheckTerrainFrames();
            HCheckGeometry();
            return 0;
        }
        if (!strcmp(group, "checkpoint")) {
            HCheckCheckpoints();
            return 0;
        }
        if (!strcmp(group,"character-animation-core")) {
            HCheckCharacterAnimationCore();
            return 0;
        }
        if (!strcmp(group,"footwork")) {
            HCheckFootwork();
            return 0;
        }
        if (!strcmp(group,"character-animation")) {
            HCheckCharacterAnimation();
            return 0;
        }
        // Without a device SCNRenderer can silently leave every sedan stationary.
        if (!MTLCreateSystemDefaultDevice()) {
            fputs("Harbor physics requires access to a Metal device.\n", stderr);
            return 1;
        }
        if (!strcmp(group, "--check-metal")) return 0;
        if (!strcmp(group, "checkpoint-world")) {HCheckCheckpointWorld();return 0;}
        if (!strcmp(group, "civilian-vehicles")) {
            HCheckCivilianVehicles();
            return 0;
        }
        if (!strcmp(group, "pedestrian-traffic-world")) {
            HCheckPedestrianTrafficWorld();
            return 0;
        }
        if (!strcmp(group, "player-grade")) {
            HCheckPlayerGrade();
            return 0;
        }
        if (!strcmp(group, "player")) {
            HCheckPlayer();
            return 0;
        }
        if (!strcmp(group, "playthrough")) {
            HCheckPlaythrough();
            return 0;
        }

        // Share full traffic laps across the groups that already load the district.
        static const struct { const char *name; void (*run)(void); } groups[] = {
            {"district", HCheckDistrict}, {"buildings", HCheckBuildings}, {"simulation", HCheckPedestrians}
        };
        const int count = sizeof(groups) / sizeof(*groups);
        for (int i = 0; i < count; ++i) {
            if (strcmp(group, groups[i].name)) continue;
            @autoreleasepool { groups[i].run(); }
            HCheckTraffic(i, count);
            return 0;
        }
        fprintf(stderr, "Unknown group: %s\n", group);
        return 2;
    }
}
