#!/usr/bin/env python3
"""Apply FLAG_SECURE to Flutter's generated Android MainActivity."""

from pathlib import Path
import re
import sys


def transform_source(source: str) -> str:
    class_match = re.search(
        r"class\\s+MainActivity\\s*:\\s*FlutterFragmentActivity\\s*\\(\\s*\\)\\s*\\{",
        source,
    )
    if class_match is None:
        raise ValueError("Expected generated MainActivity to extend FlutterFragmentActivity")

    flag = "WindowManager.LayoutParams.FLAG_SECURE"
    if flag in source:
        if "override fun onCreate" not in source:
            raise ValueError("FLAG_SECURE exists without an onCreate lifecycle hook")
        return source

    import_line = "import android.view.WindowManager"
    if import_line not in source:
        package_match = re.search(r"^package [^\\n]+\\n", source, re.MULTILINE)
        if package_match is None:
            raise ValueError("Could not locate Kotlin package declaration")
        source = (
            source[: package_match.end()]
            + "\\n"
            + import_line
            + source[package_match.end() :]
        )
        class_match = re.search(
            r"class\\s+MainActivity\\s*:\\s*FlutterFragmentActivity\\s*\\(\\s*\\)\\s*\\{",
            source,
        )
        if class_match is None:
            raise ValueError("MainActivity declaration changed unexpectedly")

    # Set the flag before Flutter/Android creates the first app frame. Android
    # then excludes the activity from screenshots, recordings and task snapshots.
    on_create = """
    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        super.onCreate(savedInstanceState)
    }
"""
    return source[: class_match.end()] + on_create + source[class_match.end() :]


def main() -> None:
    if len(sys.argv) != 2:
        raise SystemExit("Usage: configure_screen_privacy.py <MainActivity.kt>")
    path = Path(sys.argv[1])
    source = path.read_text(encoding="utf-8")
    updated = transform_source(source)
    path.write_text(updated, encoding="utf-8")
    if "WindowManager.LayoutParams.FLAG_SECURE" not in updated:
        raise SystemExit("FLAG_SECURE was not configured")
    print("Configured Android FLAG_SECURE screen privacy.")


if __name__ == "__main__":
    main()
