#!/usr/bin/env python3
"""Show the largest folders in a directory (defaults to the current directory)."""

import argparse
import os
import sys


def human(size: float) -> str:
    for unit in ("B", "KB", "MB", "GB", "TB"):
        if size < 1024 or unit == "TB":
            return f"{size:.0f} {unit}" if unit == "B" else f"{size:.1f} {unit}"
        size /= 1024


def is_link(entry: os.DirEntry) -> bool:
    """True for symlinks and Windows junctions (both can loop or double-count)."""
    try:
        if entry.is_symlink():
            return True
        is_junction = getattr(entry, "is_junction", None)  # Python 3.12+
        return bool(is_junction and is_junction())
    except OSError:
        return False


def folder_sizes(root: str, max_depth: int, progress: bool = False):
    """Return ({relative_dir: total_bytes}, error_count).

    Keys are directories up to max_depth levels below root; "" is the root total.
    Uses os.scandir, which gets file sizes from the directory listing itself
    (no extra stat call per file on Windows), and skips symlinks/junctions.
    """
    sizes = {"": 0}
    errors = 0
    scanned = 0
    root = os.path.abspath(root)
    # Stack of (path, tuple of path parts relative to root)
    stack = [(root, ())]

    while stack:
        path, parts = stack.pop()
        direct = 0
        try:
            with os.scandir(path) as it:
                for entry in it:
                    try:
                        if is_link(entry):
                            continue
                        if entry.is_dir(follow_symlinks=False):
                            child = parts + (entry.name,)
                            if len(child) <= max_depth:
                                sizes.setdefault(os.sep.join(child), 0)
                            stack.append((entry.path, child))
                        elif entry.is_file(follow_symlinks=False):
                            direct += entry.stat(follow_symlinks=False).st_size
                    except OSError:
                        errors += 1
        except OSError:
            errors += 1

        sizes[""] += direct
        for depth in range(1, min(len(parts), max_depth) + 1):
            key = os.sep.join(parts[:depth])
            sizes[key] = sizes.get(key, 0) + direct

        scanned += 1
        if progress and scanned % 500 == 0:
            msg = f"Scanning... {scanned} folders, {human(sizes['']) } so far"
            print(msg.ljust(79), end="\r", file=sys.stderr, flush=True)

    if progress:
        print(" " * 79, end="\r", file=sys.stderr, flush=True)
    return sizes, errors

def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("directory", nargs="?", default=".",
                    help="directory to scan (default: current directory)")
    ap.add_argument("-n", "--top", type=int, default=10,
                    help="number of folders to show (default: 10)")
    ap.add_argument("-d", "--depth", type=int, default=1,
                    help="how many folder levels below the directory to list (default: 1)")
    args = ap.parse_args()

    root = args.directory
    if not os.path.isdir(root):
        print(f"error: not a directory: {root}", file=sys.stderr)
        return 1

    sizes, errors = folder_sizes(root, max(1, args.depth), progress=sys.stderr.isatty())
    total = sizes.pop("", 0)
    ranked = sorted(sizes.items(), key=lambda kv: kv[1], reverse=True)[: args.top]

    print(f"Scanned: {os.path.abspath(root)}")
    print(f"Total size: {human(total)}\n")
    if not ranked:
        print("No subfolders found.")
    else:
        width = max(len(rel) for rel, _ in ranked)
        for rel, size in ranked:
            pct = (size / total * 100) if total else 0
            print(f"{human(size):>10}  {pct:5.1f}%  {rel:<{width}}")
    if errors:
        print(f"\n({errors} item(s) skipped due to errors, e.g. permission denied)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
