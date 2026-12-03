"""Side-by-side sheets: a reference image on the left, a generated one on the right."""

from PIL import Image, ImageDraw

GAP, CAPTION = 16, 18


def side_by_side(reference, generated, output, crop=None, zoom=1):
    """Write both images at the same scale, cropped to the same texels.

    `crop` is (left, top, width, height); without it both images are cut to
    the size they share. `zoom` enlarges whole texels so tile detail can be
    judged without resampling.
    """
    images = [Image.open(path).convert("RGBA").convert("RGB") for path in (reference, generated)]
    if crop is None:
        crop = (0, 0, min(image.width for image in images), min(image.height for image in images))
    left, top, width, height = crop
    images = [image.crop((left, top, left + width, top + height)) for image in images]
    if zoom != 1:
        images = [image.resize((width * zoom, height * zoom), Image.Resampling.NEAREST) for image in images]
    width, height = images[0].size
    sheet = Image.new("RGB", (2 * width + GAP, height + CAPTION), (24, 24, 24))
    pen = ImageDraw.Draw(sheet)
    for column, (image, name) in enumerate(zip(images, (reference, generated))):
        sheet.paste(image, (column * (width + GAP), CAPTION))
        pen.text((column * (width + GAP) + 4, 3), str(name), fill=(220, 220, 220))
    output.parent.mkdir(parents=True, exist_ok=True)
    sheet.save(output)
