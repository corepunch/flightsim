"""Small synthetic fixtures. No disc, donor art, installer or network required."""

import io
import json
import struct
import tempfile
import unittest
import zipfile
from pathlib import Path

from PIL import Image

from disc import SECTOR, open_disc
from library import Library
from mesh import decode, matrix
from models import track


def triangle(dk11=False):
    """One material, three vertices and one face in either container."""
    vertices = b"".join(struct.pack("<8f", *xyz, 0, 0, 1, 0, 0)
                        for xyz in ((0, 0, 0), (1, 0, 0), (0, 1, 0)))
    face = struct.pack("<3H2x3f", 0, 1, 2, 0, 0, 1)
    material = struct.pack("<II3f28x16s36x", 0, 0, 1, 1, 1, b"mat")
    if dk11:
        header = bytearray(104)
        struct.pack_into("<4s4xIII", header, 0, b"DK11", 3, 1, 1)
        struct.pack_into("<16f", header, 40, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1)
        return bytes(header) + vertices + face + material
    header = bytearray(196)
    header[:12] = b"RDEH5000DK23"
    header[80:88] = b"PMOC2000"
    struct.pack_into("<6I", header, 128, 1, 0, 3, 3, 3, 1)
    header[188:196] = b"RDHV1000"
    transform = struct.pack("<8s44x16f", b"TRAP2000", 1, 0, 0, 0, 0, 0, 1, 0, 0, 1, 0, 0, 0, 0, 0, 1)
    return (bytes(header) + vertices + b"RDHT1000" + face + b"RDHM1000" + material
            + b"REIH1000" + transform)


def disc_image(path):
    def entry(name, sector, size, flags):
        n = 33 + len(name)
        return struct.pack("<BxI4xI11xB6xB", n, sector, size, flags, len(name)) + name

    archive = io.BytesIO()
    with zipfile.ZipFile(archive, "w") as out:
        folder = "Data/Models/Tracks/Place/Short/"
        out.writestr(folder + "place.track", b"")
        out.writestr(folder + "Place.lst", b"ACTIVE\r\n")
        out.writestr(folder + "active.DK4", triangle())
        out.writestr(folder + "unused.DK4", b"invalid")
    image = bytearray(21 * SECTOR)
    desc = 16 * SECTOR
    image[desc:desc+7] = b"\x02CD001\x01"
    image[desc+88:desc+91] = b"%/E"
    image[desc+156:desc+190] = entry(b"\0", 17, SECTOR, 2)
    for sector, record in ((17, entry("Data".encode("utf-16-be"), 18, SECTOR, 2)),
                           (18, entry("dethkarz.dkz;1".encode("utf-16-be"), 19, len(archive.getvalue()), 0))):
        image[sector*SECTOR:sector*SECTOR+len(record)] = record
    image[19*SECTOR:19*SECTOR+len(archive.getvalue())] = archive.getvalue()
    path.write_bytes(image)


class WorkflowTests(unittest.TestCase):
    def test_disc_to_glb(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "disc.iso"
            disc_image(path)
            with open_disc(path) as archive:
                library = Library(path, archive)
                source = library.assets["tracks"]["Place_Short"]
                scene = track(library, "Place_Short", source)
                output = io.BytesIO()
                scene.write(output)
            self.assertEqual(list(path.parent.iterdir()), [path])
        data = output.getvalue()
        magic, version, size, n = struct.unpack_from("<4sIII", data)
        self.assertEqual((magic, version, size), (b"glTF", 2, len(data)))
        doc = json.loads(data[20:20+n])
        self.assertEqual(doc["accessors"][0]["min"], [0, 0, -1])
        self.assertEqual(doc["accessors"][3]["count"], 3)
        self.assertEqual(scene.bindings[0][-1], "unresolved")

    def test_wheel_and_component(self):
        for data in (triangle(), triangle(dk11=True)):
            vertices, faces, materials = decode(data)
            self.assertEqual((len(vertices), len(faces), materials[0][:3]), (3, 1, (0, 0, "mat")))
            self.assertIsNone(matrix(data))

    def test_key_is_applied_only_to_model_texture(self):
        image = Image.new("P", (2, 1))
        image.putpalette([0, 255, 0, 12, 34, 56] + [0] * 762)
        image.putdata([0, 1])
        bmp = io.BytesIO()
        image.save(bmp, format="BMP")
        name = "Data/Textures/Grate.bmp"
        with zipfile.ZipFile(io.BytesIO(), "w") as archive:
            archive.writestr(name, bmp.getvalue())
            library = Library(None, archive)
            self.assertEqual(library.resolve(Path("Data/Models/Car"), "grate"), name)
            for keyed in (True, False):
                png, _ = library.png(name, keyed)
                with Image.open(io.BytesIO(png)) as result:
                    pixels = result.convert("RGBA")
                    self.assertEqual(pixels.getpixel((0, 0)), (0, 255, 0, 0 if keyed else 255))
                    self.assertEqual(pixels.getpixel((1, 0)), (12, 34, 56, 255))

    def test_invalid_component(self):
        bad = bytearray(triangle())
        struct.pack_into("<H", bad, 196 + 3*32 + 8, 3)
        for data in (b"", b"DK11", triangle()[:300], bytes(bad)):
            with self.subTest(length=len(data)), self.assertRaises(ValueError):
                decode(data)


if __name__ == "__main__":
    unittest.main()
