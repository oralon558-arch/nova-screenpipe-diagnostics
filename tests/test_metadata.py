import datetime as dt
from contextlib import closing
import hashlib
import sqlite3
import tempfile
import unittest
from pathlib import Path

from screenpipe_metadata import run


class MetadataTest(unittest.TestCase):
    def make_db(self, root, segment, rows):
        folder = root / segment
        folder.mkdir()
        database = folder / 'index.sqlite'
        with closing(sqlite3.connect(database)) as con:
            con.execute('CREATE TABLE frames (id INTEGER PRIMARY KEY, timestamp TEXT, secret TEXT)')
            con.executemany('INSERT INTO frames VALUES (?, ?, ?)', rows)
            con.commit()
        return database

    def test_missing_storage(self):
        with tempfile.TemporaryDirectory() as tmp:
            self.assertEqual(run(Path(tmp) / 'missing')['Status'], 'NO_STORAGE')

    def test_newest_segment_and_readonly(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            now = dt.datetime.now(dt.timezone.utc)
            old = self.make_db(root, 'a', [(1, (now-dt.timedelta(hours=1)).isoformat(), 'synthetic private text')])
            new = self.make_db(root, 'b', [(7, now.isoformat(), 'synthetic private text')])
            hashes = {p: hashlib.sha256(p.read_bytes()).hexdigest() for p in (old, new)}
            result = run(root)
            self.assertEqual(result['Status'], 'CHECKED')
            self.assertEqual(result['LastPersistedFrameId'], 7)
            self.assertTrue(result['PersistedWithin10Minutes'])
            self.assertNotIn('synthetic private text', str(result))
            for p, digest in hashes.items():
                self.assertEqual(hashlib.sha256(p.read_bytes()).hexdigest(), digest)

    def test_partial_scan(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            now = dt.datetime.now(dt.timezone.utc)
            self.make_db(root, 'good', [(1, now.isoformat(), '')])
            self.make_db(root, 'bad', [(1, 'not-a-timestamp', '')])
            result = run(root)
            self.assertEqual(result['Status'], 'CHECKED_PARTIAL')
            self.assertEqual(result['Errors'], 1)


if __name__ == '__main__':
    unittest.main()
