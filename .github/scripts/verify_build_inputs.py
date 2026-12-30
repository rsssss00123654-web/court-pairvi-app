#!/usr/bin/env python3
"""Verify vendored font bytes; optionally enforce a committed resolution lock."""
import argparse
import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

def verify_fonts(root=ROOT):
    directory = root / 'app/assets/fonts'
    manifest = json.loads((directory / 'manifest.json').read_text())
    for name, metadata in manifest['files'].items():
        data = (directory / name).read_bytes()
        if len(data) != metadata['bytes'] or hashlib.sha256(data).hexdigest() != metadata['sha256']:
            raise ValueError(f'Font checksum mismatch: {name}')
        if (f"/{manifest['revision']}/ofl/hind/" not in metadata['source'] or
                not metadata['source'].lower().endswith('/' + name.lower())):
            raise ValueError(f'Font provenance is not revision-pinned: {name}')

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--require-lock', action='store_true')
    args = parser.parse_args()
    verify_fonts()
    lock = ROOT / 'app/pubspec.lock'
    if args.require_lock and not lock.is_file():
        raise SystemExit('A reviewed app/pubspec.lock is required before publishing. Resolve with pinned Flutter, test, and commit it.')
    print('Font inputs verified; dependency lock ' + ('present.' if lock.is_file() else 'MISSING (CP-008 remains partial).'))

if __name__ == '__main__':
    main()
