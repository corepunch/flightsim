# Actual worn molding ownership comparison (proposal only)

Scope: the model-local HVehicleArt surfaces method. Body paint,
livery/patrol, independent lamp power, damage, door split and transit
variants retain their exact producer and mutation policy. Distinct finish
keys can share only molding which depends solely on source geometry,
factory material and wear 1..3. The bounded variant survives the deliberately
truncated finish cache, no process-global cache or new GPU resource backend.

The production candidate is a small patch in this isolated proof branch,
not a shipping change yet. Compare exact b5a0f1e native source and the patched
build using all 13 stock vehicle packs' existing native finish/dent tests and
an actual 36-mount gallery of the real sedan, Regent and Muelle, all 3 wear
levels and four finishes per model. The same geometry, camera and lights
render near and far, plus actual close detail. Measure unique real SceneKit
geometry/material identities, exact ordered trim source/index/color digest,
linear full-frame RGB and separate physical/live heap/device allocations.
After those gates, measure documented Metal creation calls in distinct
observer processes, not pretending those are all internal pipeline states.
An actual native proof is required before merging the candidate.
