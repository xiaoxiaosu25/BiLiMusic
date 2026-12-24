"""Generate BiLiMusic TSV tables from the documented OpenCC source snapshot."""

import argparse
import gzip
from pathlib import Path


REVISION = '025f371dc76b598d77384fbdab90c937471844d8'  # OpenCC 1.4.2
TABLES = {
    's2t': ('STCharacters.txt', 'STPhrases.txt'),
    't2s': ('TSCharacters.txt', 'TSPhrases.txt'),
}
TRADITIONAL_LYRIC_FORMS = str.maketrans({'喫': '吃', '麪': '麵', '裏': '裡'})


def read_dictionary(file):
    entries = {}
    lines = file.read_text(encoding='utf-8').splitlines()
    if '# License: Apache-2.0 (see LICENSE)' not in lines:
        raise ValueError(f'Missing OpenCC license header in {file.name}')
    for row in lines:
        if not row or row.startswith('#'):
            continue
        key, values = row.split('\t', 1)
        candidates = values.split()
        if not key or not candidates or key in entries:
            raise ValueError(f'Invalid or repeated key in {file.name}')
        entries[key] = candidates[0]
    return entries


def write_table(output, direction, names, dictionaries):
    entries = read_dictionary(dictionaries / names[0])
    entries.update(read_dictionary(dictionaries / names[1]))
    if direction == 's2t':
        entries = {key: value.translate(TRADITIONAL_LYRIC_FORMS) for key, value in entries.items()}
    header = (
        '# SPDX-License-Identifier: Apache-2.0\n'
        f'# OpenCC 1.4.2 {REVISION}, {" and ".join(names)}\n'
        '# Modified by BiLiMusic: first-candidate TSV, phrase priority, gzip; see OPENCC-NOTICE.md.\n'
    )
    rows = ''.join(f'{key}\t{entries[key]}\n' for key in sorted(entries))
    with (output / f'{direction}.tsv.gz').open('xb') as file:
        with gzip.GzipFile(filename='', mode='wb', fileobj=file, mtime=0) as stream:
            stream.write((header + rows).encode('utf-8'))
    return len(entries)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path, help='Unmodified OpenCC 1.4.2 source directory')
    parser.add_argument('output', type=Path, help='New directory for generated tables')
    args = parser.parse_args()
    license_text = (args.source / 'LICENSE').read_bytes()
    if b'Apache License' not in license_text or b'Version 2.0' not in license_text:
        raise ValueError('Expected the OpenCC Apache-2.0 license')
    authors = (args.source / 'AUTHORS').read_bytes()
    args.output.mkdir()
    for direction, names in TABLES.items():
        count = write_table(args.output, direction, names, args.source / 'data' / 'dictionary')
        print(f'{direction}: {count} rows')
    (args.output / 'OpenCC-1.4.2.txt').write_bytes(license_text)
    (args.output / 'OpenCC-1.4.2-AUTHORS.txt').write_bytes(authors)


if __name__ == '__main__':
    main()
