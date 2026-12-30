# Neon Meridian tower walls

These original images were drawn with the built-in OpenAI ImageGen tool for Arcline. The prompts use no reference images. No disc assets are included. Keep the original PNGs in the private CorePunch working-materials library. The game ships three 256 × 256 RGB PNGs with linear filtering within and between mip levels.

Each prelit tile repeats over 48 × 48 metres. Indigo and bronze cover upper walls. The service tile covers tower bases and mechanical structures. The artwork contains the window lighting and panel shading.

## Source PNGs

| File | Master SHA-256 |
| --- | --- |
| indigo.png | `44e8c21a52bb0aa597963f31d175964c1c0e1e350a99e8800745e7475def2409` |
| bronze.png | `68996ac2eb0af5bac4371af9b5d1b24ead60416505c9ef64263d47f414446d8e` |
| service.png | `55063f35677440a867db7b0b95437733a0939ddc211b098bb68119eff6b3e023` |

For each verified master, run `sips --resampleHeightWidth 256 256 "$master" --out "$runtime"`. The master determines the exact image. Regenerating a prompt produces a new design.

## ImageGen prompts

Each prompt combines this common opening with the corresponding paragraph below.

> Use case: stylized-concept. A single square seamless repeatable 2D game diffuse texture for a skyscraper wall in an original late 1990s PC futuristic arcade racer, night time. Strictly flat orthographic FRONT ELEVATION. The whole square image IS the texture, full bleed edge to edge. We see only the continuous surface of a vast tower, no corners, no sides, no roof, no base, no sky, no ground, no camera perspective. Exactly parallel lines. Tile perfectly on both axes with dark narrow seams at the outside boundaries. Hand-painted retro industrial sci-fi, pre-lit with crisp painted highlights and dark grooves like vintage low-resolution game pixel art. Strong graphic impact even reduced to 128x128. Cover about 80 percent in massive richly detailed dark metal cladding and smoked panels, small areas of bright gold, amber and ivory glowing rectangular windows in clearly separated narrow bands. Tiny black unlit panes irregularly interrupt each strip of bright windows. About twelve floors of scale, many small windows in a ribbon, very selective distribution, dark space between ribbons. Scuffed metal and vents, bold silhouettes and restrained blue edge glints. No legible writing, no numbers, no signs, no logos, no icons, no people, no game UI, no random neon lines or large flares. No atlas, no border.

### indigo.png

> Midnight indigo slab tower. Two long inset horizontal window strips across most of the width, one near the upper quarter, one below mid-height. Each strip has two thin rows of little vivid yellow-lit office windows. Broad unlit blue-violet metal panels with staggered fine rectangular panel seams and a few strong vertical shadow breaks. Stepped projecting steel sills with slim highlights, one narrow ventilation grille. Clean architectural look, softly weathered.

### bronze.png

> Art deco industrial power headquarters. Graphite steel, blue-black panels with hints of bronze trim, broad vertical piers. Asymmetric masses of dark cladding framing recessed banks of intensely luminous tiny windows, amber and cream. Three rows of office windows in short bands on the left at upper third, a larger cluster of pin-bright vertically divided panes on the right at lower third. A slit of vents, a shallow bevel, one large inset rectangle and a broad shadowed ledge. No central symmetry.

### service.png

> Lower tower service annex. Cool midnight blue gunmetal plates, broad charcoal louvred vents, long layered recessed channels and structural ribs, rugged industrial mechanical architecture. One thin interrupted gold-lit clerestory strip about a third of the way from the top, several tiny warm indicator lights at lower left, otherwise dark unlit service cladding, a large stepped panel with chamfered corners. Ambient blue highlights on worn metal edges.
