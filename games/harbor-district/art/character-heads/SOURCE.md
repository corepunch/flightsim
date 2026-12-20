# Harbor head mesh sources

[Pistachio, 2 Human Head Basemeshes](https://opengameart.org/content/2-human-head-basemeshes), CC0 1.0.
The two original Wavefront OBJs are stored here unchanged:

- Female (760 source triangles including the bust): `57fc5d2aaffee97f801c823b0e27a30ac68bace3fae801f61c39d9da315db27d`.
- Male (776 source triangles including the bust): `712a3178ae870ce4639b2e14ca1e4d3d7d5a9376eeaea0a4ede7231aacd1b72a`.

The Harbor cooker clips off the bust, reduces the remaining triangles to
300 per head offline, protects the neck boundary and rear texture seam, and
fits the result into the current Head and Neck bind space. Original quick
UVs are not used. Face color comes from the appearance tiles in
[`../character-portraits/faces.jpg`](../character-portraits/faces.jpg) and is
packed into the cooked body atlas. Hair is part of the head surface, not a
second mesh. The original source heads are excluded from the app. No Blender,
donor skeleton, GTA assets, or retargeting is involved.
