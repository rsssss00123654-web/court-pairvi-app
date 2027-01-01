#!/usr/bin/env python3
"""History scanner detects a removed fixture secret without disclosing it."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile

SCRIPT = Path(__file__).with_name('check_pr_secrets.py')


def git(cwd, *args):
    return subprocess.run(['git', *args], cwd=cwd, check=True,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True).stdout.strip()


with tempfile.TemporaryDirectory() as temp:
    git(temp, 'init', '-q')
    git(temp, 'config', 'user.name', 'Fixture')
    git(temp, 'config', 'user.email', 'fixture@example.invalid')
    path = Path(temp) / 'example.txt'
    path.write_text('initial\n')
    git(temp, 'add', 'example.txt')
    git(temp, 'commit', '-qm', 'base')
    base = git(temp, 'rev-parse', 'HEAD')
    fixture = 'gh' + 'p_' + 'Z' * 36
    path.write_text(fixture + '\n')
    git(temp, 'commit', '-qam', 'add fixture')
    path.write_text('removed\n')
    git(temp, 'commit', '-qam', 'remove fixture')
    result = subprocess.run([sys.executable, str(SCRIPT), base], cwd=temp,
                            capture_output=True, text=True, env=os.environ.copy())
    assert result.returncode == 1
    assert 'github-token' in result.stderr and 'example.txt' in result.stderr
    assert fixture not in result.stdout + result.stderr
    clean = subprocess.run([sys.executable, str(SCRIPT), 'HEAD'], cwd=temp,
                           capture_output=True, text=True)
    assert clean.returncode == 0

print('PR history credential scanner checks passed.')
