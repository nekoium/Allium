"""Replay the pinned JNI CMake build with and without the compilation-dir fix."""
import argparse
import json
import os
from pathlib import Path
import subprocess

from compare import digest, elf_sections


def probe(source, output):
    sdk = Path(os.environ['ANDROID_HOME']).resolve()
    ndk = sdk / 'ndk/28.2.13676358'
    tools = sdk / 'cmake/3.22.1/bin'
    cmake = tools / 'cmake'
    ninja = tools / ('ninja.exe' if os.name == 'nt' else 'ninja')
    results = {}
    for mode in ['original', 'mapped']:
        results[mode] = []
        for name in ['a', 'different-path']:
            dest = output / mode / name
            dest.mkdir(parents=True)
            subprocess.run([cmake, '-S', source, '-B', dest, '-GNinja',
                            f'-DCMAKE_MAKE_PROGRAM={ninja}', f'-DANDROID_NDK={ndk}',
                            f'-DCMAKE_TOOLCHAIN_FILE={ndk}/build/cmake/android.toolchain.cmake',
                            '-DCMAKE_BUILD_TYPE=RelWithDebInfo', '-DANDROID_ABI=arm64-v8a',
                            '-DANDROID_PLATFORM=android-21',
                            *(['-DCMAKE_C_FLAGS=-fdebug-compilation-dir=.'] if mode == 'mapped' else [])],
                           check=True)
            subprocess.run([cmake, '--build', dest], check=True)
            data = (dest / 'libdartjni.so').read_bytes()
            sections = elf_sections(data)
            results[mode].append({'sha256': digest(data), 'sections': sections})
    (output / 'probe.json').write_text(json.dumps(results, indent=2) + '\n')
    original, mapped = results['original'], results['mapped']
    ids = [next(s['build_id'] for s in item['sections'] if 'build_id' in s)
           for item in original + mapped]
    text = [next(s['sha256'] for s in item['sections'] if s['name'] == '.text')
            for item in original + mapped]
    return ids[0] != ids[1] and len(set(text)) == 1 and mapped[0] == mapped[1]


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path, help='jni-1.2.1/src from the locked Pub cache')
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    raise SystemExit(0 if probe(args.source.resolve(), args.output.resolve()) else 1)
