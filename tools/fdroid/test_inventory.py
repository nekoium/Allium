"""Fail closed on unexpected local Pub packages and changed notices."""
from pathlib import Path
import tempfile
import unittest

from inventory import scanner_notice


class ScannerNoticeTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name).resolve()
        self.name = 'qr_code_scanner_plus'
        self.description = {'path': 'third_party/qr_code_scanner_plus', 'relative': True}
        self.entry = {'description': self.description, 'version': '2.5.0'}

    def test_unreviewed_paths(self):
        for override in ({'relative': False}, {'path': '../qr_code_scanner_plus'},
                         {'path': '/tmp/other'}, {'path': 'third_party/other'}):
            with self.subTest(override=override):
                self.entry['description'] = {**self.description, **override}
                with self.assertRaisesRegex(ValueError, 'Review path dependency'):
                    scanner_notice(self.root, self.name, self.entry)

    def test_inconsistent_source(self):
        package = self.root / self.description['path']
        package.mkdir(parents=True)
        manifest = package / 'pubspec.yaml'
        (package / 'LICENSE').write_text('Changed license')
        for name, version in [('other', '2.5.0'), (self.name, '2.5.1')]:
            manifest.write_text(f'name: {name}\nversion: {version}\n')
            with self.assertRaisesRegex(ValueError, 'metadata differs'):
                scanner_notice(self.root, self.name, self.entry)
        manifest.write_text(f'name: {self.name}\nversion: 2.5.0\n')
        with self.assertRaisesRegex(ValueError, 'changed scanner notice'):
            scanner_notice(self.root, self.name, self.entry)
