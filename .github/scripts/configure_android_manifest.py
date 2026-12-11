#!/usr/bin/env python3
"""Configure the generated Android manifest for embedding, reminders and local voice."""
from pathlib import Path
import sys
import xml.etree.ElementTree as ET

ANDROID_NS = "http://schemas.android.com/apk/res/android"
ANDROID = "{" + ANDROID_NS + "}"

def configure_manifest(manifest_path: Path) -> None:
    ET.register_namespace("android", ANDROID_NS)
    tree = ET.parse(manifest_path)
    root = tree.getroot()
    app = root.find("application")
    if app is None:
        raise SystemExit("Android manifest has no application element")

    # A stale v1 application class takes precedence over the v2 metadata.
    if app.get(ANDROID + "name") == "io.flutter.app.FlutterApplication":
        app.set(ANDROID + "name", "$" + "{applicationName}")

    def ensure_permission(permission: str) -> None:
        if not any(node.get(ANDROID + "name") == permission
                   for node in root.findall("uses-permission")):
            # Android manifest permissions belong before the application node.
            root.insert(
                list(root).index(app),
                ET.Element("uses-permission", {ANDROID + "name": permission}),
            )

    def ensure_receiver(class_name: str, actions: tuple[str, ...] = ()) -> None:
        matches = [node for node in app.findall("receiver")
                   if node.get(ANDROID + "name") == class_name]
        receiver = matches[0] if matches else ET.SubElement(
            app, "receiver", {ANDROID + "name": class_name}
        )
        receiver.set(ANDROID + "exported", "false")
        for duplicate in matches[1:]:
            app.remove(duplicate)
        if actions:
            filters = receiver.findall("intent-filter")
            intent_filter = filters[0] if filters else ET.SubElement(receiver, "intent-filter")
            for duplicate_filter in filters[1:]:
                for action in duplicate_filter.findall("action"):
                    if action.get(ANDROID + "name") not in {
                        item.get(ANDROID + "name") for item in intent_filter.findall("action")
                    }:
                        intent_filter.append(action)
                receiver.remove(duplicate_filter)
            existing = {item.get(ANDROID + "name")
                        for item in intent_filter.findall("action")}
            for action in actions:
                if action not in existing:
                    ET.SubElement(intent_filter, "action", {ANDROID + "name": action})

    ensure_permission("android.permission.POST_NOTIFICATIONS")
    ensure_permission("android.permission.RECEIVE_BOOT_COMPLETED")
    ensure_permission("android.permission.USE_BIOMETRIC")
    ensure_permission("android.permission.INTERNET")
    # Only user-initiated, on-device speech recognition.
    ensure_permission("android.permission.RECORD_AUDIO")
    queries = root.find("queries")
    if queries is None:
        queries = ET.Element("queries")
        root.insert(list(root).index(app), queries)
    speech_action = "android.speech.RecognitionService"
    if not any(action.get(ANDROID + "name") == speech_action
               for intent in queries.findall("intent")
               for action in intent.findall("action")):
        intent = ET.SubElement(queries, "intent")
        ET.SubElement(intent, "action", {ANDROID + "name": speech_action})
    ensure_permission("android.permission.REQUEST_INSTALL_PACKAGES")

    # Make the v2 embedding marker explicit instead of depending on whatever
    # flutter create happened to leave in a pre-existing/partially generated app.
    embedding_nodes = [
        node for node in app.findall("meta-data")
        if node.get(ANDROID + "name") == "flutterEmbedding"
    ]
    if not embedding_nodes:
        embedding = ET.SubElement(app, "meta-data")
    else:
        embedding = embedding_nodes[0]
        for duplicate in embedding_nodes[1:]:
            app.remove(duplicate)
    embedding.set(ANDROID + "name", "flutterEmbedding")
    embedding.set(ANDROID + "value", "2")

    ensure_receiver(
        "com.dexterous.flutterlocalnotifications.ScheduledNotificationReceiver"
    )
    ensure_receiver(
        "com.dexterous.flutterlocalnotifications.ScheduledNotificationBootReceiver",
        (
            "android.intent.action.BOOT_COMPLETED",
            "android.intent.action.MY_PACKAGE_REPLACED",
        ),
    )

    # A private cache-only provider lets Android's package installer read the
    # verified APK without exposing the app's database or attachment vault.
    update_authority = "${applicationId}.updatefileprovider"
    update_providers = [
        node for node in app.findall("provider")
        if node.get(ANDROID + "authorities") == update_authority
    ]
    update_provider = update_providers[0] if update_providers else ET.SubElement(
        app, "provider"
    )
    update_provider.set(ANDROID + "name", "androidx.core.content.FileProvider")
    update_provider.set(ANDROID + "authorities", update_authority)
    update_provider.set(ANDROID + "exported", "false")
    update_provider.set(ANDROID + "grantUriPermissions", "true")
    for duplicate in update_providers[1:]:
        app.remove(duplicate)
    paths_meta = [
        node for node in update_provider.findall("meta-data")
        if node.get(ANDROID + "name") == "android.support.FILE_PROVIDER_PATHS"
    ]
    paths_node = paths_meta[0] if paths_meta else ET.SubElement(
        update_provider, "meta-data"
    )
    paths_node.set(ANDROID + "name", "android.support.FILE_PROVIDER_PATHS")
    paths_node.set(ANDROID + "resource", "@xml/app_update_file_paths")
    for duplicate in paths_meta[1:]:
        update_provider.remove(duplicate)

    xml_directory = manifest_path.parent / "res" / "xml"
    xml_directory.mkdir(parents=True, exist_ok=True)
    paths_file = xml_directory / "app_update_file_paths.xml"
    paths_file.write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<paths xmlns:android="http://schemas.android.com/apk/res/android">\n'
        '    <cache-path name="verified_update_apk" path="." />\n'
        '</paths>\n',
        encoding="utf-8",
    )

    tree.write(manifest_path, encoding="utf-8", xml_declaration=True)

    # Fail closed if a future edit accidentally stops producing the required
    # Flutter v2 marker or notification components.
    verified = ET.parse(manifest_path).getroot()
    verified_app = verified.find("application")
    if verified_app is None:
        raise SystemExit("Configured manifest lost its application element")
    if verified_app.get(ANDROID + "name") == "io.flutter.app.FlutterApplication":
        raise SystemExit("Legacy FlutterApplication is not supported")
    if not any(
        item.get(ANDROID + "name") == "flutterEmbedding"
        and item.get(ANDROID + "value") == "2"
        for item in verified_app.findall("meta-data")
    ):
        raise SystemExit("Flutter Android v2 embedding marker is missing")
    for permission in (
        "android.permission.POST_NOTIFICATIONS",
        "android.permission.RECEIVE_BOOT_COMPLETED",
        "android.permission.USE_BIOMETRIC",
        "android.permission.INTERNET",
        "android.permission.RECORD_AUDIO",
        "android.permission.REQUEST_INSTALL_PACKAGES",
    ):
        if not any(item.get(ANDROID + "name") == permission
                   for item in verified.findall("uses-permission")):
            raise SystemExit(f"Required Android permission missing: {permission}")
    if not any(
        action.get(ANDROID + "name") == speech_action
        for query in verified.findall("queries")
        for intent in query.findall("intent")
        for action in intent.findall("action")
    ):
        raise SystemExit("Local speech recognition service query is missing")
    expected_receivers = {
        "com.dexterous.flutterlocalnotifications.ScheduledNotificationReceiver",
        "com.dexterous.flutterlocalnotifications.ScheduledNotificationBootReceiver",
    }
    actual_receivers = {
        item.get(ANDROID + "name"): item
        for item in verified_app.findall("receiver")
    }
    if not expected_receivers.issubset(actual_receivers):
        raise SystemExit("Scheduled notification receivers are missing")
    boot_actions = {
        action.get(ANDROID + "name")
        for intent_filter in actual_receivers[
            "com.dexterous.flutterlocalnotifications.ScheduledNotificationBootReceiver"
        ].findall("intent-filter")
        for action in intent_filter.findall("action")
    }
    if not {
        "android.intent.action.BOOT_COMPLETED",
        "android.intent.action.MY_PACKAGE_REPLACED",
    }.issubset(boot_actions):
        raise SystemExit("Scheduled reminder boot actions are incomplete")

    provider = next(
        (
            item for item in verified_app.findall("provider")
            if item.get(ANDROID + "authorities") == "${applicationId}.updatefileprovider"
        ),
        None,
    )
    if provider is None or provider.get(ANDROID + "exported") != "false":
        raise SystemExit("Verified APK FileProvider is missing or exported")
    if not (manifest_path.parent / "res" / "xml" / "app_update_file_paths.xml").is_file():
        raise SystemExit("Verified APK FileProvider paths resource is missing")

if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage: configure_android_manifest.py <AndroidManifest.xml>")
    configure_manifest(Path(sys.argv[1]))
    print("Configured Android embedding, scheduled notifications and local voice manifest.")
