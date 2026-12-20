#!/usr/bin/env python3
"""Resolves the packages a product links (plugins/README.md).

  packages.py games                    game IDs and their source directories
  packages.py game-id FOLDER           resolve a game folder to its native ID
  packages.py folders GAME...          package folders, dependencies first
  packages.py chain GAME               game and its bases (game first)
  packages.py modules GAME...          game modules, bases first
  packages.py register OUT.m GAME...   writes EngineRegisterPackages and EngineHostClass

A game's packages are its game.json "packages" plus its base's; a package
brings its package.json "depends". A missing package or a cycle is an error.
Each game with game/ or cgame/ sources registers once after its packages.
"""
import json, re, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def fail(message):
    sys.exit(f"packages.py: {message}")


def load(path):
    try:
        return json.loads(path.read_text())
    except (OSError, ValueError) as error:
        fail(f"{path}: {error}")


def manifests():
    found = {}
    for path in sorted(ROOT.glob("plugins/*/package.json")):
        manifest = load(path)
        name = manifest.get("name")
        if not isinstance(name, str) or not name:
            fail(f"{path}: no name")
        if name in found:
            fail(f"{path}: package {name} is also in {found[name]['folder']}")
        host = manifest.get("host")
        if "host" in manifest and (not isinstance(host, str) or not re.fullmatch(r"[A-Za-z_][A-Za-z_0-9]*", host)):
            fail(f"{path}: invalid application host")
        library = manifest.get("library", False)
        if not isinstance(library, bool):
            fail(f"{path}: library must be a boolean")
        register = manifest.get("register")
        if library:
            if "register" in manifest:
                fail(f"{path}: a library cannot register a startup hook")
        elif not isinstance(register, str) or not re.fullmatch(r"[A-Za-z_][A-Za-z_0-9]*", register):
            fail(f"{path}: expected a register function name")
        found[name] = {"folder": path.parent.name, "depends": manifest.get("depends", []),
                       "host": host, "register": register}
    return found


def has_game_sources(folder):
    return any((folder / name).is_dir() for name in ("game", "cgame"))


def game_directories():
    """Keep the bundle and module IDs independent of source path spelling."""
    games = {}
    for folder in sorted((ROOT / "games").iterdir()):
        if not ((folder / "game.json").is_file() or has_game_sources(folder)):
            continue
        if not re.fullmatch(r"[a-z][a-z0-9]*(?:-[a-z0-9]+)*", folder.name):
            fail(f"{folder}: expected a kebab-case game folder")
        game = "".join(word.capitalize() for word in folder.name.split("-"))
        if game in games:
            fail(f"{folder} and {games[game]} have the same game ID")
        games[game] = folder
    return games


GAME_DIRS = game_directories()


def game_chain(game):
    chain = []
    while game:
        if game in chain:
            fail("game base cycle: " + " -> ".join(chain + [game]))
        if game not in GAME_DIRS:
            fail(f"no game named {game}")
        path = GAME_DIRS[game] / "game.json"
        chain.append(game)
        game = load(path).get("base") if path.exists() else None
    return chain


def resolve(games):
    known = manifests()
    order, visiting = [], []

    def visit(name, wanted_by):
        if name in order:
            return
        if name in visiting:
            fail("dependency cycle: " + " -> ".join(visiting + [name]))
        if name not in known:
            fail(f"{wanted_by} needs package {name}, which is not in plugins/")
        visiting.append(name)
        for dependency in known[name]["depends"]:
            visit(dependency, f"package {name}")
        visiting.pop()
        order.append(name)

    modules = []
    for game in games:
        for member in reversed(game_chain(game)):
            path = GAME_DIRS[member] / "game.json"
            for name in (load(path).get("packages", []) if path.exists() else []):
                visit(name, f"game {member}")
            if member not in modules and has_game_sources(GAME_DIRS[member]):
                modules.append(member)
    packages = [known[name] for name in order]
    hosts = [p["host"] for p in packages if p["host"]]
    if len(hosts) > 1:
        fail(f"conflicting application hosts: {', '.join(hosts)}")
    return packages, modules


def main(argv):
    if argv == ["games"]:
        for game, directory in GAME_DIRS.items():
            print(f"{game}={directory.relative_to(ROOT)}")
    elif len(argv) == 2 and argv[0] == "game-id":
        ids = {directory.name: game for game, directory in GAME_DIRS.items()}
        if argv[1] not in ids:
            fail(f"unknown game folder: {argv[1]}")
        print(ids[argv[1]])
    elif len(argv) == 2 and argv[0] == "chain":
        print(" ".join(game_chain(argv[1])))
    elif len(argv) >= 2 and argv[0] == "folders":
        print(" ".join(p["folder"] for p in resolve(argv[1:])[0]))
    elif len(argv) >= 2 and argv[0] == "modules":
        print(" ".join(name for name in resolve(argv[1:])[1] if (GAME_DIRS[name] / "game").is_dir()))
    elif len(argv) >= 3 and argv[0] == "register":
        packages, modules = resolve(argv[2:])
        host = next((p["host"] for p in packages if p["host"]), None)
        entries = [p["register"] for p in packages if p["register"]] + [f"{name}Register" for name in modules]
        lines = ["// Generated by tools/packages.py. Do not edit.", '#import "Shared.h"', '#import "App.h"', "",
                 "Class EngineHostClass(void) {"]
        if host:
            lines += ["    if ([EngineRegistry.shared localGameMode:FSGame()]) return LocalHost.class;"]
        lines += [f"    return {host or 'LocalHost'}.class;", "}", ""]
        lines += [f"void {name}(EngineRegistry *registry);" for name in entries]
        lines += ["", "void EngineRegisterPackages(EngineRegistry *registry) {"]
        lines += [f"    {name}(registry);" for name in entries]
        lines += ["}", ""]
        text = "\n".join(lines)
        out = Path(argv[1])
        if not out.exists() or out.read_text() != text:
            out.parent.mkdir(parents=True, exist_ok=True)
            out.write_text(text)
    else:
        fail(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
