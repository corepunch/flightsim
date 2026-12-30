# Shared character animation

Simulation and visual model are separate contracts.

- The game owns a stable actor identifier, appearance/role selection, physical
  root placement and actual movement. It builds a semantic
  `SkeletalMotionRequest` with an explicit time, distance, normalized, or held
  clock and physical coordinate anchor. Harbor's vehicle/bench/action policy
  stays in Harbor; Driftline's crew jobs and costume names stay in Driftline.
- Published character meshes face local +Z, with Y up. Use
  `SkeletalModelFacing` with the game’s horizontal forward direction.
  Driftline’s walker uses `SandboxWalkForward`; Harbor keeps its own −Z actor
  convention, including vehicle and bench anchors. Ship assets have a
  separate −Z nose convention and do not use character facing.
- An optional instance of `SkeletalGroundMotion` supplies complete grounded
  idle and walk poses to `SkeletalOffsetPlayback`, including initial stance,
  stride phase and landing counts. The local pack binds it at source scale
  with the rig basis and measured shoe bounds. A generated stance owns its
  vertical placement. Transitions into authored actions keep their normal
  blend and anchor rules. Running inherits the generated stance phase.
- `SkeletalMotionTimeline` controls ordinary clip phase for both
  backends and games. It advances idle from simulation seconds and locomotion
  from measured world travel divided by actual scale and measured stride
  distance. It transfers walk/run by the source stance phase. Transient
  zero-displacement requests retain the outgoing gait and do not invent root
  travel. Sustained idle consumes only the time beyond the common transition
  window. Logical actors use deterministic initial phase from their identity.
- `SkeletalScenePlayback` adapts independently authored SceneKit/USD clips
  to that same timeline. The existing `SkeletalPlayer` owns its instance's
  actual tracks; fading distance takes sample the same stance clock.
  Manual playback can resolve a take on its first action request and retain
  it for subsequent samples, fades and remounts. Harbor shares this cache
  across each appearance and its wardrobe variants.
- `SkeletalClipLibrary` registers an authored SceneKit/USD clip once per
  source generation, armature and full playback settings (looping, fade,
  track identity, clock mode). Harbor and Driftline use the same import
  routine. Each game recipe owns the clip it selects; the index is weak and
  imported scene/geometry scratch is scoped to one load. The clip's assigned
  key and clock are immutable after registration, while every
  `SkeletalPlayer` still copies the animation into independent live tracks.
  No clip moves a game root or decides the action, bones or gait policy.

- `SkeletalOffsetPlayback` evaluates an exact ordered named hierarchy. At a
  source sample it returns the unchanged world-matrix record; intermediate
  samples use parent-local quaternion/translation interpolation. Finite
  actions may explicitly declare ground-entry and exit blend bounds. No
  interpolation mixes distinct physical coordinate anchors. The validated
  rig's packed parent indices and raw frame byte spans are reused by the
  sampling kernel. Hidden local actors advance the exact same timeline,
  contact counts, and transition state without materializing unused unblended
  matrices. Reveals, explicit pose receipts, and outgoing blend endpoints
  materialize the exact pending source sample; interrupted blends still use
  the actual evaluated pose.
- `SkeletalOffsetSkin` evaluates independent local position **and normal**
  offsets per influence. Different offsets in the same source vertex may not
  be replaced by one inferred bind point. The optional [character-pack](../../plugins/character-pack/SkeletalLocalCharacterPack.h) library validates the
  explicit owner-local checksum-pinned hierarchy, source records, profile,
  material, whole-motion family and appearance binding. Each
  `SkeletalLocalCharacter` owns stable scene geometry state and private
  instance materials; the renderer can update real environmental lighting
  without copying a new material or reverting to a default body each frame.

A reference pack is never discovered by scanning a source folder, bundled,
downloaded by CI, or substituted for the independently authored release art.
An explicit local pack must be complete for the game's declared appearance
and required finite action semantics, or the game reports a load error. No
silent stock body/rig/motion fallback. The game adapters define what actions
are required; the shared pack has no Harbor or Driftline roles or bone names.

The shared source staging/measurement tools are under `tools/characters`.
They accept explicit owner-local files and verify rig/source hashes,
shape/stream integrity and physical support. They never add retail assets to
a repository. See the two games' character integration documentation for
concrete configuration. Native source tests use mathematical fixtures;
owner-local source oracle and gameplay reviews use explicitly supplied
actual complete rigs, clips, maps and normal controls. Captures are actual
native images/frames, not generated character or gameplay simulations.

### Local character skin storage

Cooked schema-3 runtime profiles compact the validated, pinned source on load.
Each influence keeps its own bone-local position, bone-local (possibly non-unit)
normal, exact float weight and 16-bit joint. A 28-byte per-joint table decodes
three U16 position components and three signed-byte normal components. No bind
vertex is inferred. The one 16-byte backing replaces the original 32-byte rows,
not the dynamic float skinned streams needed for drawing and picking.

Tiny profiles with no net savings and data outside the human-scale precision
checks keep the exact rows. Schema 2 and explicit comparisons are always exact.
The pose evaluator builds one temporary transform per bone per pose; it never
retains a second expanded influence stream. Use `retainedSkinInfluenceBytes` for
logical source bytes; that number is not process/GPU memory.
