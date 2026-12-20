# Art and geometry

- Check shared references before removing unused art. Size power-of-two textures for UV coverage, repeats and viewing distance. Verify loader resizing and packaged sizes when building. Check one representative mesh for placement, normals, redundant faces and triangle counts per LOD.
- Convert OBJ ship attachments to `(-x,y,-z)` in metres and run `tools/validate_ships.py`.
