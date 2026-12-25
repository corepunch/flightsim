# Static BSP rendering and memory

The BSP provider owns Quake II/III lightmap packing, PVS, static mesh batches
and Quake III collision. It links the shared `mesh` library for vertex sources,
triangle element packing and index readers. Consumers of a geometry element
read its declared index width, not an assumed integer array.

The SIMD interpolation vertex is a temporary value: static batches store
only exact float components used by the emitted material. Quake III keeps
position, normal, diffuse/lightmap UVs and RGBA (56 bytes per vertex).
Quake II keeps position, normal, diffuse/lightmap UVs and an optional detail UV
(40 or 48 bytes). No reduced precision, inferred UVs or omitted attributes.
The previous 80-byte SIMD layout embedded both dialects' unused channels and
alignment padding in every retained vertex. The mesh plugin packs eligible
triangle indices to 16 bits; batches addressing more than 65,536 vertices
keep 32-bit indices. Geometry sources share one vertex buffer per batch.

The per-face cluster memberships are only a *building* index. Once batching
has grouped final nodes by their union of leaf memberships, it releases that
index; the mapped BSP visibility tree, actual PVS and node group membership
remain intact. As in the original [Quake III renderer](https://github.com/id-Software/Quake-III-Arena/blob/master/code/renderer/tr_world.c),
visibility is recomputed only when the camera cluster changes. Static
batch memberships freeze into packed inclusive cluster spans; clustered
nodes remain independent. Quake II expands the current compressed PVS row
into one reusable buffer; Quake III reads its mapped row in place. The
cluster span intersects that row, so no dense per-camera copy or scene graph
enumeration is required. Only nodes whose actual hidden state differs are
mutated. External visibility changes are reconciled on the next cluster
transition, not by an additional frame-based cache. Unclustered/outside
world and absent-PVS behavior is unchanged. No change to visibility or level
geometry.

## Shader and lightmap bindings

Each loaded world owns one static material per exact source shader,
resolver prototype and actual lightmap atlas. Spatial batches share that
material while their geometry, visibility and lightmap coordinates remain
independent. They are never shared across different world loads. Consumers
configure each actual binding once through `WorldEnumerateStaticMaterials`;
the source shader name is preserved separately from the material's display
name. Per-instance changes (e.g. direct fixture reconstruction) must copy
the shared base before changing it, just as movable models do. The temporary
binding lookup is discarded at the end of registration.

Run `make -f plugins/Checks.mk mesh bsp-geometry bsp-visibility` for all buffer layouts,
16/32-bit boundary, logical float attributes, baked-light coordinates and
Quake II/III visibility, invalid rows, external mutation and independent world
ownership tests.

## Authored-vertex render-only sections

A host that already owns collision and live light may request the
`WorldRenderLoaderV1` authored-vertex Q3 policy. It loads only render data,
not a second collision tree or light grid. The section must have no baked
lightmap atlas or baked direct fixture. Its standard vertex RGB/A, diffuse UV,
positions and normals feed the compact 48-byte position/normal/UV/color
stream. Authored imported triangles reverse Q3's compiled winding convention
rather than changing orientation based on the original shading normal; the
cooker verifies the exact source orientation. Bind the host's *actual source material*, without creating a white
atlas or overwriting its multiply sampler or mutable shader uniforms. The
old baked-light Q2/Q3 path is unchanged. For live shadows, camera-only PVS
is not used: a camera-occluded node can cast a visible sun shadow. Section
residency and renderer frustum culling remain independent. An explicit
shadow-aware visibility policy would need its own native tests.
