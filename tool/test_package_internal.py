"""Negative controls for the internal artifact checks."""
import gzip
import unittest

import package_internal as pack


class InternalPackageTest(unittest.TestCase):
    def test_windows_runtime_is_closed(self):
        for extra in ("seekspan.db", "keys.pfx", "runner.pdb", "native_assets.json"):
            with self.subTest(extra=extra), self.assertRaises(ValueError):
                pack.match_set(pack.WINDOWS | {extra}, pack.WINDOWS, "Windows ZIP")
        with self.assertRaises(ValueError):
            pack.match_set(pack.WINDOWS - {"sqlite3.dll"}, pack.WINDOWS, "Windows ZIP")

    def test_payload_checks_do_not_echo_contents(self):
        for marker in (b"SQLite format 3\0", b"-----BEGIN EC PRIVATE KEY-----\n",
                       b"com.seekspan.prep152check"):
            with self.assertRaises(ValueError) as caught:
                pack.check_payload(marker + b"synthetic-content")
            self.assertNotIn("synthetic-content", str(caught.exception))

    def test_stale_or_incomplete_notices_are_rejected(self):
        files = {doc: (pack.ROOT / doc).read_bytes() for doc in pack.DOCS}
        files["NOTICES.Z"] = gzip.compress(b"Flutter")
        with self.assertRaisesRegex(ValueError, "Missing Flutter notices"):
            pack.verify_assets(files.__getitem__)
        files["NOTICES.Z"] = gzip.compress(b"Flutter sqlite3")
        files["THIRD_PARTY_NOTICES.md"] = b"outdated"
        with self.assertRaisesRegex(ValueError, "Stale document"):
            pack.verify_assets(files.__getitem__)
