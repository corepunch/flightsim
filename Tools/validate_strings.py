#!/usr/bin/env python3
"""Validate the string catalogs and the UI theme against the code that reads them.

- Resources/Strings/en.json has every key the sources name (L10n, L10nFormat,
  L10nList, and key literals passed to them indirectly);
- every other locale has a name and direction, only keys English has, and
  the same format specifiers, in the same order, as English;
- Resources/UI/theme.json has every colour, font and metric UI.h names;
- every catalog key a screen tree (Resources/UI/screens/*.json) names exists, and
  every layout the code loads is there.
"""
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
STRINGS = ROOT / "Resources/Strings"
THEME = ROOT / "Resources/UI/theme.json"
STYLE = ROOT / "Sources/UI/UI.h"

# Catalog keys are dotted, under one of these areas. Any string literal of
# that shape in the sources counts as a key, so keys picked by a ternary or
# from an array are covered too.
AREAS = ("app", "audio", "briefing", "browser", "cockpit", "combat", "controls", "debrief", "game", "hangar", "hud",
         "input", "invite", "loading", "match", "menu", "mission", "missions", "net", "part", "pause", "score", "store", "story", "units")
KEY = re.compile(r'@"((?:%s)(?:\.[a-z0-9_]+)+)"' % "|".join(AREAS))
FILES = (".dylib", ".json", ".png", ".jpg", ".cfg")   # file names that look like keys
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


def main():
    catalogs = {}
    for path in sorted(STRINGS.glob("*.json")):
        catalogs[path.stem] = json.loads(path.read_text(encoding="utf-8"))
    assert "en" in catalogs, "Resources/Strings/en.json is missing"
    english = catalogs["en"]["strings"]

    used = set()
    for source in [*(ROOT / "Sources").rglob("*.m"), *(ROOT / "Games").glob("*/Game/*.m")]:
        used.update(k for k in KEY.findall(source.read_text(encoding="utf-8")) if not k.endswith(FILES))
    # Static icon names share the compiled ScreenTree vocabulary.
    header = (ROOT / "Sources/Shared/ScreenTree/ScreenTree.h").read_text(encoding="utf-8")
    icon_names = set(re.findall(r'"([a-z]+)"', re.search(r'ScreenIconNames\[.*?\]\s*=\s*\{(.*?)\};', header,re.S)[1]))
    for path in [*(ROOT / "Resources/UI/screens").glob("*.json"), *ROOT.glob("Games/*/UI/screens/*.json")]:
        def check_icons(node):
            if isinstance(node, dict):
                icon = node.get("icon")
                if isinstance(icon, str):
                    assert icon.startswith("$") or icon in icon_names, f"{path.relative_to(ROOT)}: unknown icon {icon}"
                for value in node.values():
                    check_icons(value)
            elif isinstance(node, list):
                for value in node:
                    check_icons(value)
        check_icons(json.loads(path.read_text(encoding="utf-8")))

    # Screen trees name catalog keys in "title"/"kicker" ("$name" is a bound value).
    layouts = sorted((ROOT / "Resources/UI/screens").glob("*.json"))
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
    for catalog in (ROOT / "Games").glob("*/Data/shop.json"):
        used.update(key for key in re.findall(r"\{#([a-z0-9_.]+)\}", catalog.read_text(encoding="utf-8"))
                    if key.startswith("hangar."))

    missing = sorted(used - english.keys())
    assert not missing, f"en.json lacks keys the code uses: {missing}"
    unused = sorted(k for k in english.keys() - used)
    assert not unused, f"en.json has keys no code uses: {unused}"

    # Game catalogs also add content keys referenced by their JSON tokens.
    overlays = 0
    for directory in sorted((ROOT / "Games").glob("*/Strings")):
        locales = {p.stem for p in directory.glob("*.json")}
        manifest_path = directory.parent / "game.json"
        manifest = json.loads(manifest_path.read_text()) if manifest_path.exists() else {}
        required = set(manifest.get("locales", catalogs.keys()))
        assert {"en"} <= required <= catalogs.keys(), f"{directory}: invalid locale subset {required}"
        assert locales == required, f"{directory}: locale catalogs differ from the manifest: {locales ^ required}"
    for path in sorted((ROOT / "Games").glob("*/Strings/*.json")):
        overlays += 1
        locale = f"{path.parent.parent.name}/{path.stem}"
        game = path.parent.parent
        own_english = json.loads((path.parent / "en.json").read_text())["strings"]
        game_english = {**english, **own_english}
        content_used = set()
        for content in game.rglob("*.json"):
            if "Strings" not in content.relative_to(game).parts:
                text = content.read_text(encoding="utf-8")
                content_used.update(re.findall(r'\{#([a-z0-9_.]+)\}', text))
                if content.parent == game / "UI/screens":
                    for key in re.findall(r'"(?:title|kicker)"\s*:\s*"([a-z0-9_.]+)"', text):
                        content_used.add(key)
        for source in (game / "Native").rglob("*.m"):
            # Mode-local keys also occur in ternaries and string arrays.
            literals = re.findall(r'@"([a-z][a-z0-9_]*(?:\.[a-z0-9_]+)+)"', source.read_text(encoding="utf-8"))
            # Resource names and reverse-DNS bundle identifiers are not UI text.
            content_used.update(key for key in literals
                                if not key.endswith(FILES) and not key.startswith(("com.", "org.", "net.", "io.")))
        for source in (game / "Swift").rglob("*.swift"):
            # Swift game modules resolve catalog keys through the typed localization bridge.
            text = source.read_text(encoding="utf-8")
            for call in ("L10nString", "notice"):
                content_used.update(re.findall(r'\b' + call + r'\s*\(\s*"([^"]+)"', text))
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
        info = plistlib.loads((ROOT / "Resources" / name).read_bytes())
        assert set(info["CFBundleLocalizations"]) == catalogs.keys(), f"{name}: supported languages differ from catalogs"
        assert info["CFBundleDevelopmentRegion"] == "en", f"{name}: English must be the fallback"
    for locale in catalogs:
        prompt = ROOT / "Resources/Localizations" / f"{locale}.lproj/InfoPlist.strings"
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
    # A game picks its front-end motion (UIMotionStyle) in its own UI/theme.json.
    for path in [THEME, *sorted((ROOT / "Games").glob("*/UI/theme.json"))]:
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
    named = set()
    for source in (ROOT / "Sources").rglob("*.m"):
        named.update(re.findall(r'(?:screenNamed|showScreen|screen):@"([\w-]+)"', source.read_text(encoding="utf-8")))
    missing_layouts = sorted(n for n in named if not (ROOT / "Resources/UI/screens" / f"{n}.json").is_file())
    assert not missing_layouts, f"screens the code shows but Resources/UI/screens lacks: {missing_layouts}"
    unused = sorted(p.stem for p in layouts if p.stem not in named)
    assert not unused, f"screen trees no code shows: {unused}"

    print(f"PASS: {len(english)} strings in {len(catalogs)} locales, {len(used)} used by the code and "
          f"{len(layouts)} screen trees, {overlays} game catalogs; theme complete")


if __name__ == "__main__":
    main()
