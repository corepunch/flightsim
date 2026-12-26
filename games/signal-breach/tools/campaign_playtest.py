#!/usr/bin/env python3
"""Replay ten Signal Breach missions through extraction using the native tactics rules."""
import argparse
from html import escape
import json
from pathlib import Path
import subprocess
import tempfile

from pressure_playtest import GAME, ROOT, STYLES, compile_bot


def summarize(records, destinations):
    wins = [record["turn"] for record in records if record["success"]]
    losses = sum(record["lost"] for record in records)
    count = len(records)
    return dict(
        runs=count, success=len(wins), loss=losses, timeout=count-losses-len(wins),
        turns=round(sum(wins)/len(wins), 2) if wins else None,
        max_turns=max(wins, default=None),
        damage=round(sum(record["damage"] for record in records)/count, 2),
        casualties=sum(record["casualties"] for record in records),
        eliminated=sum(record["eliminated"] for record in records),
        opened=sum(record["opened"] for record in records),
        idle_turns=sum(record["idleTurns"] for record in records),
        checkpoints=[sum(len(record["checkpoints"]) > i for record in records)
                     for i in range(destinations)],
    )


def simulate(binary, request, name):
    runs = request["runs"]
    proc = subprocess.run([binary], input=json.dumps(request), text=True, stdout=subprocess.PIPE,
                          timeout=max(30, runs))
    if proc.returncode:
        raise ValueError(f"{name}: native playtest exited with code {proc.returncode}")
    records = [json.loads(line) for line in proc.stdout.splitlines()]
    if len(records) != runs:
        raise ValueError(f"{name}: expected {runs} runs, got {len(records)}")
    return records


def routes(binary, request, records, sections, warnings):
    """Count northbound crossings, then independently restrict the squad to each route."""
    grid = request["grid"]
    w, tiles = grid["width"], grid["tiles"]
    result = []
    for z, *lanes in sections:
        if not 0 <= z < grid["height"]-1:
            raise ValueError("Invalid crossing row")
        valid = {x for x in range(w) if tiles[z*w+x] in ".E" and tiles[(z+1)*w+x] in ".E"}
        used = [0]*len(records)
        section = dict(row=z, lanes=[])
        for name, left, right in lanes:
            span = set(range(left, right+1))
            if not (0 <= left <= right < w and valid & span):
                raise ValueError(f"{name}: missing or overlapping passage")
            valid -= span
            cells = {z*w+x for x in span}
            free = [not cells.isdisjoint(r["advances"]) for r in records]
            used = [n+did_cross for n, did_cross in zip(used, free)]
            probe = dict(row=z, left=left, right=right)
            forced = simulate(binary, dict(request, probe=probe), name)
            for record in forced:
                crossed = [i for i in record["advances"] if i//w == z]
                if not cells.issuperset(crossed) or (record["success"] and not crossed):
                    raise ValueError(f"{name}: restricted route violated")
            stats = summarize(forced, len(grid["destinations"]))
            if not stats["success"]:
                warnings.append(f"{name}: no extractions when restricted to this route")
            if sum(free)*10 <= len(records):
                warnings.append(f"{name}: crossed in at most 10% of free games")
            section["lanes"].append(dict(name=name, left=left, right=right, free=sum(free), forced=stats))
        if valid:
            raise ValueError(f"Unclassified passage on row {z} at {sorted(valid)}")
        section.update(reached=sum(n>0 for n in used), split=sum(n>1 for n in used))
        result.append(section)
    return result


def crossfire_cells(lines, width):
    """Count a target once per enemy phase if shots arrive at least 90 degrees apart."""
    rays = {}
    exposed = set()
    for turn, target, source in lines:
        dx = source % width - target % width
        dz = source // width - target // width
        key = turn, target
        prior = rays.setdefault(key, [])
        if key not in exposed and any(x*dx+z*dz <= 0 for x,z in prior):
            exposed.add(key)
            yield target
        prior.append((dx,dz))


def assess(binary, mission, number, runs, seed, limit, sections=()):
    grid = mission["tactics"]
    label = mission["location"]
    request = dict(grid=grid, campaign=True, runs=runs, seed=seed, limit=limit)
    records = simulate(binary, request, f"{number} {label}")
    destinations = len(grid["destinations"])
    stats = summarize(records, destinations)
    styles = {name: summarize(records[i::len(STYLES)], destinations)
              for i, name in enumerate(STYLES)}

    tiles = grid["tiles"]
    heat = {key: [0]*len(tiles) for key in ("visits", "attacks", "incoming", "protected", "crossfire")}
    for record in records:
        for index in crossfire_cells(record["fireLines"], grid["width"]):
            heat["crossfire"][index] += 1
        for index in set(record["steps"]):
            heat["visits"][index] += 1
        for key in ("attacks", "incoming", "protected"):
            for index in record[key]:
                heat[key][index] += 1
    walkable = [i for i, tile in enumerate(tiles) if tile in ".E"]
    underused = [i for i in walkable if heat["visits"][i]*10 <= runs]
    stats.update(spawn_contacts=records[0]["spawnContacts"],walkable=len(walkable), visited=sum(heat["visits"][i] > 0 for i in walkable),
                 underused=len(underused), cover_tiles=tiles.count("C"),
                 shots=sum(heat["attacks"]), incoming=sum(heat["incoming"]),
                 protected=sum(heat["protected"]), crossfire=sum(heat["crossfire"]))
    failures = [f"{name} never extracted" for name, result in styles.items() if not result["success"]]
    warnings = []
    if stats["spawn_contacts"]:
        warnings.append("Direct enemy sight at deployment")
    if stats["timeout"]:
        warnings.append(f'{stats["timeout"]} runs reached the {limit}-turn limit')
    if stats["cover_tiles"] and stats["incoming"] and not stats["protected"]:
        warnings.append("Low cover did not mitigate any landed shots")
    crossings = routes(binary, request, records, sections, warnings)
    return dict(number=number, label=label, grid=grid, seed=seed, limit=limit, crossings=crossings,
                stats=stats, styles=styles, heat=heat, underused=underused,
                failures=failures, warnings=warnings)


def heatmap(board, key, title):
    grid, stats = board["grid"], board["stats"]
    width, height = grid["width"], grid["height"]
    values = board["heat"][key]
    ceiling = stats["runs"] if key == "visits" else max(1, max(values))
    goals = {z*width+x: str(i+1) for i, (x, z, _) in enumerate(grid["destinations"])}
    starts = {z*width+x: ("●" if enemy else "○") for x, z, _, enemy in grid["units"]}
    underused = set(board["underused"])
    cells = []
    for i, tile in enumerate(grid["tiles"]):
        if tile not in ".E#C":
            continue
        x, z = i % width, i // width
        fill = {"C": "#765e42", "#": "#4c5664"}.get(tile, "#24303b")
        if values[i]:
            fill = f"hsl({205-168*values[i]/ceiling:.1f} 84% 55%)"
        marker = goals.get(i, starts.get(i, ""))
        attrs = ' stroke="#8ab0c6" stroke-dasharray=".1 .08" stroke-width=".06"' if (
            i in underused and key == "visits") else ""
        cells.append(f'<rect x="{x+.04}" y="{z+.04}" width=".92" height=".92" rx=".06" '
                     f'fill="{fill}"{attrs}><title>Cell {x}, {z} · {key} {values[i]}</title></rect>')
        if marker:
            cells.append(f'<text x="{x+.5}" y="{z+.71}">{marker}</text>')
    if key == "visits":
        for section in board.get("crossings", []):
            z = section["row"] + 1
            for lane in section["lanes"]:
                cells.append(f'<line x1="{lane["left"]+.12}" y1="{z}" x2="{lane["right"]+.88}" '
                             f'y2="{z}" stroke="#a9ffe1" stroke-width=".12" stroke-dasharray=".22 .12">'
                             f'<title>{escape(lane["name"])} · {lane["free"]} free crossings</title></line>')
    for x, z, nx, nz in grid.get("doorEdges", []):
        cx, cz = (x+nx+1)/2, (z+nz+1)/2
        dx, dz = (z-nz)*.46, (nx-x)*.46
        cells.append(f'<line x1="{cx-dx}" y1="{cz-dz}" x2="{cx+dx}" y2="{cz+dz}" '
                     'stroke="#eaa95b" stroke-width=".13"><title>Door</title></line>')
    return (f'<figure><figcaption>{title} · scale 0–{ceiling}</figcaption>'
            f'<svg role="img" aria-label="{title}" viewBox="0 0 {width} {height}">'
            + "".join(cells) + "</svg></figure>")


def route_table(board):
    if not board.get("crossings"):
        return ""
    body = []
    runs = board["stats"]["runs"]
    for section in board["crossings"]:
        body.append(f'<tr><th colspan="5">Row {section["row"]} · {section["reached"]} squads crossed · '
                    f'{section["split"]} used multiple routes</th></tr>')
        for lane in section["lanes"]:
            s = lane["forced"]
            body.append(f'<tr><td>{escape(lane["name"])}</td><td>{lane["free"]}/{runs}</td>'
                        f'<td>{s["success"]}/{runs}</td><td>{s["turns"] or "–"}</td>'
                        f'<td>{s["damage"]}</td></tr>')
    return ('<div class="scroll"><table><thead><tr><th>Passage</th><th>Free use</th>'
            '<th>Forced wins</th><th>Win turns</th><th>HP lost</th></tr></thead><tbody>'
            + "".join(body) + '</tbody></table></div>')


def difficulty_curve(boards):
    """Compare extraction rates in campaign order, excluding forced routes."""
    if len(boards) < 2:
        return ""
    def rate(stats):
        return stats["success"] / stats["runs"]

    previous = None
    rows = []
    for b in boards:
        win = rate(b["stats"])
        change = "–"
        if previous is not None:
            change = f'{100*(win-previous):+.1f} pp'
            if win > previous:
                change = f'<strong class="rise">{change}</strong>'
        previous = win
        styles = "".join(f'<td>{rate(b["styles"][name]):.1%}</td>' for name in STYLES)
        rows.append(f'<tr><td><a href="#mission-{b["number"]}">{b["number"]} {escape(b["label"])}</a></td>'
                    f'<td><meter value="{win}" aria-label="Win rate"></meter> {win:.1%}</td>'
                    f'<td>{change}</td>{styles}</tr>')
    headings = "".join(f'<th>{name.title()}</th>' for name in STYLES)
    return ('<h2>Campaign difficulty</h2><p>Free battles only. Lower win rates suggest harder missions. '
            'Amber marks a rise from the preceding mission in percentage points. Small changes can reflect '
            'sampling variation.</p><div class="scroll"><table class="comparison"><thead><tr>'
            f'<th>Mission</th><th>Wins</th><th>Change</th>{headings}</tr></thead><tbody>'
            + "".join(rows) + '</tbody></table></div>')


def compare(boards, baseline):
    by_name = {b["label"]: b for b in baseline}
    rows = []
    for board in boards:
        old = by_name.get(board["label"])
        if not old or (old["seed"], old["limit"], old["stats"]["runs"]) != (
                board["seed"], board["limit"], board["stats"]["runs"]):
            raise ValueError(f"{board['label']}: comparison requires matching seed, limit and runs")
        def pair(fn):
            return " → ".join(str(fn(item["stats"])) for item in (old, board))
        active = pair(lambda s: f'{s["walkable"]-s["underused"]}/{s["walkable"]} ({1-s["underused"]/s["walkable"]:.0%})')
        rows.append(f'<tr><td><a href="#mission-{board["number"]}">{escape(board["label"])}</a></td>'
                    f'<td>{active}</td><td>{pair(lambda s: s["success"])}</td>'
                    f'<td>{pair(lambda s: s["casualties"])}</td><td>{pair(lambda s: s["protected"])}</td></tr>')
    return ('<h2>Before → after</h2><p>Active cells were visited in more than 10% of free games. '
            'Compare counts as well as percentages when floor area changes.</p>'
            '<div class="scroll"><table class="comparison"><thead><tr><th>Mission</th><th>Active / floor</th>'
            '<th>Wins</th><th>Casualties</th><th>Protected hits</th></tr></thead><tbody>'
            + "".join(rows) + '</tbody></table></div>')


def publish(out, boards, baseline=None):
    comparison = compare(boards, baseline) if baseline is not None else ""
    prior = {b["label"]: b for b in baseline or []}
    out.mkdir(parents=True, exist_ok=True)
    (out/"report.json").write_text(json.dumps(boards, ensure_ascii=False, separators=(",", ":")),
                                 encoding="utf-8")
    sections = []
    guide = ""
    if any(b.get("crossings") for b in boards):
        guide = ("<p>Mint lines mark the measured passages. Free use counts runs with a northbound "
                 "crossing by any marine. One squad can use several lanes. Forced wins, mean winning "
                 "turns and mean squad HP lost come from separate trials with one allowed passage "
                 "at that row. Enemies stay unrestricted. Only free games contribute to heatmaps.</p>")
    for board in boards:
        s = board["stats"]
        turns = f'{s["turns"]} turns per extraction' if s["turns"] is not None else "No extractions"
        styles = " · ".join(f'{name} {result["success"]}/{result["runs"]}'
                            for name, result in board["styles"].items())
        alerts = "".join(f"<li>{escape(item)}</li>" for item in board["failures"]+board["warnings"])
        maps = "".join(heatmap(board, key, title) for key, title in (
            ("visits", "Squad visits"), ("attacks", "Squad shots"),
            ("incoming", "Incoming shots"), ("protected", "Hits mitigated by cover"),
            ("crossfire", "Crossfire exposures"),
        ))
        before = prior.get(board["label"])
        if before and before["grid"] != board["grid"]:
            maps = heatmap(before, "visits", "Before · visits") + maps
        sections.append(f'<section id="mission-{board["number"]}">'
                        f'<h2>{board["number"]} · {escape(board["label"])}</h2>'
                        f'<p>{s["success"]}/{s["runs"]} extracted · {s["loss"]} corporal losses · '
                        f'{s["timeout"]} timeouts · {turns} · {s["damage"]} mean squad HP lost</p>'
                        f'<p>Active cells {s["walkable"]-s["underused"]}/{s["walkable"]} '
                        f'({1-s["underused"]/s["walkable"]:.0%}) · never visited {s["walkable"]-s["visited"]} · '
                        f'{s["casualties"]} casualties across {s["runs"]} games</p>'
                        f'<p>{styles} · destinations {" → ".join(map(str, s["checkpoints"]))} · '
                        f'{s["underused"]}/{s["walkable"]} underused cells · '
                        f'{s["protected"]}/{s["incoming"]} incoming shots mitigated</p>'
                        f'{f"<ul>{alerts}</ul>" if alerts else ""}{route_table(board)}<div class="maps">{maps}</div></section>')
    nav = " ".join(f'<a href="#mission-{board["number"]}">{board["number"]}</a>' for board in boards)
    (out/"report.html").write_text(f"""<!doctype html>
<html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Signal Breach Campaign Playtest</title>
<style>
* {{ box-sizing: border-box }}
body {{ margin: 0 auto; max-width: 84rem; padding: 1.5rem; color: #e6edf2; background: #10161d;
       font: 1rem/1.5 system-ui, sans-serif }}
a {{ color: #8bd1ff; padding: .35rem }}
section {{ border-top: 1px solid #46515c; margin-top: 2rem }}
.maps {{ display: grid; grid-template-columns: repeat(auto-fit,minmax(14rem,1fr)); gap: 1rem }}
.scroll {{ overflow-x: auto }}
table {{ border-collapse: collapse; width: min(100%, 54rem); margin: .5rem 0 1.25rem }}
th, td {{ text-align: right; padding: .38rem .8rem; border-bottom: 1px solid #324552 }}
table.comparison {{ width: 100%; white-space: nowrap }}
.rise {{ color: #ffcb70 }}
meter {{ width: 8rem; vertical-align: middle }}
th:first-child, td:first-child {{ text-align: left }}
tbody th {{ color: #a9ffe1; background: #192833 }}
figure {{ margin: 0; padding: .75rem; background: #18212b; border-radius: .4rem }}
figcaption {{ margin-bottom: .5rem; color: #bdc9d4 }}
svg {{ display: block; width: 100%; max-height: 23rem; background: #10161d }}
svg text {{ fill: #fff; font: bold .65px system-ui; text-anchor: middle; pointer-events: none }}
</style>
<h1>Signal Breach Campaign Playtest</h1>
<p>Crossfire counts one target per enemy turn when shots arrive at least 90° apart.</p>
<p>Heatmaps show squad visits per run and combat events per cell. Dashed cells were visited in at
most 10% of runs. Numbered cells are ordered destinations. ○ squad · ● enemies · brown low cover ·
gray walls · amber doors.</p>
<p>Seed {boards[0]["seed"]} · {boards[0]["stats"]["runs"]} games per scenario · {boards[0]["limit"]} turns maximum</p>
{difficulty_curve(boards)}
{guide}
{comparison}
<nav aria-label="Missions">{nav}</nav>
{"".join(sections)}
</html>
""", encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=GAME/"environment/campaign")
    parser.add_argument("--out", type=Path, default=ROOT/"build/SignalBreach/CampaignChecks")
    parser.add_argument("--runs", type=int, default=60, help="replays per mission, rotating three policies")
    parser.add_argument("--seed", type=int, default=1729)
    parser.add_argument("--limit", type=int, default=28, help="turn limit per run")
    parser.add_argument("--probe-routes", action="store_true", help="also play each designated passage in isolation")
    parser.add_argument("--baseline", type=Path, help="compare against a previous report.json using the same seeds")
    args = parser.parse_args()
    baseline = json.loads(args.baseline.read_text()) if args.baseline else None
    passages = json.loads(Path(__file__).with_name("campaign_routes.json").read_text()) if args.probe_routes else {}
    if not (3 <= args.runs <= 10000 and 1 <= args.limit <= 100 and 0 <= args.seed < 2**32):
        parser.error("Expected 3..10000 runs, 1..100 turns and an unsigned 32-bit seed")
    boards = []
    with tempfile.TemporaryDirectory() as work:
        binary = Path(work)/"play"
        compile_bot(binary)
        for i in range(1, 11):
            number = f"{i:02}"
            path = args.root/(number+".json")
            try:
                mission = json.loads(path.read_text(encoding="utf-8"))
                sections = passages[mission["location"]] if args.probe_routes else ()
                board = assess(binary, mission, number, args.runs, args.seed, args.limit, sections)
            except (OSError, KeyError, ValueError, subprocess.TimeoutExpired) as error:
                parser.exit(2, f"{path}: {error}\n")
            boards.append(board)
            s = board["stats"]
            print(f'{number} {board["label"]} · {s["success"]}/{s["runs"]} extracted · '
                  f'{s["loss"]} losses · {s["timeout"]} timeouts · '
                  f'{s["turns"] if s["turns"] is not None else "–"} mean winning turns · '
                  f'{s["underused"]}/{s["walkable"]} underused · {s["protected"]} cover hits',
                  flush=True)
            for alert in board["failures"]+board["warnings"]:
                print(f"   {alert}", flush=True)
    publish(args.out, boards, baseline)
    print(args.out/"report.html")
    return int(any(board["failures"] for board in boards))


if __name__ == "__main__":
    raise SystemExit(main())
