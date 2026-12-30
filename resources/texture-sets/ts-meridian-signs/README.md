# Neon Meridian signs

Original OpenAI ImageGen artwork for Arcline, made with the built-in tool from text alone. The masters and these prompts belong in the private CorePunch working-materials library. Only the RGB runtime PNGs are staged. No Dethkarz assets are included.

| Atlas | Runtime pixels | Master SHA-256 |
| --- | --- | --- |
| boards.png | 256 × 256 | `838adb659ad751ad35e005aeb4a6d35fd3629e4eae4c523ddd476dc7c67a8f59` |
| sponsors.png | 256 × 128 | `5df9d28386918d3f5f6f68c6886f85319423a7909299e80adb98c3541c76a89d` |
| gantry.png | 256 × 256 | `9f3f91a880f48a0a8c66e52b4eba390d6d448e4aa94340d0129ef637d5cbe50f` |
| digits.png | 128 × 64 | `ef845e03ee41976b065b27a4da5b7e3d4bc67293062cf020934b3c2f11d6b6ca` |

Resize verified sources with `sips --resampleHeightWidth "$height" "$width" "$master" --out "$runtime"`. Use nearest filtering with a texel inset on all atlas cells. Windowed lamps share the gantry image and use the race phase for their tint. The number plate boundaries follow the painted bezels at columns 0, 28, 53, 78, 104 and 128.

## ImageGen prompts

Append the paragraph for each atlas to this shared opening.

> A single original production-ready flat game texture atlas for a late 1990s futuristic arcade racing game, rendered like meticulously painted pixel art, very crisp strong graphic readability at tiny screen size. ABSOLUTELY STRAIGHT-ON orthographic 2D front surfaces. Art reaches each edge, no external margins or padding, no perspective, no camera, no mockup, no scenery, no watermark. Strict equal subdivisions, dark outer edges in each cell, no overlapping boundaries.

### boards.png

> SQUARE 1:1 texture sheet, four equal full-width HORIZONTAL ROWS stacked vertically, precisely 25% height each. Each row is a very wide 4:1 illuminated motorsport warning sign, thin bevelled metal perimeter and dark inner line, tiny rivets in corners, industrial wear at edges. Heavy bold italic racing lettering, centered and HUGE, taking up most of the height. Only the exact words stated. FIRST ROW: warm ivory word “START” on deep navy-black enamel with gold and black diagonal hazard stripes flanking the word. SECOND ROW: ivory word “CAUTION” on luminous red enamel, with white outer pinstripe. THIRD ROW: large condensed jet black italic text “MAX SPEED 600” on bright amber safety yellow, 600 slightly larger. FOURTH ROW: massive ivory word “GO” on luminous emerald green with white double chevrons pointing RIGHT on both sides. No other words, no numbers except 600, no smaller text. Four exactly equal rows.

### sponsors.png

> Wide landscape 2:1 atlas of FOUR different 1:2 vertical advertising posters in four EQUAL columns, each exactly 25 percent of the full image width and all full height, aligned side by side touching. Huge strong distinctive retro-future fictional sponsor emblems inspired by Japanese racing, vibrant screenprinted graphics, soft luminous ink, a few CRT scanlines, maximum contrast, large single iconic symbols, thoughtful use of negative space. FIRST poster: deep ultramarine blue background with a huge white and icy cyan winged angular falcon emblem and sharp slant bold white word “VOLT” below. SECOND poster: vivid warm scarlet vermilion background with big cream stylised leaping tiger head and bold yellow “RAX” wordmark below. THIRD poster: golden yellow field, giant black spinning geometric three-bladed turbine with black bold italic “AXON” below. FOURTH poster: turquoise green field with dark blue curling ocean wave and white round moon and bold cream word “TIDE” below. No fine print, no extra lettering, no external framing or gaps.

### gantry.png

> SQUARE 1:1 material atlas split precisely into FOUR equal SQUARE quadrants, 2 by 2. Single set of industrial starting gantry materials in coal-black worn futuristic steel with cool blue-grey highlights. UPPER LEFT: an entire square packed edge-to-edge with a massive structural X cross brace over a dark open slatted metallic grille, beveled edges and round silver bolts, very legible and chunky. UPPER RIGHT: edge-to-edge bold evenly spaced diagonal safety hazard stripes alternating dirty traffic yellow and jet black, thick four yellow stripes with small realistic paint chips, NO border. LOWER LEFT: square anthracite layered metal plate with inset panel, thin bright beveled edges, vents and chunky exposed bright rivets, brushed dark titanium. LOWER RIGHT: exactly ONE circular luminous pure white racing signal lamp straight on, almost filling the square, white core with bright white concentric Fresnel rings, bright highlights in a charcoal round metal hood on black square. Lamp is NEUTRAL GRAYSCALE WHITE for color tinting in game. No text, no numbers, four clean equal square quadrants.

### digits.png

> Landscape wide texture atlas, exactly TWO equally high rows of FIVE equally wide dark metal racing number tiles. EXACT aligned rectangular 5-column 2-row grid, all identical sizes; no outside margin. Exactly ten separate single numerals in consecutive order, no other symbols or words. Top row “0 1 2 3 4” and bottom row “5 6 7 8 9”. Each cell has ONLY ONE large heavy square racing stencil numeral in glowing warm ivory white on near-black navy background with fine gunmetal edges. Numbers crisp and centered with minimum 10 percent dark margin on every side of each glyph. Same typeface and scale throughout. This is a digit sprite sheet.
