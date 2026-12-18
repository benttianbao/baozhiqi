"""离线核对 BZQ 7.1 数据块，输出不含业务字段和路径。"""
from hashlib import sha256
from pathlib import Path
import json
import sys

TABLES = set("space rule pref setting node saved product lot movement boundary crossing audit counted daily_stat".split())


def block(stream, limit):
    header = stream.read(36)
    size = int.from_bytes(header[:4], 'big')
    if len(header) != 36 or not 0 < size <= limit * 1024 * 1024:
        raise ValueError('invalid block length')
    contents = stream.read(size)
    if len(contents) != size or sha256(contents).digest() != header[4:]:
        raise ValueError('block checksum mismatch')
    return contents


def verify(stream):
    if stream.read(8) != b'BZQ-7.1\n':
        raise ValueError('unsupported version')
    data = json.loads(block(stream, 64))
    if set(data) != TABLES or not all(isinstance(rows, list) for rows in data.values()):
        raise ValueError('unexpected tables')
    images = 0
    for product in data['product']:
        indices = json.loads(product['photos'])
        if not isinstance(indices, list):
            raise ValueError('invalid image list')
        for index in indices:
            if type(index) is not int or index != images:
                raise ValueError('invalid image index')
            photo = block(stream, 16)
            if not (photo.startswith(b'\xff\xd8') and photo.endswith(b'\xff\xd9')):
                raise ValueError('invalid jpeg')
            images += 1
    if stream.read(1):
        raise ValueError('unexpected trailing data')
    return len(data), len(data['lot']), len(data['movement']), images


if __name__ == '__main__':
    if not sys.argv[1:]:
        sys.exit('Usage: python tools/check-local-backup.py file.bzq [...]')
    for number, name in enumerate(sys.argv[1:], 1):
        try:
            with Path(name).open('rb') as file:
                tables, lots, moves, photos = verify(file)
        except (OSError, ValueError, KeyError, TypeError):
            sys.exit(f'FAIL backup #{number}')
        print(f'PASS backup #{number} tables={tables} rows={lots} movements={moves} photos={photos}')
