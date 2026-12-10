"""Validate a release tag using trusted main-branch code before publishing."""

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


def _git(repository: str | Path, *arguments: str) -> str:
    result = subprocess.run(
        ["git", *arguments], cwd=repository, check=False,
        capture_output=True, text=True,
    )
    if result.returncode != 0:
        raise RuntimeError(result.stderr.strip() or f"git {' '.join(arguments)} failed")
    return result.stdout.strip()


def validate_release_ref(
    *, tag: str, commit: str, pubspec_text: str,
    main_ref: str, repository: str | Path = ".",
) -> None:
    if not _TAG_PATTERN.fullmatch(tag):
        raise ValueError("Release tag must use the vX.Y.Z format.")
    match = _VERSION_PATTERN.search(pubspec_text)
    if match is None:
        raise ValueError("pubspec.yaml must contain version: x.y.z+build.")
    version = match.group(1)
    if tag != f"v{version}":
        raise ValueError(f"Release tag {tag} does not match pubspec version v{version}.")
    result = subprocess.run(
        ["git", "merge-base", "--is-ancestor", commit, main_ref],
        cwd=repository, check=False, stdout=subprocess.DEVNULL,
        stderr=subprocess.PIPE, text=True,
    )
    if result.returncode == 1:
        raise ValueError("Release commit is not merged into main; publishing is blocked.")
    if result.returncode != 0:
        detail = result.stderr.strip() or "git merge-base failed"
        raise RuntimeError(f"Could not verify release ancestry: {detail}")


def main() -> int:
    if os.environ.get("GITHUB_REF") != "refs/heads/main":
        raise SystemExit("Release publishing must be dispatched from the main branch.")
    tag = os.environ.get("RELEASE_TAG", "")
    if not tag or not _TAG_PATTERN.fullmatch(tag):
        raise SystemExit("RELEASE_TAG must use the vX.Y.Z format.")
    try:
        _git(".", "fetch", "origin", "main", "--no-tags")
        _git(".", "fetch", "origin", f"refs/tags/{tag}:refs/tags/{tag}", "--no-tags")
        commit = _git(".", "rev-parse", f"refs/tags/{tag}^{{commit}}")
        validate_release_ref(
            tag=tag, commit=commit,
            pubspec_text=Path("app/pubspec.yaml").read_text(encoding="utf-8"),
            main_ref="origin/main",
        )
    except (OSError, ValueError, RuntimeError) as error:
        raise SystemExit(f"Release validation failed: {error}") from error
    print(f"Trusted release ref validated: {tag} ({commit[:12]})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
