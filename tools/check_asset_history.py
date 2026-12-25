#!/usr/bin/env python3
"""Check newly introduced Git paths and blob sizes, including intermediate commits.

Run before pushing: python3 tools/check_asset_history.py --base origin/main --head HEAD
The check never rewrites history, downloads owner-local assets or modifies files.
"""
import argparse
import collections
import dataclasses
import fnmatch
import json
from pathlib import Path, PurePosixPath
import subprocess
import sys

POLICY_PATH = "tools/asset-history-policy.json"
LARGE_BLOB = 5 * 1024 * 1024
BATCH_WARNING = 25 * 1024 * 1024
# These are build/review caches, not source directories (tools/review is source).
TEMP_DIRS = {
    "build", "deriveddata", "generated_images", "review-output",
    "review-captures", "capture-output", "xcuserdata", "__pycache__",
    ".pytest_cache", ".mypy_cache", ".ruff_cache", ".tripo",
}
PRIVATE_PREFIXES = (
    "resources/ts_andromeda/",
    "references/ace-combat-4/",
    "references/ace-combat-5/",
    "references/cannon-spike-usa/",
    "references/cannon-spike-effects/",
)


class PolicyError(ValueError):
    pass


def git(repo, *args, data=None):
    return subprocess.check_output(
        ["git", "-C", str(repo), *args], input=data, stderr=subprocess.PIPE
    )


def forbidden_path(path):
    path = path.casefold()
    parts = PurePosixPath(path).parts
    name = parts[-1]
    if ("localcharacterpacks" in parts[:-1] or
            any(fnmatch.fnmatchcase(p, "harbor-roster-v[0-9]*") or
                fnmatch.fnmatchcase(p, "driftline-roster-v[0-9]*") for p in parts) or
            fnmatch.fnmatchcase(name, "model-*.plist") or
            fnmatch.fnmatchcase(name, "rig-*.plist") or
            name.endswith((".skb", ".ska")) or
            path.startswith(PRIVATE_PREFIXES)):
        return "owner-local or third-party reference packet; keep outside Git"
    if (TEMP_DIRS.intersection(parts[:-1]) or
            any(p.endswith((".xcarchive", ".app")) for p in parts[:-1]) or
            name.endswith((".blend1", ".xcuserstate", ".pyc")) or
            name == ".ds_store" or name.startswith(".smbdelete") or
            path.startswith(("tools/gui/releasereview/", ".asc/reports/")) or
            path == "website/kestrel-trailer.mp4"):
        return "temporary build/capture/IDE output; save as an external artifact"
    if name.endswith(".p8"):
        return "private signing key; keep outside Git"
    return None


def load_policy(raw):
    policy = json.loads(raw)
    if not isinstance(policy, dict) or set(policy) != {"schema", "largeBlobExceptions"} or policy["schema"] != 1:
        raise PolicyError("invalid asset-history policy schema")
    entries = policy["largeBlobExceptions"]
    if not isinstance(entries, list):
        raise PolicyError("largeBlobExceptions must be an array")
    result = {}
    for entry in entries:
        if not isinstance(entry, dict) or set(entry) != {"path", "maxBytes", "reason"}:
            raise PolicyError("invalid large-blob exception fields")
        path, limit, reason = entry["path"], entry["maxBytes"], entry["reason"]
        if (not isinstance(path, str) or not path or path == "." or path != str(PurePosixPath(path)) or
                path.startswith("/") or ".." in PurePosixPath(path).parts or
                any(c in path for c in "*?[]\\") or path in result or
                forbidden_path(path)):
            raise PolicyError(f"exception must name one permitted exact path: {path!r}")
        if type(limit) is not int or limit <= LARGE_BLOB or not isinstance(reason, str) or not reason.strip():
            raise PolicyError(f"exception requires a byte cap above 5 MiB and reason: {path}")
        result[path] = (limit, reason)
    return result


@dataclasses.dataclass(frozen=True)
class Change:
    commit: str
    path: str
    oid: str


def introduced_changes(repo, base, head):
    revisions = [head, "^" + base] if base else [head]
    commits = git(repo, "rev-list", "--reverse", "--topo-order", *revisions).decode().splitlines()
    shallow = Path(git(repo, "rev-parse", "--path-format=absolute", "--git-path", "shallow").decode().strip())
    if shallow.exists() and set(commits).intersection(shallow.read_text().splitlines()):
        raise PolicyError("history range crosses a shallow boundary; fetch/deepen before checking")
    changes = set()
    for commit in commits:
        # All new side commits are walked as well. A merge's own conflict
        # resolution is compared with its first parent, not silently omitted.
        parents = git(repo, "show", "-s", "--format=%P", commit).decode().split()
        args = ["diff-tree", "--no-commit-id", "--raw", "-z", "-r",
                "--no-renames", "--no-abbrev", "--no-ext-diff"]
        if parents:
            args += [parents[0], commit]
        else:
            args += ["--root", commit]
        fields = git(repo, *args).split(b"\0")
        if not fields or fields[-1] != b"" or len(fields) % 2 != 1:
            raise PolicyError(f"unexpected Git raw-diff format at {commit}")
        for meta, raw_path in zip(fields[0:-1:2], fields[1:-1:2]):
            _, new_mode, old, new, _ = meta.split()
            # Ignore deleted paths, mode-only edits and gitlinks (not blobs).
            if new_mode in (b"000000", b"160000") or new == old:
                continue
            path = raw_path.decode("utf-8", "surrogateescape")
            changes.add(Change(commit, path, new.decode("ascii")))
    return commits, sorted(changes, key=lambda c: (c.path, c.oid, c.commit))


def blob_sizes(repo, oids):
    if not oids:
        return {}
    # Partial-clone promisor remotes fetch only requested changed blobs.
    raw = git(repo, "cat-file", "--batch-check=%(objectname) %(objecttype) %(objectsize)",
              data=("\n".join(sorted(oids)) + "\n").encode())
    result = {}
    for line in raw.decode("ascii").splitlines():
        words = line.split()
        if len(words) != 3 or words[1] != "blob":
            raise PolicyError(f"missing/non-blob changed object: {line}")
        result[words[0]] = int(words[2])
    if result.keys() != set(oids):
        raise PolicyError("not all changed Git blob sizes could be read")
    return result


def private_manifest(repo, path, oid, size):
    # The published basemesh-pack.json is a small pin, not a local library.
    if PurePosixPath(path).name.casefold() != "manifest.json" or size > LARGE_BLOB:
        return False
    try:
        doc = json.loads(git(repo, "cat-file", "blob", oid))
    except (UnicodeDecodeError, json.JSONDecodeError):
        return False
    return (isinstance(doc, dict) and doc.get("privateLocalOnly") is True
            and isinstance(doc.get("profiles"), dict) and isinstance(doc.get("rigs"), dict))


def check(repo, base, head, exceptions):
    commits, changes = introduced_changes(repo, base, head)
    if git(repo, "show", "-s", "--format=%T", base) == git(repo, "show", "-s", "--format=%T", head):
        # A controlled history-only rewrite preserves the exact current tree.
        # Evaluate only genuinely new path/blob pairs; a rehashed old commit
        # is not new asset content. This cannot hide a transient added blob:
        # it must already have existed at the same path in baseline history.
        # The complete older ancestry is required (never waive a shallow gap).
        ancestor = subprocess.run(
            ["git", "-C", str(repo), "merge-base", "--is-ancestor", base, head],
            stdout=subprocess.DEVNULL, stderr=subprocess.PIPE,
        )
        if ancestor.returncode == 1:
            _, old_changes = introduced_changes(repo, None, base)
            previous = {(c.path, c.oid) for c in old_changes}
            changes = [c for c in changes if (c.path, c.oid) not in previous]
        elif ancestor.returncode:
            raise PolicyError("cannot determine baseline commit ancestry")
    # Dedupe content for the aggregate and path/content pairs for findings.
    # A forbidden path is rejected even if its small bytes appeared under a
    # different legal path. Unchanged baseline assets are grandfathered.
    pairs = collections.defaultdict(list)
    for change in changes:
        pairs[(change.path, change.oid)].append(change.commit)
    sizes = blob_sizes(repo, {oid for _, oid in pairs})
    failures = []
    accepted = []
    for (path, oid), sources in sorted(pairs.items()):
        size = sizes[oid]
        reason = forbidden_path(path)
        if not reason and private_manifest(repo, path, oid, size):
            reason = "owner-local complete pack manifest; publish only its approved pin"
        if not reason and size > LARGE_BLOB:
            limit = exceptions.get(path)
            if not limit:
                reason = "new blob exceeds 5 MiB; use an external asset or explicit reviewed byte-capped path exception"
            elif size > limit[0]:
                reason = f"new blob exceeds approved {limit[0]}-byte cap"
            else:
                accepted.append((path, size, limit[0]))
        if reason:
            failures.append((path, oid, size, sources[0], reason))
    return commits, sizes, failures, accepted


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, default=Path("."))
    parser.add_argument("--base", required=True, help="known baseline commit (e.g. origin/main or push.before)")
    parser.add_argument("--head", default="HEAD")
    parser.add_argument("--policy", type=Path, help="explicit policy file for local/synthetic tests")
    args = parser.parse_args()
    try:
        base = git(args.repo, "rev-parse", "--verify", args.base + "^{commit}").decode().strip()
        head = git(args.repo, "rev-parse", "--verify", args.head + "^{commit}").decode().strip()
        raw_policy = args.policy.read_bytes() if args.policy else git(
            args.repo, "show", f"{head}:{POLICY_PATH}")
        exceptions = load_policy(raw_policy)
        commits, sizes, failures, accepted = check(args.repo, base, head, exceptions)
    except (PolicyError, OSError, subprocess.CalledProcessError, ValueError) as exc:
        print(f"asset history check could not complete: {exc}", file=sys.stderr)
        return 2
    total = sum(sizes.values())
    print(f"Checked {len(commits)} introduced commits / {len(sizes)} unique changed blobs: "
          f"{total:,} raw bytes (not clone size).")
    for path, size, limit in accepted:
        print(f"Allowed large production asset: {path!r} ({size:,}/{limit:,} bytes)")
    if total > BATCH_WARNING:
        print(f"WARNING: changed content exceeds 25 MiB ({total:,} bytes); review the asset batch "
              "and prefer compact cooked assets/externally archived originals.")
    for path, oid, size, commit, reason in failures:
        print(f"REJECT {path!r} blob {oid} ({size:,} bytes), commit {commit}: {reason}", file=sys.stderr)
    return int(bool(failures))


if __name__ == "__main__":
    sys.exit(main())
