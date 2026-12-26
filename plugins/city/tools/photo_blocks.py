"""Build one indexed, mipmapped BC1 cache of opaque city albedo photos."""
import io
import json
from pathlib import Path
import struct
import sys

from city import ARCHITECTURE


def photos():
    catalog = json.loads((ARCHITECTURE / "catalog.json").read_text())
    return sorted({ARCHITECTURE / (entry["name"] + ".jpg")
                   for group in ("facades", "bays", "panels") for entry in catalog[group]})


def smaller(image):
    import numpy as np
    from PIL import Image

    # Average light, not gamma-encoded bytes. BC1 sRGB decodes on sample.
    size = tuple(max(1, n // 2) for n in image.size)
    rgb = np.asarray(image, dtype=np.float32) / 255
    linear = np.where(rgb <= .04045, rgb / 12.92, ((rgb + .055) / 1.055) ** 2.4)
    channels = [Image.fromarray(channel).resize(size, Image.Resampling.BOX)
                for channel in linear.transpose(2, 0, 1)]
    linear = np.stack(channels, axis=-1)
    rgb = np.where(linear <= .0031308, linear * 12.92, 1.055 * linear ** (1 / 2.4) - .055)
    return Image.fromarray(np.rint(rgb * 255).clip(0, 255).astype("uint8"))


def encode(image):
    import numpy as np
    from PIL import Image

    if (image.mode != "RGB" or image.getexif().get(274, 1) != 1 or
            image.info.get("icc_profile") or max(image.size) > 512 or
            any(n % 4 for n in image.size)):
        return None
    blocks = bytearray()
    while True:
        stream = io.BytesIO()
        image.save(stream, format="DDS", pixel_format="DXT1")
        dds = stream.getvalue()
        size = ((image.width + 3) // 4) * ((image.height + 3) // 4) * 8
        if dds[84:88] != b"DXT1" or len(dds) != 128 + size:
            raise ValueError("Invalid BC1 encoder output")
        decoded = np.asarray(Image.open(io.BytesIO(dds)).convert("RGBA"))
        if decoded[:, :, 3].min() != 255:
            return None
        if not blocks:
            # Protect signage and vivid, high-contrast trim. Keep the JPEG
            # when overall error or the tail of the RGB error is too large.
            error = np.abs(np.asarray(image, dtype=np.float32) - decoded[:, :, :3])
            if np.mean(error * error) > 100 or np.count_nonzero(error > 40) > .01 * error.size:
                return None
        blocks.extend(dds[128:])
        if max(image.size) == 1:
            return blocks
        image = smaller(image)


def cook(path, sources):
    from PIL import Image

    # Keep one small directory before the blocks. All offsets are absolute.
    record = struct.Struct("<64sHHII")
    with path.open("wb") as target:
        target.seek(8 + len(sources) * record.size)
        entries = []
        for source in sources:
            name = source.name.encode("utf-8")
            if len(name) >= 64:
                continue
            with Image.open(source) as image:
                blocks = encode(image)
                if blocks:
                    entries.append(record.pack(name, *image.size, target.tell(), len(blocks)))
                    target.write(blocks)
        target.seek(0)
        target.write(struct.pack("<4sI", b"BCP1", len(entries)))
        target.writelines(entries)
    print(f"City BC1 photos: {len(entries)} of {len(sources)}, {path.stat().st_size} bytes")


if __name__ == "__main__":
    cook(Path(sys.argv[1]), photos())
