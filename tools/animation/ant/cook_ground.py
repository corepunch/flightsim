"""Cook a private compact ground-motion bank from a locally supplied NBA image."""
import argparse
import hashlib
import os
from pathlib import Path
import sys
import tempfile

from preview import NBA_GROUND, nba_stream

MAX_BYTES = 64 * 1024 * 1024


def cook(source, target):
    """Write one new bank without overwriting an existing file."""
    digest = hashlib.sha256()
    size = 0
    temp = None
    try:
        with tempfile.NamedTemporaryFile(dir=target.parent, prefix=".ground-motion-", delete=False) as out:
            temp = Path(out.name)
            for block in nba_stream(source, NBA_GROUND, foot_ik=True, facing_channel=True):
                size += len(block)
                if size > MAX_BYTES:
                    raise ValueError("ground-motion bank exceeds 64 MiB")
                digest.update(block)
                out.write(block)
        # A hard link only succeeds when target does not exist. Keep the
        # temporary and destination on the same filesystem for atomicity.
        os.link(temp, target)
    finally:
        if temp is not None:
            temp.unlink(missing_ok=True)
    return size, digest.hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="Local NBA Live 08 PS3 image")
    parser.add_argument("output", type=Path, help="New owner-local output file")
    args = parser.parse_args()
    size, digest = cook(args.source, args.output)
    print(f"{size} bytes  SHA256 {digest}")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError) as error:
        sys.exit(f"Could not cook ground motion: {error}")
