"""Inventory the locked Pub graph against an already populated Pub cache."""
import argparse
import hashlib
from pathlib import Path
import re

import yaml

ROOT = Path(__file__).resolve().parents[2]


def license_hint(text):
    # Triage, not a substitute for reviewing the full notices and nested assets.
    text = ' '.join(text.lower().split())
    if 'permission is hereby granted, free of charge' in text:
        return 'MIT-like'
    if 'redistribution and use in source and binary forms' in text:
        return 'BSD-like'
    if 'apache license' in text and 'version 2.0' in text:
        return 'Apache-2.0-like'
    if text.startswith('mozilla public license version 2.0'):
        return 'MPL-2.0-like'
    return 'REVIEW'


def inventory(cache):
    packages = yaml.safe_load((ROOT / 'pubspec.lock').read_text())['packages']
    yield 'package\tversion\tdependency\tsource\tnotice_hint\tLICENSE_sha256'
    for name, entry in sorted(packages.items()):
        version = entry['version']
        desc = entry['description']
        fields = [name, version, entry['dependency']]
        if entry['source'] == 'sdk' and desc == 'flutter':
            yield '\t'.join(fields + ['flutter', 'SDK', '-'])
            continue
        if (entry['source'] != 'hosted' or desc['url'] != 'https://pub.dev'
                or desc['name'] != name or not re.fullmatch(r'[a-z0-9_]+', name)
                or not re.fullmatch(r'[0-9A-Za-z.+-]+', version)):
            raise ValueError(f'Review nonstandard dependency: {name}')
        package = f'{name}-{version}'
        recorded = cache / 'hosted-hashes/pub.dev' / f'{package}.sha256'
        if recorded.read_text().strip() != desc['sha256']:
            raise ValueError(f'Cache receipt differs from lock: {package}')
        notice = (cache / 'hosted/pub.dev' / package / 'LICENSE').read_bytes()
        yield '\t'.join(fields + ['pub.dev', license_hint(notice.decode('utf-8')),
                                  hashlib.sha256(notice).hexdigest()])


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('pub_cache', type=Path)
    print('\n'.join(inventory(parser.parse_args().pub_cache)))
