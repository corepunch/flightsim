# Skeletal

Rigs, clips and skins for animated characters. See [character motion](CHARACTER_MOTION.md) for the playback contract.

- [Skeletal.h](Skeletal.h) sets diffuse-only character lighting, binds cloned meshes to instance joints and samples shared clips by ID and elapsed seconds.
- [SkeletalCharacterMotion.h](SkeletalCharacterMotion.h) evaluates exact-offset rigs, clips and skins. `SkeletalMotionTimeline` wraps the [locomotion](../locomotion/README.md) stride clock and remembers the clip name.
- [SkeletalSceneMotion.h](SkeletalSceneMotion.h) plays SceneKit clips on the same timeline.

Sampled loops with `includesLoopEnd` retain the authored end pose and span one fewer interval than the number of keys. One-shot clips with `verticalRootMotion` expose their authored duration to gameplay.

Run `make -f tools/UnitChecks.mk check-stock-tracks check-authored-clips`. Harbor's `character-animation` check covers the offset evaluator.
