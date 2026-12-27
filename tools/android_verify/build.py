"""Verify two clean unsigned Android builds of committed HEAD, offline."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import zipfile

from compare import compare

ROOT = Path(__file__).resolve().parents[2]
FLUTTER = 'ae9b586f34a8443573f82ef57c3bf914a908cbf7'
TASKS = [':app:assembleRelease', ':app:bundleRelease']
OPTIONS = ['--offline', '--no-build-cache', '--max-workers=3',
           '-Ptarget-platform=android-arm64', '-Ptrack-widget-creation=false']
OUTPUTS = {'apk': 'apk/release/app-release-unsigned.apk', 'aab': 'bundle/release/app-release.aab'}


def run(*args, cwd=ROOT):
    print('>', *args, flush=True)
    result = subprocess.run(args, cwd=cwd, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, text=True, errors='replace')
    if result.returncode:
        print(result.stdout)
        result.check_returncode()
    return result.stdout.strip()


def export(dest, revision, flutter):
    dest.mkdir(parents=True)
    source = dest / 'source'
    archive = dest / 'source.zip'
    # Match the measured Windows export even under a different global Git config.
    run('git', '-c', 'core.autocrlf=true', 'archive', '--format=zip', '-o', archive, revision)
    with zipfile.ZipFile(archive) as z:
        z.extractall(source)
    # Android-only export: avoid desktop plugin symlinks on Windows hosts.
    (source / 'windows').rename(source / 'unused-windows')
    lock = source / 'pubspec.lock'
    lock_hash = hashlib.sha256(lock.read_bytes()).hexdigest()
    run(flutter, 'pub', 'get', '--offline', '--enforce-lockfile', cwd=source)
    if hashlib.sha256(lock.read_bytes()).hexdigest() != lock_hash:
        raise RuntimeError('pubspec.lock changed')
    version = re.search(r'^version: (\S+)\+(\d+)$', (source / 'pubspec.yaml').read_text(), re.M)
    (source / 'android/local.properties').write_text(
        f'flutter.sdk={flutter.parents[1].as_posix()}\n'
        f'sdk.dir={Path(os.environ["ANDROID_HOME"]).as_posix()}\n'
        f'flutter.versionName={version[1]}\nflutter.versionCode={version[2]}\n'
        'flutter.buildMode=release\n')
    return source


def check_gates(source, gradle):
    for task in TASKS:
        result = subprocess.run([gradle, *OPTIONS, task], cwd=source / 'android',
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                text=True, errors='replace')
        log = source.parent / f'{task.split(":")[-1]}.log'
        log.write_text(result.stdout, encoding='utf8')
        if not result.returncode or 'Release signing requires ALLIUM_SIGNING_STORE_FILE' not in result.stdout:
            raise RuntimeError(f'{task}: missing expected signing failure; see {log}')
        print(task, 'rejected without signing credentials', flush=True)


def prepare(source):
    # Flutter resolves the generated registrant to a package URI when possible;
    # otherwise it embeds the absolute file URI in the AOT snapshot.
    config = source / '.dart_tool/package_config.json'
    packages = json.loads(config.read_text())
    packages['packages'].append(dict(name='allium_generated', rootUri='flutter_build/',
                                     packageUri='', languageVersion='3.14'))
    config.write_text(json.dumps(packages))
    android = source / 'android'
    with (android / 'build.gradle.kts').open('a') as root:
        root.write('\napply(from = "../tools/android_verify/verify.gradle")\n')
    script = android / 'app/build.gradle.kts'
    original = script.read_text()
    guard = 'check(hasReleaseSigning) {'
    if original.count(guard) != 1 or original.count('// Refuse unsigned releases') != 1:
        raise RuntimeError('Review signing gate before updating verification build')
    script.write_text(original.replace(guard, 'check(hasReleaseSigning || verificationOnly) {')
                      .replace('// Refuse unsigned releases', '''
val verificationOnly = gradle.startParameter.taskNames == listOf(":app:verifyUnsigned")
if (verificationOnly) {
    check(!hasReleaseSigning)
    android.defaultConfig.ndk.abiFilters.add("arm64-v8a")
    tasks.register("verifyUnsigned") { dependsOn("assembleRelease", "bundleRelease") }
}
// Refuse unsigned releases'''))


def build(source, gradle):
    prepare(source)
    run(gradle, *OPTIONS, '-Pdisable-abi-filtering=true', ':app:verifyUnsigned', cwd=source / 'android')
    collect(source)


def collect(source):
    for ext, relative in OUTPUTS.items():
        path = source / 'build/app/outputs' / relative
        with zipfile.ZipFile(path) as archive:
            prefix = 'base/lib/' if ext == 'aab' else 'lib/'
            libraries = {n.removeprefix(prefix) for n in archive.namelist()
                         if n.startswith(prefix) and n.endswith('.so')}
            if (not {'arm64-v8a/libapp.so', 'arm64-v8a/libflutter.so'} <= libraries
                    or any(not n.startswith('arm64-v8a/') for n in libraries)):
                raise RuntimeError(f'{ext}: unexpected ABI or missing Flutter library')
            if any(re.match(r'META-INF/.*\.(SF|RSA|DSA|EC)$', name, re.I) for name in archive.namelist()):
                raise RuntimeError('Unexpected JAR signature')
            if path.read_bytes()[archive.start_dir - 16:archive.start_dir] == b'APK Sig Block 42':
                raise RuntimeError('Unexpected APK signing block')
        shutil.copyfile(path, source.parent / f'unsigned.{ext}')
    inputs = {name: hashlib.sha256((source / name).read_bytes()).hexdigest() for name in (
        'pubspec.lock', 'build/app/outputs/sdk-dependencies/release/sdkDependencies.txt')}
    (source.parent / 'inputs.json').write_text(json.dumps(inputs, indent=2) + '\n')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path)
    parser.add_argument('--single', action='store_true', help='one build, no gate test or comparison')
    args = parser.parse_args()
    for key in list(os.environ):
        if key.upper().startswith('ALLIUM_SIGNING_'):
            del os.environ[key]
    os.environ.update(TZ='UTC', LANG='C.UTF-8', CI='true', FLUTTER_SUPPRESS_ANALYTICS='true')
    sdk = Path(os.environ['FLUTTER_ROOT']).resolve()
    if run('git', 'rev-parse', 'HEAD', cwd=sdk) != FLUTTER:
        raise RuntimeError('Expected Flutter 3.50.1')
    flutter = sdk / 'bin' / ('flutter.bat' if os.name == 'nt' else 'flutter')
    gradle = os.environ['GRADLE']
    if 'Gradle 9.5.0\n' not in run(gradle, '--version'):
        raise RuntimeError('Expected Gradle 9.5.0')
    revision = run('git', 'rev-parse', 'HEAD')
    output = args.output.resolve()
    output.mkdir(parents=True)
    (output / 'revision.txt').write_text(revision + '\n')
    build(export(output / 'a', revision, flutter), gradle)
    if args.single:
        return 0
    build(export(output / 'different-path', revision, flutter), gradle)
    passed = ((output / 'a/inputs.json').read_bytes() ==
              (output / 'different-path/inputs.json').read_bytes())
    if not passed:
        print('Dependency inputs differ; inspect both inputs.json files')
    for ext in OUTPUTS:
        report = compare(*(output / folder / f'unsigned.{ext}' for folder in ('a', 'different-path')))
        (output / f'{ext}.json').write_text(json.dumps(report, indent=2) + '\n')
        print(ext, report['left']['sha256'], report['right']['sha256'], flush=True)
        passed &= report['identical']
    check_gates(export(output / 'gates', revision, flutter), gradle)
    return 0 if passed else 1


if __name__ == '__main__':
    raise SystemExit(main())
