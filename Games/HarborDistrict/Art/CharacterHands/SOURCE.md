# Harbor District hand mesh

[MakeHuman HM08 base mesh](https://github.com/makehumancommunity/makehuman/blob/master/makehuman/data/3dobjs/base.obj)
was released under CC0 in September 2020. The [OBJ header](https://raw.githubusercontent.com/makehumancommunity/makehuman/master/makehuman/data/3dobjs/base.obj)
credits Data Collection AB, Joel Palmius and Jonas Hauquier.

Source OBJ SHA-256 `8e761e6624b8f54536409135d1636da63b32486a90d4897f84e121d144f6fb4c`.

The MakeHuman wrist and palm measurements served as proportion references.
[harbor_hands.py](../../Tools/Characters/harbor_hands.py) builds the 164-triangle mesh
directly from the Mixamo joint positions. Coordinates are in millimetres
relative to the wrist. The positive X axis points toward the fingers, Y
points out of the back of the hand and Z points toward the thumb. The cooker
reflects this layout for the right hand.

The palm broadens from a ten-edge wrist inside the cuff. The thumb and
index finger are thickened for the third-person camera. The last three
fingers share a sloping tip and blend the original middle, ring and little
finger chains in a 1:2:1 ratio. Both hands share the same
[square pattern](../CharacterPortraits/hands.jpg). Only the fitted geometry
and packed texture ship in each appearance.
