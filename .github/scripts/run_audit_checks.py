#!/usr/bin/env python3
"""Run every available lightweight Python regression and source hygiene once.

No package/SDK download, Flutter invocation or live-provider access. Some tests
create disposable SQLite/filesystem/Git fixtures (local commits authorized).
"""
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[2]

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--output', default='COURT_PAIRVI_TEST_RESULTS.json')
    args = parser.parse_args()
    scripts = sorted((ROOT / '.github/scripts').glob('test_*.py'))
    scripts.append(ROOT / '.github/scripts/check_source_hygiene.py')
    results = []
    for script in scripts:
        started = time.monotonic()
        try:
            completed = subprocess.run([sys.executable, str(script)], cwd=ROOT,
                env={**os.environ, 'PYTHONDONTWRITEBYTECODE':'1'},
                text=True, capture_output=True, timeout=120)
            record = {'script':str(script.relative_to(ROOT)),
                'status':'PASS' if completed.returncode == 0 else 'FAIL',
                'exit_code':completed.returncode, 'seconds':round(time.monotonic()-started, 3),
                'stdout':completed.stdout, 'stderr':completed.stderr}
        except subprocess.TimeoutExpired:
            record = {'script':str(script.relative_to(ROOT)), 'status':'FAIL',
                'seconds':120, 'stderr':'Host regression timed out'}
        results.append(record)
        # A useful checkpoint survives interrupted/quota-limited sessions.
        (ROOT / args.output).write_text(json.dumps({'results':results,
            'flutter':'NOT RUN — Python runner does not invoke Flutter',
            'native_device':'NOT RUN', 'live_providers':'NOT RUN'}, indent=2, ensure_ascii=False)+'\n')
        print(f"{record['status']}: {script.name}", flush=True)
        if record['status'] != 'PASS':
            print(record.get('stdout','') + record.get('stderr',''), flush=True)
    failures = sum(r['status'] != 'PASS' for r in results)
    print(f'{len(results)-failures}/{len(results)} checks passed. Flutter/native/live results are separate.')
    return bool(failures)

if __name__ == '__main__':
    raise SystemExit(main())
