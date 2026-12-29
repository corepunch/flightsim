# Quarantine Ward — individual art and play review

Original mission 06. A clinical facility where a sealed contamination ward
separates entry triage from the examination/observation suite. The clean blue
wayfinding lane and lower dirty service spine lead to a surgery room and a
real emergency power bay. Restore services, secure the stationary threat,
group two living marines at surgery and extract through the dry decon alcove.
This is not a reskinned industrial arena or an imported copyrighted layout.

## Eleven actual visual improvements, one level at a time

Reviewed actual compiled Q3 geometry, diffuse textures, vertex lighting and
lightmap atlas in every screenshot. Direct-light views are engineering art
previews, not native gameplay captures; the final render uses two bounces.
Every pass changed geometry, material or fixture placement in response to the
previous image. Repeated static screenshots without changes were not counted.

| Pass | Looked wrong | Concrete change |
| --- | --- | --- |
| 00 | Flat anonymous floor, dark passages; rectangular beds resembled coffins. | Baseline only; not counted as an improvement. |
| 01 | Unrecognizable medical furniture. | Separate mattresses, pillows, pedestal supports, open-bore diagnostic scanner and lockers. |
| 02 | Generic industrial material repetition; no functional floor distinctions. | Three original 128px vinyl/decon/lane materials, actual flush joint-brush trim and separate washable panel surfaces. |
| 03 | A flat examination corridor lacked architectural depth. | True lower exam alcove beside raised 1.2m observation; actual safety rail and two connected dry routes. |
| 04 | Lower examination beds and tread boundaries disappeared into darkness. | Replace opaque inherited lamp arms with mounted practicals, brighten actual beds and improve bake density only here. |
| 05 | Empty reception and anonymous isolation. | Check-in and waiting benches, privacy dividers, blue lane and backed room signs. Rejected and relocated an unsupported TRIAGE decal. |
| 06 | Surgery looked like another patient room. | Distinct raised operating table, physical suspended round lamp on an occupied tile, instrument cart and separate blue surgery pad. |
| 07 | Extraction lacked a convincing physical destination. | A real dry decon alcove with a back-wall pressure hatch. Rejected the northern hatch location after actual backing audit. |
| 08 | Emergency power bay looked like furniture at random. | A distinct pair of life-support power banks, grated aisle, utility cart and status panels. Inspection exposed coincident hatch layers. |
| 09 | Hatch faces z-fought; quarantine approach too straight. | Separated actual hatch layers without entering swept route; changed meaningful low cover and real wall-mounted warning indicator. |
| 10 | Narrow stair boundaries and texture seams still hard to read. | Real rails follow treads, localized west/east/central practical lamps, all geometry remains outside the original .48m swept body. |
| 11 | Direct lighting left harsh shadows across floor zones. | Scoped final two-bounce lightmap bake; inspected all twelve actual viewport crops, including three distinct stairs, bedside privacy, surgical table and dry emergency rack. |

## Authoritative mission and physical route

One logical deck, 46×43 with 1.5m cells and actual 0/.6/1.2m terrain.
Separate lower examination bay is not a fake stacked floor. Stairs have
actual treads, elevation-aware soldier support and physical swept clearance.
A real closed exit hatch is adjacent to a legal extraction cell, not a
claimed moving door. A stationary Prism guards observation and the squad
must actually encounter it. Crawler is melee-only, Skitter mobile
projectile and Prism a locked-cell ranged charge. A red marker warns
where the imminent charge will strike; a legal ordinary move may vacate
that square before hostile resolution. Five authored finite duct waves,
three real console uses, secure/rally stages and extraction complete the
six-stage mission. No test-only balance, hidden render scaling, forced
survival, fake spawn or gameplay shader changes.

Four original 128×128 scoped art textures (28,466 bytes total) are
regenerable and hash-pinned, with no donor source. Existing eight shared
material roles and the previously shipped clean/private palette receipts
remain unchanged. The pack requires no external download, special engine,
reflection target or new shader.

## Exact final two-bounce Q3 receipt

Actual compiled file: **2,921,444 bytes**, 28,662 draw triangles, 529 VIS
clusters, five lightmaps, 12 pinned material roles. SHA-256
`8b873eb77f5f5302328f2fc83ab1c4d7738fc149b72d2e76a7cc4307d451bc0d`.
Independent physical audit: **781** standable cells, **2,172** legal clear
body segments, **36** true height-changing traversals. **17,026** actual
model triangles checked; zero route intersections. Real closed 2×2 hulls
177 valid anchors/716 directed sweeps, 3×3 hulls 60/142 (not active in this
mission). All six signs are backed and unobstructed. Every walkable center
is connected, and exact original-only public/private scoped staging passed.
See [the exact bake, independent play and review-image receipt](quarantine-bake-receipt.json).

**32/32** independent portable normal-rule plays won, 32–37 turns,
116–136 legal movement orders, 14–49 shots, three uses, all six mission
stages, every finite held slot released. Each play naturally triggers two
or three visible Prism charges (66 total), legally dodges a real marked
cell, and resolves a living stationary Prism without a replacement attack.
Direct-vs-final-bounce complete event/position/AP/HP/RNG/charge traces
match exactly over **6,265** records, SHA-256
`ea12e7f7326027da5882e2da20a101360eb1375ac4f5556dcc7466acc0835cb7`.
The preceding three authored campaign packages remain byte-identical.
The human pacing design target is 25–40 minutes, **not measured**.

A separate real native portrait gameplay gate is required before promotion:
actual visible charge/ring, lawful dodge and complete move playback,
ordinary hostile response without retargeted Prism projectile, physical
support and picks on stairs, visible responses, all six objectives and a
genuine win. Offline art inspection is not evidence that native has passed.

## Native visual follow-up

The first exact native complete battle won (121 legal moves, 22 shots,
three console uses; 17 true ascents and 17 descents, 9,883 ground samples
with zero measured support error). The rules proved a real marked tile
(21,19), lawful escape (20,21), and ordinary End Turn cancellation. The
actual frame exposed a separate visual defect: the old red torus was
obscured by the selected marine's gold ring and stair tread. A node
being present was not sufficient visual acceptance.

The charged-cell warning is now a separate shared 16-triangle corner glyph
with a bounded lazy pool, actual compiled floor support under its corners,
depth testing, no shadow or custom shader, and no effect on existing path
markers. Native acceptance must show actual red pixels in the ordinary
selected-marine view and after a legal route preview. A frozen real frame
with the warning hidden only for the QA control, then restored, must show
positive red pixel coverage and exact restored RGBA equality. The actual
accepted escape and normal turn still must clear the warning. First-run
art and rule evidence alone do not qualify this corrected candidate.

The next real campaign camera revealed the physical brackets could still
be fully occluded (0 red pixels, isolated flat fixture 638 red). Preserve
those depth-tested physical brackets and additionally project one compact
red warning triangle/exclamation over that same fog-authorized cell using
the existing camera HUD plane. A known threatened cell remains legible
when the ground is occluded; off-screen and unknown cells disclose nothing.
The new glyph shares immutable geometry, has at most one node per active
known charge, no texture, extra render target or custom shader, and releases
with the mission. The strict positive red-pixel restored-frame gate now
isolates this actual HUD glyph while retaining the physical corner mark.
