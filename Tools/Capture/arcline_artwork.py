"""Use the career cast for both Arcline storefront formats."""

import json
from functools import lru_cache
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont, ImageOps


ROOT = Path(__file__).resolve().parents[2]
STORY = ROOT / "Games/arcline/Resources/Story"


@lru_cache(maxsize=1)
def cast():
    return json.loads((STORY / "career.json").read_text())["characters"]


def portrait_caption(size, character_id, text, left, height, locale, renderer, compositor):
    width, length = size
    wide = width / length >= 1.9
    character = cast()[character_id]
    with Image.open(STORY / character["portrait"]) as source:
        portrait = source.convert("RGBA")
    if not left:
        portrait = ImageOps.mirror(portrait)
    target_height = round(length * height)
    portrait = portrait.resize((round(portrait.width * target_height / portrait.height), target_height),
                               Image.Resampling.LANCZOS)
    layer = Image.new("RGBA", size)
    # Keep the face in the safe area while letting the outer shoulder run off the edge.
    inset = -round(portrait.width * (.12 if wide else .26))
    origin = (inset if left else width - portrait.width - inset, length - portrait.height)
    layer.alpha_composite(portrait, origin)

    caption = Image.new("RGBA", size)
    draw = ImageDraw.Draw(caption)
    safe = round(width * .048)
    x = safe if left else width - safe
    y = round(length * .92)
    bold = compositor["FONT"]
    outline = max(2, round(length * .0045))
    max_width = round(width * (.80 if wide else .86))
    preferred = round(length * .128)
    system_fonts = compositor["SYSTEM_HEADLINE_FONTS"]
    if locale in system_fonts:
        shape = compositor["shaped_mask"]
        mask = shape(renderer, locale, text, preferred)
        if mask.width > max_width:
            mask = shape(renderer, locale, text, max(1, int(preferred * max_width / mask.width)))
        pad = outline * 2
        edge = ImageOps.expand(mask, border=pad)
        border = edge.filter(ImageFilter.MaxFilter(2 * outline + 1))
        ink = Image.new("RGBA", border.size, (14, 17, 26))
        ink.putalpha(border)
        quote_x = x if left else x - mask.width
        caption.alpha_composite(ink, (quote_x - pad, y - mask.height - pad))
        face = Image.new("RGBA", mask.size, (255, 227, 181))
        face.putalpha(mask)
        caption.alpha_composite(face, (quote_x, y - mask.height))
        quote_height = mask.height
    else:
        index = compositor["headline_face"](text)
        face = ImageFont.truetype(bold, preferred, index=index)
        font_size = min(preferred, int(preferred * max_width / max(1, face.getlength(text))))
        if font_size < length * .045:
            raise ValueError(f"Shorten Arcline’s {locale} line for the storefront: {text}")
        face = ImageFont.truetype(bold, font_size, index=index)
        draw.text((x, y), text, font=face, anchor="lb" if left else "rb", fill="#FFE3B5",
                  stroke_width=outline, stroke_fill="#0E111A")
        quote_height = font_size

    name = character["name"].upper()
    hue_ink = {"mara": "#FFB58D", "ren": "#96E9E0", "inez": "#FFDB7F", "cass": "#D6BFFF"}
    label = ImageFont.truetype(bold, round(length * .033), index=0)
    draw.text((x, y - quote_height - round(length * .012)), name, font=label,
              anchor="lb" if left else "rb", fill=hue_ink[character_id],
              stroke_width=outline, stroke_fill="#0E111A")
    layer.alpha_composite(caption)
    return layer
