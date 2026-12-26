# Pressure Lock surface paint

Run `python3 -B games/signal-breach/tools/pressure_surface_guide.py` from
the repository root to regenerate the [guide](PressureSurfacesUV.png).
The [ImageGen master](PressureSurfacesPaint.png) uses the same 1536 × 1024
coordinates. The left island is a single door leaf. The upper right holds
one wall bay. The two lower rectangles are repeating deck and work-pad skins.

The [staging script](../tools/pressure_surfaces.py) combines this original
paint with Speedy's local `ts_andromeda` finishes for internal builds.
The [Drive manifest](https://drive.google.com/file/d/1nDttcAXXcPWjStRToP3leCr4tMEnw3P4/view?usp=drivesdk)
identifies the private sources. Keep the pack and composited output outside
the app bundle and source control. The guide and paint contain no pack pixels.

## Built-in ImageGen prompt

Paint over this exact 1536 by 1024 UV guide for a game-ready sci-fi industrial surface texture atlas. The guide is a strict pixel registration mask. Preserve canvas ratio, layout, panel sizes, centers, palette and edge locations. Four flat orthographic texture islands fill the entire image to its outer edges without blank margins or gutters. Preserve these divisions exactly: the LEFT 37.5% is a single tall pressure door leaf from top to bottom. Keep amber vertical lights on its far left, broad two-tone slate enamel armor plates and orange double chevrons pointing RIGHT at mid-height. The entire UPPER RIGHT (x=37.5–100%, y=0–50%) is a full wide horizontal bulkhead bay, illuminated cyan light slot, amber lamps in side posts, vent and blue enamel inset panel. The LOWER RIGHT half contains two separate square floor textures divided at x=68.75%. Each floor has exactly 2 columns by 4 rows of long, quiet, low-contrast metal plates, precise matching dark seams on all outer edges so they repeat seamlessly. Small vents as indicated. The first is cool blue slate, second slightly greener steel with orange dashed rails on left and right. Only the wall and door have lit lenses. Hand-painted polished mobile strategy game diffuse texture, blue-grey powder-coated spaceship steel, cool pale bevel highlights, inset seams, bolts, soft recess occlusion, subtle edge chips and restrained surface wear. Strong, simple and bold sci-fi industrial design with convincing painted depth, very easy to read at thumbnail scale. Floor stays muted and clean for gameplay readability. No perspective, no scene, no objects outside their islands, no global directional lighting, no flares, no numbers, no lettering, no typography or watermarks. Do not shift the guides. Do not make a double door: just one panel for mirroring later.
