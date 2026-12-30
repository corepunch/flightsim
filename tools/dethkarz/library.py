"""Names and texture resolution for the Dethkarz PC data archive."""

import hashlib
import io
from collections import defaultdict
from pathlib import PurePosixPath as Path

from disc import LOADING, loading_images

IMAGE_SUFFIXES = (".bmp", ".tga", ".psd")
TEXTURE_FIELDS = "group source archive png width height mode alpha_used sha256".split()


def group(name):
    if "/mipmaps/" in name.lower():
        return "Mipmaps"
    if name.startswith("Data/Models/Tracks/"):
        return name.split("/")[3]
    if "/Car/" in name:
        return "Cars"
    if "/Fonts/" in name:
        return "Fonts"
    if any(key in name for key in ("/UserInterface/", "/HUD/", "/UI/")) or name in LOADING:
        return "Interface"
    return "Shared"


def png_name(name):
    # Keep the original suffix. Some TGA and BMP pairs share a stem.
    return "textures/" + name.removeprefix("Data/") + ".png"


def has_alpha(image):
    return "A" in image.getbands() and image.getchannel("A").getextrema()[0] < 255


def png_bytes(image, keyed=False):
    options = {}
    if keyed:
        # DK material bit 3 selects the pure green palette entries.
        palette = image.getpalette()
        if image.mode != "P" or not palette:
            raise ValueError("Color-keyed material needs a palette")
        options["transparency"] = bytes(
            0 if palette[i:i+3] == [0, 255, 0] else 255
            for i in range(0, len(palette), 3)
        )
        if 0 not in options["transparency"]:
            raise ValueError("No green color key in material palette")
    out = io.BytesIO()
    image.save(out, format="PNG", **options)
    return out.getvalue()


class Library:
    def __init__(self, iso, archive):
        self.iso = iso
        self.archive = archive
        self.loading = None
        self.paths = {}
        self.images = defaultdict(list)
        self.assets = {"textures": {}, "tracks": {}, "cars": {}}
        self.originals = []
        for name in archive.namelist():
            if name.endswith("/"):
                continue
            if (not name.startswith("Data/") or "\\" in name or ":" in name or
                    any(p in ("", ".", "..") for p in name.split("/"))):
                raise ValueError(f"Unsafe archive path {name!r}")
            lower = name.lower()
            if lower in self.paths:
                raise ValueError(f"Duplicate archive entry {name}")
            self.paths[lower] = name
            if lower.endswith(IMAGE_SUFFIXES):
                self.assets["textures"][name] = name
                self.images[name.rsplit(".", 1)[0].lower()].append(name)
            if lower.startswith(("data/models/tracks/", "data/models/car/", "data/textures/")) or lower.endswith(IMAGE_SUFFIXES):
                self.originals.append(name)
            if lower.startswith("data/models/tracks/") and lower.endswith(".track"):
                self.assets["tracks"]["_".join(name.split("/")[3:-1])] = name
            if lower.startswith("data/models/car/") and lower.endswith("/dkcar.txt"):
                self.assets["cars"]["_".join(name.split("/")[3:-1])] = name
        for name in LOADING:
            self.assets["textures"][name] = name
            self.originals.append(name)

    def read(self, name):
        if name in LOADING:
            if self.loading is None:
                self.loading = loading_images(self.iso)
            return self.loading[name]
        entry = self.paths.get(str(name).lower())
        if entry is None:
            raise ValueError(f"Missing archive entry {name}")
        return self.archive.read(entry)

    def resolve(self, folder, stem):
        for parent in (folder, folder.parent, Path("Data/Textures")):
            matches = self.images.get(f"{parent}/{stem}".lower())
            if matches:
                if len(matches) == 1:
                    return matches[0]
                # Resolve ambiguous stems using alpha first, then the TGA version.
                return max(matches, key=self._priority)
        return None

    def _priority(self, name):
        from PIL import Image
        with Image.open(io.BytesIO(self.read(name))) as image:
            return has_alpha(image), name.lower().endswith(".tga")

    def png(self, name, keyed=False):
        from PIL import Image
        data = self.read(name)
        with Image.open(io.BytesIO(data)) as image:
            alpha = has_alpha(image)
            payload = png_bytes(image, keyed)
            return payload, alpha

    def export_png(self, name, output):
        from PIL import Image
        data = self.read(name)
        relative = png_name(name)
        target = output / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        with Image.open(io.BytesIO(data)) as image:
            image.save(target, format="PNG")
            return (group(name), name, "data1.cab" if name in LOADING else "dethkarz.dkz",
                    relative, *image.size, image.mode, int(has_alpha(image)),
                    hashlib.sha256(data).hexdigest())
