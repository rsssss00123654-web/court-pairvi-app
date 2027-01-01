#!/usr/bin/env python3
"""Regression tests for offline font verification and shared native bootstrap."""
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import bootstrap_android
from verify_build_inputs import verify_fonts, ROOT

class BuildInputsTest(unittest.TestCase):
    def test_vendored_fonts(self):
        verify_fonts()
    def test_tamper_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            fonts = root / 'app/assets/fonts'
            fonts.mkdir(parents=True)
            original = ROOT / 'app/assets/fonts'
            (fonts / 'manifest.json').write_text((original / 'manifest.json').read_text())
            manifest = json.loads((fonts / 'manifest.json').read_text())
            for name in manifest['files']:
                (fonts / name).write_bytes(b'changed')
            with self.assertRaises(ValueError):
                verify_fonts(root)
    def test_bootstrap_is_exact_canonical_recipe(self):
        workflow = (ROOT / '.github/workflows/main.yml').read_text()
        generation, configuration = [bootstrap_android.run_block(workflow, n) for n in bootstrap_android.STEPS]
        self.assertIn('--no-pub', generation)
        self.assertIn('configure_android_manifest.py', configuration)
        self.assertIn('configure_vault_crypto.py', configuration)
        self.assertNotIn('ANDROID_KEYSTORE', configuration)
        self.assertIn('--require-lock', workflow)
    def test_ci_resolves_and_enforces_lock_and_builds_feature_branch(self):
        workflow = (ROOT / '.github/workflows/main.yml').read_text()
        push_triggers = workflow.split('  push:', 1)[1].split('  pull_request:', 1)[0]
        self.assertIn('branches: [main, master]', push_triggers)
        self.assertNotIn('feat/comprehensive-audit-fixes-v1', push_triggers)
        self.assertIn('pull_request:', workflow)
        self.assertIn('flutter pub get\n', workflow)
        self.assertIn('flutter pub get --enforce-lockfile', workflow)
        self.assertIn('test -s pubspec.lock', workflow)
        self.assertIn('git diff --quiet HEAD -- pubspec.lock', workflow)
        self.assertIn('flutter analyze --no-fatal-infos', workflow)
        self.assertIn('flutter test', workflow)
        self.assertIn('flutter build apk --release --split-per-abi', workflow)
    def test_missing_step_fails(self):
        with self.assertRaises(ValueError):
            bootstrap_android.run_block('', 'missing')

if __name__ == '__main__':
    unittest.main()
