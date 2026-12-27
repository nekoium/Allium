"""Offline checks with synthetic output, not actual APK evidence."""
from contextlib import redirect_stdout
import io
from pathlib import Path
import tempfile
import unittest
import zipfile

from check import check_output, sdk_coordinates

AGP_SAMPLE = Path(__file__).resolve().parents[1] / 'android_verify/evidence/maven.txt'


class OutputTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.apk = Path(directory.name) / 'unsigned.apk'
        self.deps = self.apk.parent / 'source/build/app/outputs/sdk-dependencies/release/sdkDependencies.txt'
        self.deps.parent.mkdir(parents=True)
        self.deps.write_text('androidx.core:core:1 -\n')
        with zipfile.ZipFile(self.apk, 'w') as archive:
            archive.writestr('lib/arm64-v8a/libapp.so', b'')
        self.badging = ("package: name='dev.nekoium.allium' versionCode='8' versionName='0.2.4'\n"
                        "native-code: 'arm64-v8a' \n")

    def check(self):
        with redirect_stdout(io.StringIO()):
            check_output({'versionCode': 8, 'versionName': '0.2.4'}, self.apk, self.badging)

    def test_identity(self):
        self.check()
        original = self.badging
        for field in ['dev.nekoium.allium', "'8'", '0.2.4', 'arm64-v8a']:
            self.badging = original.replace(field, 'other')
            with self.assertRaises(ValueError):
                self.check()

    def test_agp_report(self):
        sample = AGP_SAMPLE.read_text().splitlines()
        self.assertEqual(sdk_coordinates(AGP_SAMPLE), [row.split()[0] for row in sample])
        # Exercise real hash and missing-digest rows, including Windows newlines.
        placeholder = next(row for row in sample if row.endswith(' -'))
        self.deps.write_bytes(f'{sample[0]}\r\n{placeholder}\r\n'.encode())
        self.check()
        self.deps.write_text('com.google.android.gms:play-services-base:18.5.0 -\n')
        with self.assertRaisesRegex(SystemExit, 'play-services-base'):
            self.check()

    def test_corrupt_reports(self):
        valid = AGP_SAMPLE.read_text().splitlines()[0]
        coordinate, digest = valid.split()
        error = 'ERROR: report generation failed'
        for report in ('', '  ', '\n', error, valid + '\n' + error, error + '\n' + valid,
                       valid + '\n\n' + valid, valid + ' extra', coordinate + ' - extra',
                       coordinate, coordinate + ' --', coordinate + ' ?', valid[:-1], valid + '0',
                       coordinate + ' ' + 'g' * 64, 'androidx.core::1.0 -', ':core:1.0 -',
                       'androidx.core:core: -', 'androidx.core:core:1.0:other -',
                       'broken ' + digest, 'androidx..core:core:1.0 -'):
            with self.subTest(report=report):
                self.deps.write_text(report)
                with self.assertRaisesRegex(ValueError, 'SDK dependency evidence'):
                    self.check()

    def test_packaged_library(self):
        with zipfile.ZipFile(self.apk, 'a') as archive:
            archive.writestr('lib/arm64-v8a/libbarhopper_v3.so', b'')
        with self.assertRaisesRegex(SystemExit, 'barhopper'):
            self.check()
