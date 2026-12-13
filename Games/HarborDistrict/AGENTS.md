# Harbor District asset replacements

- For character work, follow the [modeling checklist](CHARACTERS.md#modeling-checklist) for mirrored geometry, seam direction, collar depth, face fitting and in-game review.
- Replacing art means replacing it **everywhere** in this project. Check authored and generated districts, near and distant LODs, defaults, previews, sample scenes, asset cookers and packaged resources. Do not retain obsolete art as a hidden fallback.
- Remove superseded assets, duplicate geometry builders, materials, imports, and stale references in the same change. Before deleting files, verify references in game data, build rules, tools, test fixtures and other projects. Retain active source inputs and shared assets used elsewhere. Never remove another game's files as cleanup.
- Verify the former problem site and at least one other relevant location at near and far distances. Add a regression check that catches the old path returning. Inspect the built resource set when changing asset files.
- Keep environment surfaces photo-based and CC0, with documented provenance. No generated environment diffuse textures. For faces, [paint directly on the head UV layout](Art/CharacterPortraits/README.md); never project or blend headshots. Check front, profiles, and rear seams in the game renderer. Garment islands may use registered front/back views. Cook with scripts; do not use Blender.

- Cars and characters must not use painted or projected blob shadows. Keep normal geometry-based shadow casting and static environment AO.
