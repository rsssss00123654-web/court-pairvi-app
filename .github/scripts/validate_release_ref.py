"""Validate a release tag before any Android signing secrets are exposed."""

from __future__ import annotations

import os
import re
import subprocess
from pathlib import Path


_VERSION_PATTERN = re.compile(
    r"^version:\s*([0-9]+(?:\.[0-9]+){1,3})\+([0-9]+)\s*$",
    re.MULTILINE,
)
_TAG_PATTERN = re.compile(r"v[0-9]+(?:\.[0-9]+){1,2}$")


def validate_release_ref(
    *,
    tag: str,
    commit: str,
    pubspec_text: str,
    main_ref: str,
    repository: str | Path = ".",
) -> None:
    if not _TAG_PATTERN.fullmatch(tag):
        raise ValueError("Release tag must use the vX.Y.Z format.")

    match = _VERSION_PATTERN.search(pubspec_text)
    if match is None:
        raise ValueError("pubspec.yaml must contain version: x.y.z+build.")

    version = match.group(1)
    if tag != f"v{version}":
        raise ValueError(
            f"Release tag {tag} does not match pubspec version v{version}."
        )

    result = subprocess.run(
        ["git", "merge-base", "--is-ancestor", commit, main_ref],
        cwd=repository,
        check=False,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.PIPE,
        text=True,
    )
    if result.returncode == 1:
        raise ValueError("Release commit is not merged into main; signing is blocked.")
    if result.returncode != 0:
        detail = result.stderr.strip() or "git merge-base failed"
        raise RuntimeError(f"Could not verify release ancestry: {detail}")


def main() -> int:
    tag = os.environ.get("GITHUB_REF_NAME", "")
    commit = os.environ.get("GITHUB_SHA", "")
    if not tag or not commit:
        raise SystemExit("GITHUB_REF_NAME and GITHUB_SHA are required.")

    try:
        validate_release_ref(
            tag=tag,
            commit=commit,
            pubspec_text=Path("app/pubspec.yaml").read_text(encoding="utf-8"),
            main_ref="origin/main",
        )
    except (OSError, ValueError, RuntimeError) as error:
        raise SystemExit(f"Release validation failed: {error}") from error

    print(f"Trusted release ref validated: {tag} ({commit[:12]})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
