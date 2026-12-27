import json
from pathlib import Path
import tempfile
import unittest
import zipfile

import build


class VerificationTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.source = Path(folder.name) / 'source'
        self.source.mkdir()

    def test_preparation_is_scoped_and_fails_closed_on_gate_drift(self):
        android = self.source / 'android'
        (android / 'app').mkdir(parents=True)
        config = self.source / '.dart_tool/package_config.json'
        config.parent.mkdir()
        config.write_text('{"packages": []}')
        script = android / 'app/build.gradle.kts'
        original = (build.ROOT / 'android/app/build.gradle.kts').read_text()
        script.write_text(original)
        build.prepare(self.source)
        self.assertIn('== listOf(":app:verifyUnsigned")', script.read_text())
        self.assertIn('check(!hasReleaseSigning)', script.read_text())
        self.assertEqual(json.loads(config.read_text())['packages'][0]['rootUri'], 'flutter_build/')
        script.write_text(original.replace('check(hasReleaseSigning)', 'check(newPolicy)'))
        with self.assertRaisesRegex(RuntimeError, 'Review signing gate'):
            build.prepare(self.source)

    def test_wrong_abi_or_signature_is_rejected(self):
        path = self.source / 'build/app/outputs' / build.OUTPUTS['apk']
        path.parent.mkdir(parents=True)
        for extra, error in [('lib/x86/libflutter.so', 'ABI'), ('META-INF/TEST.SF', 'signature')]:
            with zipfile.ZipFile(path, 'w') as archive:
                for entry in ['lib/arm64-v8a/libapp.so', 'lib/arm64-v8a/libflutter.so', extra]:
                    archive.writestr(entry, b'fixture')
            with self.assertRaisesRegex(RuntimeError, error):
                build.collect(self.source)
