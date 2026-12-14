#!/usr/bin/env python3
"""Print the highest stable or prerelease upstream dsh-v tag from stdin."""

from __future__ import annotations

import re
import sys


TAG_PATTERN = re.compile(
    r"^dsh-v(?P<major>0|[1-9][0-9]*)\.(?P<minor>0|[1-9][0-9]*)\.(?P<patch>0|[1-9][0-9]*)"
    r"(?:-(?P<prerelease>[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?$"
)


def precedence(tag: str) -> tuple[object, ...] | None:
    """Return a SemVer precedence key, or None for a non-release tag."""
    match = TAG_PATTERN.fullmatch(tag)
    if match is None:
        return None
    version = tuple(int(match.group(part)) for part in ("major", "minor", "patch"))
    prerelease = match.group("prerelease")
    if prerelease is None:
        return (version, 1, ())
    identifiers = tuple(
        (0, int(identifier)) if identifier.isdigit() else (1, identifier)
        for identifier in prerelease.split(".")
    )
    return (version, 0, identifiers)


def main() -> int:
    candidates = []
    for line in sys.stdin:
        tag = line.strip()
        if not tag:
            continue
        key = precedence(tag)
        if key is not None:
            candidates.append((key, tag))
    if not candidates:
        print("latest-upstream-tag: no valid dsh-v SemVer tags were found", file=sys.stderr)
        return 1
    print(max(candidates)[1])
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
