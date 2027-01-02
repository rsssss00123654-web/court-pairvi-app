"""Regression tests for the main-only release publishing gate."""

from __future__ import annotations

import subprocess
import tempfile
import unittest
from pathlib import Path

from validate_release_ref import validate_release_ref


PUBSPEC = "name: sample\nversion: 2.2.0+4\n"
WORKFLOW = Path(".github/workflows/main.yml").read_text(encoding="utf-8")


def git(repository: Path, *arguments: str) -> str:
    result = subprocess.run(
        ["git", *arguments], cwd=repository, check=True,
        capture_output=True, text=True,
    )
    return result.stdout.strip()


class ReleaseSigningGuardTests(unittest.TestCase):
    def test_superseded_builds_can_be_cancelled_without_bypassing_release_gate(self) -> None:
        build = WORKFLOW.split("  build:\n", 1)[1].split("    runs-on:", 1)[0]
        self.assertIn("!cancelled()", build)
        self.assertIn("needs.validate_release.result == 'success'", build)
        self.assertIn("needs.validate_release.result == 'skipped'", build)
        self.assertNotIn("always()", build)

    def setUp(self) -> None:
        self.temporary = tempfile.TemporaryDirectory()
        self.repository = Path(self.temporary.name)
        git(self.repository, "init", "-b", "main")
        git(self.repository, "config", "user.email", "ci@example.invalid")
        git(self.repository, "config", "user.name", "CI Test")
        (self.repository / "source.txt").write_text("trusted\n", encoding="utf-8")
        git(self.repository, "add", "source.txt")
        git(self.repository, "commit", "-m", "trusted main commit")
        self.trusted_commit = git(self.repository, "rev-parse", "HEAD")

    def tearDown(self) -> None:
        self.temporary.cleanup()

    def test_accepts_matching_tag_on_main_history(self) -> None:
        validate_release_ref(
            tag="v2.2.0", commit=self.trusted_commit, pubspec_text=PUBSPEC,
            main_ref="main", repository=self.repository,
        )

    def test_rejects_tag_that_does_not_match_app_version(self) -> None:
        with self.assertRaisesRegex(ValueError, "does not match"):
            validate_release_ref(
                tag="v9.9.9", commit=self.trusted_commit, pubspec_text=PUBSPEC,
                main_ref="main", repository=self.repository,
            )

    def test_rejects_unmerged_commit_even_when_version_matches(self) -> None:
        git(self.repository, "checkout", "--orphan", "untrusted")
        for path in self.repository.iterdir():
            if path.name != ".git" and path.is_file():
                path.unlink()
        (self.repository / "untrusted.txt").write_text("not merged\n", encoding="utf-8")
        git(self.repository, "add", "untrusted.txt")
        git(self.repository, "commit", "-m", "untrusted commit")
        untrusted = git(self.repository, "rev-parse", "HEAD")
        git(self.repository, "checkout", "main")
        with self.assertRaisesRegex(ValueError, "not merged"):
            validate_release_ref(
                tag="v2.2.0", commit=untrusted, pubspec_text=PUBSPEC,
                main_ref="main", repository=self.repository,
            )

    def test_rejects_non_semver_tag(self) -> None:
        with self.assertRaisesRegex(ValueError, "vX.Y.Z"):
            validate_release_ref(
                tag="latest", commit=self.trusted_commit, pubspec_text=PUBSPEC,
                main_ref="main", repository=self.repository,
            )

    def test_tag_push_does_not_start_workflow(self) -> None:
        self.assertNotIn("tags: ['v*']", WORKFLOW)
        self.assertNotIn("refs/tags/v", WORKFLOW)

    def test_release_requires_manual_main_dispatch_and_validation(self) -> None:
        gate = "github.event_name == 'workflow_dispatch' && github.ref == 'refs/heads/main' && inputs.release_tag != ''"
        self.assertIn(gate, WORKFLOW)
        self.assertIn("needs: [validate_release, build]", WORKFLOW)
        self.assertIn("RELEASE_TAG: ${{ inputs.release_tag }}", WORKFLOW)


if __name__ == "__main__":
    unittest.main()
