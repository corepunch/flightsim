"""Generate an offline HTML contact sheet from a complete export."""

import csv
from collections import Counter, defaultdict
from html import escape
from pathlib import Path
from string import Template
from urllib.parse import quote


def rows(output, name):
    with (output / name).open(encoding="utf-8", newline="") as stream:
        return list(csv.DictReader(stream))


def model_link(row):
    path = Path(row["file"])
    links = [f'<a download href="{quote(path.as_posix())}">GLB</a>']
    if path.parent.name == "tracks":
        for suffix, title in (("grid", "Grid"), ("dethkar1", "Rail 1"), ("dethkar2", "Rail 2")):
            url = quote(f"routes/{path.stem.lower()}_{suffix}.csv")
            links.append(f'<a href="{url}" download>{title}</a>')
    label = escape(path.stem.replace("_", " · "))
    return f'<li><strong>{label}</strong><span>{" ".join(links)}</span></li>'


def write_catalog(output):
    models = rows(output, "models.csv")
    tracks = {Path(m["file"]).stem for m in models if m["file"].startswith("tracks/")}
    used = defaultdict(set)
    keyed = set()
    for material in rows(output, "materials.csv"):
        path = material["png"]
        used[path].add(material["model"])
        if int(material["flags"]) & 8:
            keyed.add(path)

    filters = Counter()
    cards = []
    for image in rows(output, "textures.csv"):
        path, name = image["png"], image["source"]
        tags = ["All", image["group"]]
        if used[path] & tracks:
            tags.append("In tracks")
        if used[path] - tracks:
            tags.append("In cars")
        spec = f'{int(image["width"])} × {int(image["height"])}'
        if image["alpha_used"] == "1":
            tags.append("Alpha")
            spec += " · alpha"
        if path in keyed:
            tags.append("Color key")
            spec += " · green key"
        filters.update(tags)
        desc = escape("  ".join([name, *sorted(used[path])]))
        label = escape(Path(name).name)
        hidden = "" if "In tracks" in tags else " hidden"
        original = ""
        if (output / "originals" / name).is_file():
            original = f'<a download href="originals/{quote(name)}">Original</a>'
        cards.append(f'''<article data-tags="{escape('|'.join(tags))}" data-name="{desc.lower()}"{hidden}>
<a href="{quote(path)}" title="{desc}">
<span><img loading="lazy" decoding="async" alt="{label}" src="{quote(path)}"></span>
<strong>{label}</strong></a><small>{escape(image["group"])} · {spec}</small>
<div><a download href="{quote(path)}">PNG</a>{original}</div></article>''')

    buttons = []
    for group in dict.fromkeys(["In tracks", "In cars", "All", *filters]):
        pressed = "true" if group == "In tracks" else "false"
        label = escape(group)
        buttons.append(f'<button type="button" aria-pressed="{pressed}" data-key="{label}">'
                       f'{label} <b>{filters[group]}</b></button>')
    template = Template(Path(__file__).with_suffix(".html").read_text(encoding="utf-8"))
    html = template.substitute(
        counts=f"{len(cards)} images · {len(tracks)} layouts · {len(models)-len(tracks)} cars",
        models="\n".join(map(model_link, models)), buttons="\n".join(buttons), cards="\n".join(cards),
    )
    (output / "index.html").write_text(html, encoding="utf-8")
