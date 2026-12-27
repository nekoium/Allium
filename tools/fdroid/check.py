"""Check the draft against Git; optionally exercise the offline build in a private Linux tree."""
import argparse
import hashlib
import os
from pathlib import Path
import re
import subprocess
import sys
import zipfile

import yaml

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
APP = 'dev.nekoium.allium'


def git(*args):
    return subprocess.check_output(['git', *args], cwd=ROOT, text=True).strip()


def check_recipe():
    metadata = yaml.safe_load((HERE / 'metadata' / f'{APP}.yml').read_text())
    recipe, = metadata['Builds']
    revision = recipe['commit']
    if not re.fullmatch('[0-9a-f]{40}', revision):
        raise ValueError('Expected a full Git revision')
    spec = git('show', f'{revision}:pubspec.yaml')
    version, code = yaml.safe_load(spec)['version'].split('+')
    tag = 'v' + version
    path, code_re, tag_path, name_re = metadata['UpdateCheckData'].split('|')
    if (path != 'pubspec.yaml' or tag_path or not re.fullmatch(
            metadata['UpdateCheckMode'].removeprefix('Tags '), tag)
            or re.search(code_re, spec)[1] != code or re.search(name_re, tag)[1] != version
            or recipe['versionName'] != version or recipe['versionCode'] != int(code)
            or metadata['CurrentVersion'] != version or metadata['CurrentVersionCode'] != int(code)):
        raise ValueError('Version or update pattern mismatch')
    entry = git('show', f'{revision}:tools/android_verify/build.py')
    flutter = re.search(r"^FLUTTER = '([0-9a-f]{40})'$", entry, re.M)[1]
    if recipe['srclibs'] != ['flutter@' + flutter] or recipe['output'] != 'out/a/unsigned.apk':
        raise ValueError('Verification input or output mismatch')
    if not recipe.get('disable'):
        raise ValueError('This review recipe must stay disabled')
    print(f'{revision} {version}+{code} (disabled)', flush=True)
    return recipe


def linux_build(recipe, work):
    if sys.platform != 'linux' or os.getuid() == 0:
        raise SystemExit('Use an unprivileged Linux user')
    work.mkdir(mode=0o700)
    source = work / 'checkout'
    git('clone', '--quiet', '--no-local', '--no-checkout', str(ROOT), str(source))
    git('-C', str(source), 'checkout', '--quiet', '--detach', recipe['commit'])
    if git('-C', str(source), 'status', '--porcelain'):
        raise ValueError('Expected clean checkout')
    required = ['JAVA_HOME', 'ANDROID_HOME', 'FLUTTER_ROOT', 'GRADLE', 'PUB_CACHE', 'GRADLE_USER_HOME']
    missing = [k for k in required if not os.getenv(k) or not Path(os.environ[k]).is_absolute()
               or not Path(os.environ[k]).exists()]
    if missing:
        raise SystemExit('Missing isolated inputs: ' + ', '.join(missing))
    env = {k: os.environ[k] for k in required + ['PATH']}
    env.update(HOME=str(work), TMPDIR=str(work), ANDROID_USER_HOME=str(work / '.android'))
    subprocess.run([sys.executable, 'tools/android_verify/build.py', 'out', '--single'],
                   cwd=source, env=env, check=True)
    apk = source / recipe['output']
    aapt = Path(env['ANDROID_HOME']) / 'build-tools/36.0.0/aapt'
    badging = subprocess.check_output([aapt, 'dump', 'badging', apk], text=True, env=env)
    check_output(recipe, apk, badging)


def check_output(recipe, apk, badging):
    identity = (f"package: name='{APP}' versionCode='{recipe['versionCode']}' "
                f"versionName='{recipe['versionName']}'")
    if (not badging.startswith(identity)
            or not any(line.rstrip() == "native-code: 'arm64-v8a'" for line in badging.splitlines())):
        raise ValueError('Unexpected package, version or ABI')
    print(identity, 'arm64-v8a', hashlib.sha256(apk.read_bytes()).hexdigest())
    deps = apk.parent / 'source/build/app/outputs/sdk-dependencies/release/sdkDependencies.txt'
    coordinates = [line.split()[0] for line in deps.read_text().splitlines() if line.strip()]
    if not coordinates:
        raise ValueError('Missing SDK dependency evidence')
    with zipfile.ZipFile(apk) as archive:
        names = archive.namelist()
    print(len(coordinates), 'SDK coordinates;', *sorted(n for n in names if n.endswith('.so')))
    flags = [n for n in coordinates + names if re.search(
        r'com[./]google[./](android[./](gms|odml)|firebase|mlkit)[:./]|mlkit|barhopper|play-services-',
        n, re.I)]
    if flags:
        raise SystemExit('Review restricted SDK indicators: ' + ', '.join(flags))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--linux-build', type=Path, metavar='NEW_DIRECTORY')
    args = parser.parse_args()
    recipe = check_recipe()
    if args.linux_build:
        linux_build(recipe, args.linux_build.resolve())
