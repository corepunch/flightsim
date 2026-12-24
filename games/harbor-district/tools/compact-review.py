#!/usr/bin/env python3
"""Validate native review PNGs and retain only explicitly requested JPEGs.

This only packages existing captures; it never creates, resizes, or renders
the evidence itself. The workflow retains its own native capture/test commands
and opt-in gates. Output must be a fresh directory, so an unsuccessful or
repeated pack cannot accidentally upload old or partial screenshots.
"""
from argparse import ArgumentParser
from dataclasses import dataclass
from decimal import Decimal, InvalidOperation
from pathlib import Path
from tempfile import TemporaryDirectory
import re
import sys

from PIL import Image, ImageStat


@dataclass(frozen=True)
class Group:
    directory: Path
    count: int
    suffix: str = ""
    labels: frozenset[str] | None = None

    @classmethod
    def parse(cls, args):
        if len(args) not in (2, 3):
            raise ValueError("--group requires DIRECTORY COUNT|LABEL,LABEL [SUFFIX]")
        directory, expected = args[:2]
        suffix = args[2] if len(args) == 3 else ""
        if suffix and not re.fullmatch(r"[a-zA-Z0-9_-]+", suffix):
            raise ValueError(f"invalid group suffix: {suffix!r}")
        if expected.isdecimal():
            count = int(expected)
            labels = None
        else:
            names = expected.split(",")
            if len(set(names)) != len(names) or not all(
                re.fullmatch(r"[a-zA-Z0-9_-]+", name) for name in names
            ):
                raise ValueError(f"invalid or duplicate group labels: {expected!r}")
            labels = frozenset(names)
            count = len(labels)
        if count <= 0:
            raise ValueError("group count must be positive")
        return cls(Path(directory), count, suffix, labels)


def compact(output: Path, size: tuple[int, int], byte_budget: int, groups: list[Group]):
    """Return (JPEG count, total bytes). The budget is a strict upper bound."""
    if len(size) != 2 or min(size) <= 0 or byte_budget <= 0 or not groups:
        raise ValueError("require a positive image size, byte budget and at least one group")
    if output.is_symlink() or (output.exists() and (not output.is_dir() or any(output.iterdir()))):
        raise ValueError(f"evidence output is not an empty directory: {output}")

    captures = {}
    names = set()
    for group in groups:
        paths = sorted(group.directory.glob("*.png"))
        if len(paths) != group.count:
            raise ValueError(f"{group.directory}: expected {group.count} PNGs, found {len(paths)}")
        if group.labels is not None and {p.stem for p in paths} != group.labels:
            raise ValueError(
                f"{group.directory}: expected labels {sorted(group.labels)}, "
                f"found {sorted(p.stem for p in paths)}"
            )
        suffix = "-" + group.suffix if group.suffix else ""
        for path in paths:
            name = path.stem + suffix + ".jpg"
            # Fail on case collisions on either case-sensitive or default
            # case-insensitive macOS filesystems.
            if name.casefold() in names:
                raise ValueError(f"duplicate output label: {name}")
            names.add(name.casefold())
            captures[name] = path

    # Stage all validated JPEGs before touching the destination. Never reduce
    # quality or dimensions to force a failing capture under its byte budget.
    output.parent.mkdir(parents=True, exist_ok=True)
    total = 0
    with TemporaryDirectory(prefix=".compact-review-", dir=output.parent) as temp:
        staging = Path(temp) / "jpgs"
        staging.mkdir()
        for name, path in captures.items():
            with Image.open(path) as source:
                if source.format != "PNG":
                    raise ValueError(f"{path}: expected a PNG capture, found {source.format}")
                if source.size != size:
                    raise ValueError(f"{path}: expected dimensions {size}, found {source.size}")
                im = source.convert("RGB")
                spread = max(ImageStat.Stat(im).stddev)
                if spread <= 10:
                    raise ValueError(f"{path}: insufficient image variation (stddev {spread:.2f} <= 10)")
                dst = staging / name
                im.save(dst, quality=83, optimize=True)
                total += dst.stat().st_size
        if total >= byte_budget:
            raise ValueError(f"JPEG budget exceeded: {total} bytes must be < {byte_budget}")
        # Move the completed directory as a unit (same filesystem). If
        # anything unexpected appeared since the initial empty check,
        # rmdir fails rather than overwriting or publishing partial files.
        if output.exists():
            output.rmdir()
        staging.rename(output)
    return len(captures), total


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("--output", required=True, type=Path, help="empty/fresh evidence directory")
    parser.add_argument("--size", required=True, nargs=2, type=int, metavar=("WIDTH", "HEIGHT"))
    parser.add_argument("--max-mib", required=True, help="strict JPEG total limit in MiB")
    parser.add_argument(
        "--group", required=True, action="append", nargs="+",
        metavar="ARG", help="DIRECTORY COUNT|LABEL,LABEL [SUFFIX]; repeat for paired captures"
    )
    args = parser.parse_args()
    try:
        # Decimal preserves the literal MiB budget (including 1.5 MiB).
        budget = Decimal(args.max_mib) * 1024 * 1024
        if not budget.is_finite() or budget <= 0 or budget != budget.to_integral_value():
            raise ValueError("byte budget must be positive and resolve to whole bytes")
        count, total = compact(
            args.output, tuple(args.size), int(budget), [Group.parse(group) for group in args.group]
        )
    except (ValueError, OSError, InvalidOperation, Image.DecompressionBombError) as error:
        parser.exit(1, f"compact-review: {error}\n")
    print(f"Verified {count} native review images, total {total} bytes")


if __name__ == "__main__":
    main()
