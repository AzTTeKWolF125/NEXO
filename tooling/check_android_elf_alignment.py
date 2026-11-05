"""Inspect ELF64 LOAD segments inside an APK or AAB without extracting binaries."""
import argparse
import json
import struct
import zipfile


def inspect(path):
    libraries = []
    with zipfile.ZipFile(path) as archive:
        for entry in archive.infolist():
            if '/arm64-v8a/' not in entry.filename or not entry.filename.endswith('.so'):
                continue
            with archive.open(entry) as stream:
                data = stream.read(262144)
            if data[:5] != b'\x7fELF\x02':
                raise ValueError('Not ELF64: ' + entry.filename)
            order = '<' if data[5] == 1 else '>'
            offset = struct.unpack_from(order + 'Q', data, 32)[0]
            size, count = struct.unpack_from(order + 'HH', data, 54)
            segments = []
            for i in range(count):
                fields = struct.unpack_from(order + 'IIQQQQQQ', data, offset + size * i)
                kind, _, file_offset, address, _, _, _, alignment = fields
                if kind == 1:
                    segments.append(dict(alignment=alignment, offset=file_offset,
                                         address=address,
                                         valid=alignment >= 16384 and file_offset % 16384 == address % 16384))
            libraries.append(dict(name=entry.filename, segments=segments,
                                  valid=bool(segments) and all(s['valid'] for s in segments)))
    return dict(artifact=path, libraries=libraries,
                valid=bool(libraries) and all(lib['valid'] for lib in libraries))


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('artifact')
    args = parser.parse_args()
    result = inspect(args.artifact)
    print(json.dumps(result, indent=2))
    raise SystemExit(0 if result['valid'] else 1)
