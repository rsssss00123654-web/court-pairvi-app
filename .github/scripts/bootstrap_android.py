#!/usr/bin/env python3
"""Run the exact secret-free Android generation/configuration blocks used in CI.

Requires existing Flutter/Java/Android SDKs. Never installs an SDK or configures
release signing. Reading the canonical workflow avoids a second native recipe.
"""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
import textwrap
from verify_build_inputs import verify_fonts

ROOT = Path(__file__).resolve().parents[2]
STEPS = ('Generate Android project', 'Configure Android build')

def run_block(workflow, name):
    marker = f'      - name: {name}\n'
    start = workflow.index(marker)
    start = workflow.index('        run: |\n', start) + len('        run: |\n')
    lines = []
    for line in workflow[start:].splitlines():
        if line.strip() and not line.startswith('          '):
            break
        lines.append(line)
    if not lines:
        raise ValueError(f'Missing canonical block: {name}')
    return textwrap.dedent('\n'.join(lines))

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--print-only', action='store_true')
    args = parser.parse_args()
    workflow = (ROOT / '.github/workflows/main.yml').read_text()
    blocks = [run_block(workflow, name) for name in STEPS]
    if args.print_only:
        print('\n'.join(blocks))
        return
    for executable in ('flutter', 'java', 'bash'):
        if not shutil.which(executable):
            raise SystemExit(f'{executable} is required; no SDK will be downloaded by this script.')
    version = json.loads(subprocess.check_output(['flutter', '--version', '--machine'], text=True))
    if version.get('frameworkVersion') != '3.50.2':
        raise SystemExit('Use the same Flutter 3.50.2 SDK as CI.')
    verify_fonts()
    for name, block in zip(STEPS, blocks):
        print(name, flush=True)
        subprocess.run(['bash', '-euo', 'pipefail', '-c', block], cwd=ROOT, check=True)
    print('Android host configured. Resolve packages with the reviewed lock before analyze/test/build.')

if __name__ == '__main__':
    main()
