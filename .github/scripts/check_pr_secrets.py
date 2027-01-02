#!/usr/bin/env python3
"""Scan added PR-history lines for high-confidence credential formats.

Never print a matched line or credential. This is a narrow preventive check,
not a guarantee that arbitrary secrets or personal data are absent.
"""
import argparse
import re
import subprocess
import sys

PATTERNS = {
    'private-key': re.compile(r'-----BEGIN (?:RSA |EC |OPENSSH |DSA |ENCRYPTED )?PRIVATE KEY-----'),
    'github-token': re.compile(r'\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{36,}\b'),
    'github-fine-grained-token': re.compile(r'\bgithub_pat_[A-Za-z0-9_]{60,}\b'),
    'google-api-key': re.compile(r'\bAIza[0-9A-Za-z_-]{35}\b'),
    'aws-access-key': re.compile(r'\b(?:AKIA|ASIA)[A-Z0-9]{16}\b'),
    'openrouter-key': re.compile(r'\bsk-or-v1-[a-f0-9]{64}\b'),
    'provider-key': re.compile(r'\bsk-(?:proj-|ant-api03-)?[A-Za-z0-9_-]{30,}\b'),
}

SIGNING_KEY_SUFFIXES = ('.jks', '.keystore', '.p12', '.pfx')


def detect(line):
    return [name for name, pattern in PATTERNS.items() if pattern.search(line)]


def scan(base, head):
    # All commits in the PR range are checked: deleting a key in a later
    # commit does not remove it from the pushed branch history.
    command = ['git', 'log', '--format=', '--no-ext-diff', '--no-renames',
               '-m', '--diff-filter=AM', '-p', f'{base}..{head}']
    process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                               text=True, encoding='utf-8', errors='replace')
    findings = set()
    path = '<unknown>'
    assert process.stdout is not None
    for line in process.stdout:
        if line.startswith('+++ b/'):
            path = line[6:].strip()
        elif line.startswith('+') and not line.startswith('+++'):
            for kind in detect(line[1:]):
                findings.add((path, kind))
    assert process.stderr is not None
    errors = process.stderr.read()
    if process.wait():
        raise RuntimeError('Git history scan failed: ' + errors[:500])
    # Binary keystores are not visible in added text lines. Inspect names in
    # every added/modified revision, including files removed by a later commit.
    names = subprocess.run(['git', 'log', '--format=', '--no-renames', '-m',
                            '--diff-filter=AM', '--name-only', f'{base}..{head}'],
                           check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                           text=True, encoding='utf-8', errors='replace')
    for name in names.stdout.splitlines():
        if name.lower().endswith(SIGNING_KEY_SUFFIXES):
            findings.add((name, 'possible-signing-key-file'))
    return sorted(findings)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('base')
    parser.add_argument('head', nargs='?', default='HEAD')
    args = parser.parse_args()
    findings = scan(args.base, args.head)
    for path, kind in findings:
        print(f'Potential {kind} in PR history: {path}', file=sys.stderr)
    if findings:
        print('Remove the secret from branch history and rotate it if real.', file=sys.stderr)
        return 1
    print('No high-confidence credentials found in added PR-history lines.')
    return 0


if __name__ == '__main__':
    sys.exit(main())
