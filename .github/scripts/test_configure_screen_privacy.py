#!/usr/bin/env python3
"""Regression tests for the generated Android FLAG_SECURE patch."""

import unittest

from configure_screen_privacy import transform_source


class ConfigureScreenPrivacyTest(unittest.TestCase):
    def setUp(self):
        self.source = """package com.pairvi.register

import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
    }
}
"""

    def test_adds_secure_flag_before_super_on_create(self):
        updated = transform_source(self.source)
        self.assertIn("import android.view.WindowManager", updated)
        secure_index = updated.index("window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)")
        super_index = updated.index("super.onCreate(savedInstanceState)")
        self.assertLess(secure_index, super_index)
        self.assertEqual(updated.count("WindowManager.LayoutParams.FLAG_SECURE"), 1)

    def test_is_idempotent(self):
        once = transform_source(self.source)
        twice = transform_source(once)
        self.assertEqual(twice, once)

    def test_rejects_unexpected_activity_base_class(self):
        with self.assertRaises(ValueError):
            transform_source(self.source.replace("FlutterFragmentActivity", "FlutterActivity"))


if __name__ == "__main__":
    unittest.main()
