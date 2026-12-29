#!/usr/bin/env python3
"""Validate the string catalogs and the UI theme against the code that reads them.

- resources/strings/en.json has every key the sources name (L10n, L10nFormat,
  L10nList, and key literals passed to them indirectly);
- every other locale has a name and direction, only keys English has, and
  the same format specifiers, in the same order, as English;
- resources/ui/theme.json has every colour, font and metric UI.h names;
- every catalog key a screen tree (resources/ui/screens/*.json) names exists, and
  every layout the code loads is there.
"""
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
STRINGS = ROOT / "resources/strings"
THEME = ROOT / "resources/ui/theme.json"
STYLE = ROOT / "sources/ui/UI.h"

# Catalog keys are dotted, under one of these areas. Any string literal of
# that shape in the sources counts as a key, so keys picked by a ternary or
# from an array are covered too.
AREAS = ("app", "audio", "briefing", "browser", "cockpit", "combat", "controls", "debrief", "game", "hangar", "hud",
         "input", "invite", "loading", "match", "menu", "mission", "missions", "net", "part", "pause", "score", "store", "story", "units")
KEY = re.compile(r'@"((?:%s)(?:\.[a-z0-9_]+)+)"' % "|".join(AREAS))
FILES = (".dylib", ".json", ".png", ".jpg", ".cfg", ".bsp")   # resource file names that look like keys
# Stable non-UI identifiers used by native game code; the one exact fallback
# is the checkpoint application-support namespace, never displayed to users.
CONTENT_IDENTIFIERS = frozenset({"com.corepunch.flightsim"})
# Keys built at run time from a prefix: the catalog must hold these.
DYNAMIC = {"briefing.subsystem.": ["core", "engine", "shield", "turret"]}
SPEC = re.compile(r"%(?:\d+\$)?[-+ #0']*(?:\d+|\*)?(?:\.(?:\d+|\*))?(?:hh|h|ll|l|q|L|z|t|j)?([@dDiuUxXoOfFeEgGcCsSpaA%])")


def specifiers(text):
    return [s.group(0) for s in SPEC.finditer(text) if s.group(1) != "%"]


def values(value):
    return value if isinstance(value, list) else [value]


def check_translation(locale, key, value, reference):
    items, original = values(value), values(reference)
    assert isinstance(value, list) == isinstance(reference, list), f"{locale}: {key} differs from English in kind"
    assert len(items) == len(original), f"{locale}: {key} differs from English in list length"
    for item, source in zip(items, original):
        assert isinstance(item, str) and item, f"{locale}: {key} must be nonempty text or a list of text"
        assert specifiers(item) == specifiers(source), \
            f"{locale}: {key} has format {specifiers(item)}, English has {specifiers(source)}"


def dynamic_content_keys(game):
    if game.name != "driftline":
        return set()
    # DWorld's crew dialogue requests driftline.duty.<task> for the actual
    # DCrewDuty assignment. Resolve this from the same authored rows so new,
    # missing or retired tasks are checked by the ordinary catalog contract.
    shifts = json.loads((game / "maps/crew-shifts.json").read_text(encoding="utf-8"))
    tasks = set()
    for interior, definition in shifts["interiors"].items():
        for row in definition["crew"]:
            task = row.get("task")
            assert isinstance(task, str) and re.fullmatch(r"[a-z0-9]+(?:-[a-z0-9]+)*", task), \
                f"{game.name}/{interior}/{row.get('id')}: invalid dialogue task {task!r}"
            tasks.add("driftline.duty." + task)
    return tasks


def main():
    catalogs = {}
    for path in sorted(STRINGS.glob("*.json")):
        catalogs[path.stem] = json.loads(path.read_text(encoding="utf-8"))
    assert "en" in catalogs, "resources/strings/en.json is missing"
    english = catalogs["en"]["strings"]

    used, named = set(), set()
    for source in [*(ROOT / "sources").rglob("*.m"), *(ROOT / "plugins").glob("*/ui/**/*.m"),
                   *(ROOT / "games").glob("*/game/*.m")]:
        text = source.read_text(encoding="utf-8")
        used.update(k for k in KEY.findall(text) if not k.endswith(FILES))
        named.update(re.findall(r'(?:screenNamed|showScreen|screen):@"([\w-]+)"', text))
    # Screen trees name catalog keys in "title"/"kicker" ("$name" is a bound value).
    layouts = sorted((ROOT / "resources/ui/screens").glob("*.json"))
    for path in layouts:
        def walk(node):
            if isinstance(node, dict):
                for key, value in node.items():
                    if key in ("title", "kicker") and isinstance(value, str) and not value.startswith("$"):
                        used.add(value)
                    walk(value)
            elif isinstance(node, list):
                for value in node:
                    walk(value)
        walk(json.loads(path.read_text(encoding="utf-8")))
    for prefix, names in DYNAMIC.items():
        used.update(prefix + name for name in names)
    # Shop catalogs reference the same localized controls and equipment copy.
    for catalog in (ROOT / "games").glob("*/data/shop.json"):
        used.update(key for key in re.findall(r"\{#([a-z0-9_.]+)\}", catalog.read_text(encoding="utf-8"))
                    if key.startswith("hangar."))

    missing = sorted(used - english.keys())
    assert not missing, f"en.json lacks keys the code uses: {missing}"
    unused = sorted(k for k in english.keys() - used)
    assert not unused, f"en.json has keys no code uses: {unused}"

    # Game catalogs also add content keys referenced by their JSON tokens.
    overlays = 0
    for directory in sorted((ROOT / "games").glob("*/strings")):
        locales = {p.stem for p in directory.glob("*.json")}
        manifest_path = directory.parent / "game.json"
        manifest = json.loads(manifest_path.read_text()) if manifest_path.exists() else {}
        required = set(manifest.get("locales", catalogs.keys()))
        assert {"en"} <= required <= catalogs.keys(), f"{directory}: invalid locale subset {required}"
        assert locales == required, f"{directory}: locale catalogs differ from the manifest: {locales ^ required}"
    for path in sorted((ROOT / "games").glob("*/strings/*.json")):
        overlays += 1
        locale = f"{path.parent.parent.name}/{path.stem}"
        game = path.parent.parent
        own_english = json.loads((path.parent / "en.json").read_text())["strings"]
        game_english = {**english, **own_english}
        content_used = dynamic_content_keys(game)
        for content in game.rglob("*.json"):
            if "strings" not in content.relative_to(game).parts:
                text = content.read_text(encoding="utf-8")
                content_used.update(re.findall(r'\{#([a-z0-9_.]+)\}', text))
                if content.parent == game / "ui/screens":
                    for key in re.findall(r'"(?:title|kicker)"\s*:\s*"([a-z0-9_.]+)"', text):
                        content_used.add(key)
        for source in (game / "cgame").rglob("*.m"):
            # Mode-local keys also occur in ternaries and string arrays.
            literals = re.findall(r'@"([a-z][a-z0-9_]*(?:\.[a-z0-9_]+)+)"', source.read_text(encoding="utf-8"))
            content_used.update(key for key in literals if not key.endswith(FILES) and key not in CONTENT_IDENTIFIERS)
        assert content_used <= game_english.keys(), f"{locale}: missing content keys {content_used - game_english.keys()}"
        strings = json.loads(path.read_text(encoding="utf-8")).get("strings")
        assert isinstance(strings, dict), f"{locale}: no strings"
        assert own_english.keys() <= strings.keys(), f"{locale}: untranslated game keys {own_english.keys() - strings.keys()}"
        for key, value in strings.items():
            assert key in game_english, f"{locale}: {key} is not an English key"
            assert key in english or key in content_used, f"{locale}: unused content key {key}"
            check_translation(locale, key, value, game_english[key])

    for locale, catalog in catalogs.items():
        assert isinstance(catalog.get("name"), str) and catalog.get("direction") in ("ltr", "rtl"), \
            f"{locale}: needs a name and direction ltr/rtl"
        strings = catalog.get("strings")
        assert isinstance(strings, dict), f"{locale}: no strings"
        assert strings.keys() == english.keys(), f"{locale}: catalog keys differ from English: {strings.keys() ^ english.keys()}"
        for key, value in strings.items():
            assert key in english, f"{locale}: {key} is not an English key"
            check_translation(locale, key, value, english[key])

    # Keep native language selection and permission prompts in sync with the catalogs.
    import plistlib
    for name in ("Info.plist", "Info-iOS.plist"):
        info = plistlib.loads((ROOT / "resources" / name).read_bytes())
        assert set(info["CFBundleLocalizations"]) == catalogs.keys(), f"{name}: supported languages differ from catalogs"
        assert info["CFBundleDevelopmentRegion"] == "en", f"{name}: English must be the fallback"
    for locale in catalogs:
        prompt = ROOT / "resources/localizations" / f"{locale}.lproj/InfoPlist.strings"
        assert prompt.is_file() and '"NSLocalNetworkUsageDescription"' in prompt.read_text(), f"{locale}: missing native network permission text"

    theme = json.loads(THEME.read_text(encoding="utf-8"))
    style = STYLE.read_text(encoding="utf-8")
    for section, call in (("colors", "UIThemeColor"), ("fonts", "UIThemeFont"), ("metrics", "UIThemeMetric")):
        for name in re.findall(call + r'\(@"(\w+)"\)', style):
            value = theme.get(section, {}).get(name)
            if section == "colors":
                assert isinstance(value, list) and len(value) == 3 and all(0 <= c <= 1 for c in value), \
                    f"theme.json: colors.{name} must be three numbers 0..1"
            elif section == "fonts":
                assert isinstance(value, str) and value, f"theme.json: fonts.{name} missing"
            else:
                assert isinstance(value, (int, float)), f"theme.json: metrics.{name} missing"
    # A game picks its front-end motion (UIMotionStyle) in its own ui/theme.json.
    for path in [THEME, *sorted((ROOT / "games").glob("*/ui/theme.json"))]:
        motion = json.loads(path.read_text(encoding="utf-8")).get("motion", "full")
        assert motion in ("full", "fade", "none"), \
            f"{path.relative_to(ROOT)}: motion must be full, fade or none, not {motion!r}"
        # ... and the chase view's gunsight (UIGunsightStyle).
        gunsight = json.loads(path.read_text(encoding="utf-8")).get("gunsight", "crosshair")
        assert gunsight in ("crosshair", "ringAndBead"), \
            f"{path.relative_to(ROOT)}: gunsight must be crosshair or ringAndBead, not {gunsight!r}"

        # ... and how it draws its controls (ScreenSkinStyle), with the accent they take.
        skin = json.loads(path.read_text(encoding="utf-8"))
        assert skin.get("style", "neon") in ("neon", "heritage"), \
            f"{path.relative_to(ROOT)}: style must be neon or heritage, not {skin.get('style')!r}"
        accent = skin.get("colors", {}).get("accent")
        assert isinstance(accent, list) and len(accent) == 3, f"{path.relative_to(ROOT)}: colors.accent missing"

    # Every screen tree the code shows exists.
    missing_layouts = sorted(n for n in named if not (ROOT / "resources/ui/screens" / f"{n}.json").is_file())
    assert not missing_layouts, f"screens the code shows but resources/ui/screens lacks: {missing_layouts}"
    unused = sorted(p.stem for p in layouts if p.stem not in named)
    assert not unused, f"screen trees no code shows: {unused}"

    print(f"PASS: {len(english)} strings in {len(catalogs)} locales, {len(used)} used by the code and "
          f"{len(layouts)} screen trees, {overlays} game catalogs; theme complete")


if __name__ == "__main__":
    main()
