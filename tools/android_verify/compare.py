"""Compare complete Android archives and localize differences without rewriting bytes."""
import argparse
from collections import defaultdict
import hashlib
import json
from pathlib import Path
import struct
import zipfile


def digest(data):
    return hashlib.sha256(data).hexdigest()


def elf_sections(data):
    # Android uses little-endian ELF32 or ELF64. Keep unnamed/duplicate sections.
    if data[:4] != b'\x7fELF' or data[5] != 1:
        return []
    if data[4] == 2:
        table, = struct.unpack_from('<Q', data, 40)
        stride, count, strings = struct.unpack_from('<HHH', data, 58)
        layout = '<IIQQQQ'
    else:
        table, = struct.unpack_from('<I', data, 32)
        stride, count, strings = struct.unpack_from('<HHH', data, 46)
        layout = '<IIIIII'
    if not count:
        return []

    def section(i):
        return struct.unpack_from(layout, data, table + i * stride)

    offset, length = section(strings)[-2:]
    names = data[offset:offset + length]
    result = []
    for index in range(count):
        name, kind, _, _, start, size = section(index)
        label = names[name:].split(b'\0')[0].decode('ascii', 'replace')
        payload = data[start:start + size] if kind != 8 else b''  # SHT_NOBITS
        item = {'name': label, 'offset': start, 'size': size, 'sha256': digest(payload)}
        if kind == 7 and payload[12:16] == b'GNU\0' and len(payload) >= 16:
            n, length, tag = struct.unpack_from('<III', payload)
            if n == 4 and tag == 3:
                item['build_id'] = payload[16:16 + length].hex()
        result.append(item)
    return result


def inventory(path):
    data = path.read_bytes()
    result = {'sha256': digest(data), 'bytes': len(data), 'entries': []}
    with zipfile.ZipFile(path) as archive:
        central = archive.start_dir
        result['central_directory_and_trailer'] = digest(data[central:])
        result['comment'] = digest(archive.comment)
        offsets = sorted(i.header_offset for i in archive.infolist()) + [central]
        ends = dict(zip(offsets, offsets[1:]))
        result['prefix'] = digest(data[:offsets[0]])
        for index, info in enumerate(archive.infolist()):
            raw = archive.read(info)
            start = info.header_offset
            name_len, extra_len = struct.unpack_from('<HH', data, start + 26)
            body = start + 30 + name_len + extra_len
            end = body + info.compress_size
            entry = dict(index=index, name=info.filename, sha256=digest(raw),
                         size=info.file_size, crc=info.CRC, method=info.compress_type,
                         compressed_size=info.compress_size, flags=info.flag_bits,
                         time=info.date_time, offset=start, system=info.create_system,
                         creator=info.create_version, extract=info.extract_version,
                         internal=info.internal_attr, external=info.external_attr,
                         extra=digest(info.extra), comment=digest(info.comment),
                         local_header=digest(data[start:body]), compressed=digest(data[body:end]),
                         trailing=digest(data[end:ends[start]]))
            if info.filename.endswith('.so'):
                entry['sections'] = elf_sections(raw)
            result['entries'].append(entry)
    return result


def keyed(entries):
    seen = defaultdict(int)
    for entry in entries:
        name = entry['name']
        seen[name] += 1
        yield (name, seen[name]), entry


def compare(left, right):
    a, b = inventory(left), inventory(right)
    first, second = dict(keyed(a['entries'])), dict(keyed(b['entries']))
    changes = []
    for key in sorted(first.keys() | second.keys()):
        x, y = first.get(key), second.get(key)
        if x == y:
            continue
        fields = (['added'] if not x else ['removed'] if not y else
                  sorted(k for k in x.keys() | y.keys() if x.get(k) != y.get(k)))
        changes.append({'name': key[0], 'occurrence': key[1], 'fields': fields})
    return {'identical': a['sha256'] == b['sha256'], 'changes': changes, 'left': a, 'right': b}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('left', type=Path)
    parser.add_argument('right', type=Path)
    parser.add_argument('report', type=Path)
    args = parser.parse_args()
    report = compare(args.left, args.right)
    args.report.write_text(json.dumps(report, indent=2) + '\n', encoding='utf8')
    print(report['left']['sha256'], report['right']['sha256'], len(report['changes']), 'entry changes')
    raise SystemExit(0 if report['identical'] else 1)
