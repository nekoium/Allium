"""Validate the pinned AGP 9.3.1 textproto and #49's normalized Maven rows."""
import argparse
import codecs
from pathlib import Path
import re

HEADER = ('# List of SDK dependencies of this app, this information is also included in an encrypted form in the APK.\n'
          '# For more information visit: https://d.android.com/r/tools/dependency-metadata\n\n')
NAME = r'[A-Za-z0-9_]+(?:[.-][A-Za-z0-9_]+)*'
VERSION = r'[0-9][A-Za-z0-9]*(?:[._+-][A-Za-z0-9]+)*'
ROW = re.compile(rf'({NAME}:{NAME}:{VERSION}) ([0-9a-f]{{64}}|-)')
# Java TextFormat escapes byte strings with printable ASCII, named escapes
# or three octal digits. Do not evaluate arbitrary Python string expressions.
BYTE = r'''(?:[\x20-\x21\x23-\x5b\x5d-\x7e]|\\(?:[abfnrtv"'\\]|[0-3][0-7]{2}))'''
LIBRARY = re.compile(
    r'library \{\n  maven_library \{\n'
    rf'    groupId: "({NAME})"\n    artifactId: "({NAME})"\n    version: "({VERSION})"\n'
    r'  \}\n(?:  digests \{\n    sha256: "(' + BYTE + r'{32})"\n  \}\n)?'
    r'  repo_index \{\n(?:    value: ([0-9]+)\n)?  \}\n\}\n'
)
GRAPH = re.compile(r'library_dependencies \{\n(?:  library_index: [0-9]+\n)?'
                   r'(?:  library_dep_index: [0-9]+\n)+\}\n')
MODULE = re.compile(r'module_dependencies \{\n  module_name: "base"\n'
                    r'(?:  dependency_index: [0-9]+\n)+\}\n')
REPO = re.compile(r'repositories \{\n  maven_repo \{\n    url: "https://[^"\s]+"\n  \}\n\}\n')


def raw_rows(text):
    # Consume every block in sequence, including the graph and repository tail.
    # Never search past unparsed text for the next valid library.
    if not text.startswith(HEADER):
        raise ValueError('Invalid SDK dependency evidence: unknown header')
    position = len(HEADER)
    rows, repos = [], []
    while match := LIBRARY.match(text, position):
        group, artifact, version, raw, repo = match.groups()
        digest = codecs.escape_decode(raw.encode('ascii'))[0].hex() if raw else '-'
        rows.append((f'{group}:{artifact}:{version}', digest))
        repos.append(int(repo or '0'))
        position = match.end()
    graph_start = position
    while match := GRAPH.match(text, position):
        position = match.end()
    module = MODULE.match(text, position)
    if not rows or not module:
        raise ValueError('Invalid SDK dependency evidence: incomplete library or module data')
    position = module.end()
    indexes = re.findall(r'_index: ([0-9]+)', text[graph_start:position])
    if any(int(index) >= len(rows) for index in indexes):
        raise ValueError('Invalid SDK dependency evidence: unknown library index')
    count = 0
    while match := REPO.match(text, position):
        count += 1
        position = match.end()
    if position != len(text) or max(repos) >= count:
        raise ValueError('Invalid SDK dependency evidence: repository data or trailing content')
    return rows


def sdk_rows(report):
    text = report.read_text(encoding='utf-8')
    if text.startswith(HEADER):
        return raw_rows(text)
    if not text:
        raise ValueError('Missing SDK dependency evidence')
    rows = []
    for number, row in enumerate(text.removesuffix('\n').split('\n'), 1):
        match = ROW.fullmatch(row)
        if not match:
            raise ValueError(f'Invalid SDK dependency evidence at line {number}')
        rows.append(match.groups())
    return rows


def sdk_coordinates(report):
    return [coordinate for coordinate, _ in sdk_rows(report)]


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('report', type=Path)
    for coordinate, digest in sorted(sdk_rows(parser.parse_args().report)):
        print(coordinate, digest)
