import json
from pathlib import Path
import tempfile
import unittest
import warnings
import zipfile

from compare import compare


class ArchiveTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.left, self.right = [Path(folder.name) / n for n in ('a.apk', 'b.apk')]

    def archive(self, path, entries, comment=b'', year=2000):
        with zipfile.ZipFile(path, 'w') as archive, warnings.catch_warnings():
            warnings.simplefilter('ignore', UserWarning)  # Duplicate-name fixture.
            for name, value in entries:
                archive.writestr(zipfile.ZipInfo(name, (year, 1, 1, 0, 0, 0)), value)
            archive.comment = comment

    def test_identical(self):
        self.archive(self.left, [('a', 'same')])
        self.right.write_bytes(self.left.read_bytes())
        result = compare(self.left, self.right)
        self.assertTrue(result['identical'])
        self.assertEqual(result['changes'], [])

    def test_comment_only_is_not_identical_or_disclosed(self):
        self.archive(self.left, [('a', 'same')])
        self.archive(self.right, [('a', 'same')], b'private-path')
        result = compare(self.left, self.right)
        self.assertFalse(result['identical'])
        self.assertEqual(result['changes'], [])
        self.assertNotIn('private-path', json.dumps(result))

    def test_order_timestamp_and_duplicate(self):
        self.archive(self.left, [('a', '1'), ('a', '2'), ('b', '3')])
        self.archive(self.right, [('b', '3'), ('a', '1'), ('a', '4')], year=2001)
        result = compare(self.left, self.right)
        self.assertEqual(len(result['changes']), 3)
        first, second, _ = result['changes']
        self.assertIn('index', first['fields'])
        self.assertIn('time', first['fields'])
        self.assertNotIn('sha256', first['fields'])
        self.assertIn('sha256', second['fields'])
        self.assertEqual(second['occurrence'], 2)

    def test_added_and_removed(self):
        self.archive(self.left, [('a', '1')])
        self.archive(self.right, [('b', '1')])
        changes = compare(self.left, self.right)['changes']
        self.assertEqual([c['fields'] for c in changes], [['removed'], ['added']])
