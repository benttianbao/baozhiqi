"""只使用内存样本验证离线备份检查器。"""
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
from runpy import run_path
import unittest

module = run_path(str(Path(__file__).with_name('check-local-backup.py')))
verify = module['verify']


def block(raw):
    return len(raw).to_bytes(4, 'big') + sha256(raw).digest() + raw


def build(indices=()):
    rows = {name: [] for name in module['TABLES']}
    rows['product'].append({'photos': json.dumps(indices)})
    return b'BZQ-7.1\n' + block(json.dumps(rows).encode())


class LocalBackup(unittest.TestCase):
    def test_empty_and_photo(self):
        self.assertEqual(verify(BytesIO(build())), (14, 0, 0, 0))
        self.assertEqual(verify(BytesIO(build([0]) + block(b'\xff\xd8\xff\xd9'))), (14, 0, 0, 1))

    def test_incomplete_and_corrupt(self):
        for raw in [b'', build()[:-1], build() + b'!', build([0]), build([1]),
                    build([0]) + block(b'broken'), build()[:-1] + b'!']:
            with self.assertRaises(ValueError):
                verify(BytesIO(raw))


if __name__ == '__main__':
    unittest.main()
