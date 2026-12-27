"""Build one indexed, mipmapped BC1/BC7 cache of opaque city albedo photos."""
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

    # Average light, not gamma-encoded bytes. The sRGB sampler decodes on sample.
    size = tuple(max(1, n // 2) for n in image.size)
    rgb = np.asarray(image, dtype=np.float32) / 255
    linear = np.where(rgb <= .04045, rgb / 12.92, ((rgb + .055) / 1.055) ** 2.4)
    channels = [Image.fromarray(channel).resize(size, Image.Resampling.BOX)
                for channel in linear.transpose(2, 0, 1)]
    linear = np.stack(channels, axis=-1)
    rgb = np.where(linear <= .0031308, linear * 12.92, 1.055 * linear ** (1 / 2.4) - .055)
    return Image.fromarray(np.rint(rgb * 255).clip(0, 255).astype("uint8"))


def bc1(image):
    import numpy as np
    from PIL import Image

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


def bc7(image):
    import ispc_texcomp as encoder
    import numpy as np
    import texture2ddecoder

    # RGB-only partitions (modes 0–3) represent opaque alpha exactly.
    settings = encoder.BC7EncSettings([True, True, False, False], [2] * 8, False, 32, 16, 0, 0, 0, 3)
    blocks = bytearray()
    while True:
        # Only the encoder sees the replicated edges of a partial block.
        # Retain the actual texel dimensions through the 1x1 mip.
        pixels = np.asarray(image.convert("RGBA"))
        padded = np.pad(pixels, ((0, -image.height % 4), (0, -image.width % 4), (0, 0)), mode="edge")
        h, w, _ = padded.shape
        data = encoder.compress_blocks_bc7(encoder.RGBASurface(padded.tobytes(), w, h), settings)
        if len(data) != w * h:
            raise ValueError("Invalid BC7 encoder output")
        decoded = np.frombuffer(texture2ddecoder.decode_bc7(data, w, h), dtype=np.uint8)
        bgra = decoded.reshape(h, w, 4)[:image.height, :image.width]
        error = np.abs(np.asarray(image, dtype=np.float32) - bgra[:, :, 2::-1])
        if (bgra[:, :, 3].min() != 255 or np.mean(error * error) > (100 if blocks else 25) or
                np.count_nonzero(error > 40) > (.01 if blocks else .001) * error.size):
            return None
        blocks.extend(data)
        if max(image.size) == 1:
            return blocks
        image = smaller(image)


def encode(image):
    if (image.mode != "RGB" or image.getexif().get(274, 1) != 1 or
            image.info.get("icc_profile") or max(image.size) > 512 or
            any(n % 4 for n in image.size)):
        return None
    blocks = bc1(image)
    if blocks:
        return 1, blocks
    # More bits for saturated trim and lettering that fail the BC1 gate.
    blocks = bc7(image)
    return (7, blocks) if blocks else None


def cook(path, sources):
    from PIL import Image

    # Keep one small directory before the blocks. All offsets are absolute.
    record = struct.Struct("<64sHHIII")
    with path.open("wb") as target:
        target.seek(8 + len(sources) * record.size)
        entries = []
        for source in sources:
            name = source.name.encode("utf-8")
            if len(name) >= 64:
                continue
            with Image.open(source) as image:
                encoded = encode(image)
                if encoded:
                    codec, blocks = encoded
                    entries.append(record.pack(name, *image.size, target.tell(), len(blocks), codec))
                    target.write(blocks)
        target.seek(0)
        target.write(struct.pack("<4sI", b"BCP2", len(entries)))
        target.writelines(entries)
    print(f"City block photos: {len(entries)} of {len(sources)}, {path.stat().st_size} bytes")


if __name__ == "__main__":
    cook(Path(sys.argv[1]), photos())
