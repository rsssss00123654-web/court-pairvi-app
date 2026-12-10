#!/usr/bin/env python3
"""Contract checks for the signed in-app APK update path."""

from pathlib import Path
import runpy
import tempfile
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[2]
ANDROID = "{http://schemas.android.com/apk/res/android}"


def main() -> None:
    configure = runpy.run_path(
        str(ROOT / ".github" / "scripts" / "configure_android_manifest.py")
    )["configure_manifest"]

    with tempfile.TemporaryDirectory() as temporary:
        manifest = Path(temporary) / "src" / "main" / "AndroidManifest.xml"
        manifest.parent.mkdir(parents=True)
        manifest.write_text(
            '<manifest xmlns:android="http://schemas.android.com/apk/res/android">'
            '<application android:label="Test"></application></manifest>',
            encoding="utf-8",
        )

        configure(manifest)
        configure(manifest)  # The build-time manifest transformation must be idempotent.
        root = ET.parse(manifest).getroot()
        app = root.find("application")
        assert app is not None

        permissions = {
            item.get(ANDROID + "name")
            for item in root.findall("uses-permission")
        }
        assert "android.permission.INTERNET" in permissions
        assert "android.permission.REQUEST_INSTALL_PACKAGES" in permissions
        assert len(permissions) == len(root.findall("uses-permission"))

        providers = [
            item for item in app.findall("provider")
            if item.get(ANDROID + "authorities")
            == "${applicationId}.updatefileprovider"
        ]
        assert len(providers) == 1
        provider = providers[0]
        assert provider.get(ANDROID + "exported") == "false"
        assert provider.get(ANDROID + "grantUriPermissions") == "true"

        paths_file = manifest.parent / "res" / "xml" / "app_update_file_paths.xml"
        paths = ET.parse(paths_file).getroot()
        assert len(paths.findall("cache-path")) == 1
        assert not paths.findall("root-path")
        assert not paths.findall("external-path")

    update_service = (
        ROOT / "app" / "lib" / "services" / "app_update_service.dart"
    ).read_text(encoding="utf-8")
    assert "releases/latest/download/latest.json" in update_service
    assert "sha256.startChunkedConversion" in update_service
    assert "digestSink.events.single.toString() != release.sha256" in update_service
    assert "app_update_installer" in update_service

    installer_script = (
        ROOT / ".github" / "scripts" / "configure_vault_crypto.py"
    ).read_text(encoding="utf-8")
    assert "AppUpdateInstallerChannel.register(this, flutterEngine)" in installer_script
    assert "canRequestPackageInstalls()" in installer_script
    assert "FileProvider.getUriForFile" in installer_script
    assert "ACTION_MANAGE_UNKNOWN_APP_SOURCES" in installer_script

    workflow = (ROOT / ".github" / "workflows" / "main.yml").read_text(
        encoding="utf-8"
    )
    assert "tags: ['v*']" not in workflow
    assert "workflow_dispatch:" in workflow and "release_tag:" in workflow
    assert "validate_release:" in workflow
    assert "github.ref == 'refs/heads/main'" in workflow
    assert "needs: [validate_release, build]" in workflow
    assert "publish_release:" in workflow
    assert "permissions:" in workflow and "contents: write" in workflow
    assert "court-pairvi-register.apk" in workflow
    assert "latest.json" in workflow
    assert "ref: ${{ github.sha }}" in workflow
    assert "--clobber" not in workflow

    print("In-app update manifest, SHA-256, installer and release workflow contracts passed.")


if __name__ == "__main__":
    main()
