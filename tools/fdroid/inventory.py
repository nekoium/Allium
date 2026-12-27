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


def scanner_notice(root, name, entry):
    # This reviewed path is part of the pinned source tree, not a Pub archive.
    relative = 'third_party/qr_code_scanner_plus'
    desc = entry['description']
    if (name != 'qr_code_scanner_plus' or desc.get('relative') is not True
            or desc.get('path') != relative or entry['version'] != '2.5.0'):
        raise ValueError(f'Review path dependency: {name}')
    package = root / relative
    manifest = package / 'pubspec.yaml'
    notice = package / 'LICENSE'
    if any(path.resolve(strict=True) != path for path in (manifest, notice)):
        raise ValueError('Expected regular in-tree scanner files')
    spec = yaml.safe_load(manifest.read_text(encoding='utf-8'))
    if spec['name'] != name or spec['version'] != entry['version']:
        raise ValueError('Scanner metadata differs from lock')
    digest = hashlib.sha256(notice.read_bytes()).hexdigest()
    if digest != '29ebfdaaffe25beb2bbeea9978fd11923376ff764bdced451a000d7523e8b4be':
        raise ValueError('Review changed scanner notice')
    return [relative, 'BSD-2-Clause', digest]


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
        if entry['source'] == 'path':
            yield '\t'.join(fields + scanner_notice(ROOT, name, entry))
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
