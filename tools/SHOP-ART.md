# Shop card artwork

Kestrel Frontier ships a single transparent atlas at
[`games/kestrel-frontier/ui/hangar/catalog-atlas.png`](../games/kestrel-frontier/ui/hangar/catalog-atlas.png).
It has four columns and five rows of 256 × 256 cells. The catalog's
`artCell` is the zero-based cell index, counted left to right and top to
bottom. Keep that mapping stable when reordering merchandise. The card
template draws the name, price, stats and availability from the catalog.
An item can instead give an `art` filename stem for a transparent 256 × 256 PNG in `ui/Hangar`.

## Art direction

1. List the merchandise and assign it to cells before drawing. Group related
   tiers in adjacent cells so changes in shape and function read as a family.
2. Start from the actual game models and liveries when they exist. Render
   references from the same three-quarter orthographic camera with the front
   toward the lower left and one upper-left key light. For cars, steer the
   camera so wheels, bodywork and the part being sold remain recognizable.
3. Put the references into one contact sheet. Use ImageGen to redraw the sheet
   in one pass so outlines, material treatment, accent colors and light agree.
   Give each object a comparable visual size and keep its silhouette readable
   at card size. Small details should survive reduction without a dense
   outline or a bright halo.
4. Inspect the result cell by cell. Preserve the shape and livery that identify
   each item. Regenerate or refine the sheet if objects change slots, point in
   different directions or overlap. Clean up the background with an ImageGen
   pass when needed so the final PNG has transparent gaps and empty cells.

## ImageGen prompt

> Redraw this reference contact sheet as a game shop thumbnail atlas. Keep
> the exact grid and slot order. Preserve the distinctive silhouette, livery
> and function of each item. Use the same three-quarter camera, front toward
> the lower left, the same soft upper-left key light and the same restrained
> palette across the sheet. Center one complete object per occupied cell,
> leave enough transparent padding for sampling and keep empty cells fully
> transparent. Use crisp shapes that read at phone size. Omit text, numbers,
> frames, backgrounds and drop shadows.

## Packing and review

- Center the cutouts in equal square cells and keep transparent gutters for
  filtering. Kestrel's template samples 8 px inside each edge of a 256 px
  cell, so keep every silhouette inside that inset.
- Check every occupied cell against the catalog and confirm that unused cells
  are empty. Preview the actual cards at desktop size and on an iPhone,
  including the partially visible card at the edge of the scrolling strip.
- Compare neighboring tiers at the smallest supported size. Check readability
  on the game's live panel color and ensure that current tier, price and
  stats remain UI text.
- For Arcline, use the same contact-sheet workflow when drawing its card art.
  Start from Arcline's own cars, part shapes and material palette, and map
  the resulting cells through Arcline's catalog when that work is scheduled.

References for consistent angles and grid-sized illustrations.
[Kenney Space Kit isometric renders](https://opengameart.org/content/space-kit-remade)
and [Salvage and Loot Icons](https://assetstore.unity.com/packages/2d/gui/icons/salvage-and-loot-icons-sci-fi-expansion-432982).
