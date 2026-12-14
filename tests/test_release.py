"""Offline release checks. No GitHub token, device, SDK or real signing key."""
import hashlib
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from ci import publish, release


class ReleaseTests(unittest.TestCase):
    def test_parse(self):
        v = release.parse_version("name: pocket\nversion: 0.2.10+500 # build 500\n")
        self.assertEqual((v.tag, v.apk, v.code), ("v0.2.10", "Phanthy-Pocket-0.2.10-arm64.apk", 500))
        for bad in ("1.2.3", "01.2.3+4", "1.2.3+0", "1.2.3+2100000001", "1.2.3+5; cmd",
                    "1.2.3+4\nversion: 1.2.4+5", "1.2.3+5-beta"):
            with self.subTest(value=bad), self.assertRaises(ValueError):
                release.parse_version("version: " + bad)

    def test_push_retry_and_regression(self):
        old = release.Version("0.1.9", 10)
        new = release.Version("0.1.10", 11)
        self.assertTrue(release.should_build(new, old, old))
        self.assertTrue(release.should_build(new, None, old))
        self.assertTrue(release.should_build(old, None, None))
        self.assertFalse(release.should_build(new, new, old))
        self.assertFalse(release.should_build(new, None, new))
        self.assertFalse(release.should_build(new, old, new))
        for invalid in (release.Version("0.1.10", 10), release.Version("0.1.8", 11),
                        release.Version("0.1.9", 11)):
            with self.assertRaises(ValueError):
                release.should_build(invalid, old, old)

    def test_checksums_and_server_inventory(self):
        with tempfile.TemporaryDirectory() as temp:
            folder = Path(temp)
            sums = []
            for name in publish.FILES[:-1]:
                (folder / name).write_bytes(name.encode())
                sums.append(hashlib.sha256(name.encode()).hexdigest() + "  " + name)
            (folder / "SHA256SUMS.txt").write_text("\n".join(sums) + "\n", encoding="ascii")
            expected = publish.inventory(folder)
            assets = [dict(name=k, size=v[0], digest=v[1], state="uploaded") for k, v in expected.items()]
            publish.check_assets(dict(assets=assets), expected)
            for broken in (assets[:-1], assets + assets[:1], [dict(assets[0], state="starter")] + assets[1:],
                           [dict(assets[0], digest="wrong")] + assets[1:]):
                with self.assertRaises(ValueError):
                    publish.check_assets(dict(assets=broken), expected)
            (folder / publish.CURRENT.apk).write_bytes(b"corrupt")
            with self.assertRaises(ValueError):
                publish.inventory(folder)

    @patch.dict(os.environ, {"GITHUB_REPOSITORY": "test/fixture", "GITHUB_SHA": "a"*40,
                             "GITHUB_REF": "refs/heads/main", "GITHUB_RUN_ID": "1", "CERT": "0"*64})
    def test_published_and_foreign_drafts_are_never_replaced(self):
        for draft in (False, True):
            existing = dict(draft=draft, tag_name=publish.CURRENT.tag, target_commitish="b"*40)
            with patch.object(publish, "inventory", return_value={}), \
                 patch.object(publish, "gh", return_value=json.dumps([[existing]])) as gh, \
                 patch.object(publish, "api") as api:
                if draft:
                    with self.assertRaises(ValueError):
                        publish.publish()
                else:
                    publish.publish()
                self.assertEqual(gh.call_count, 1)
                api.assert_not_called()

    @patch.dict(os.environ, {"GITHUB_REF": "refs/heads/feature", "GITHUB_SHA": "a"*40,
                             "GITHUB_REPOSITORY": "test/fixture"})
    def test_non_main_is_rejected(self):
        with patch.object(publish, "gh") as gh, self.assertRaises(ValueError):
            publish.publish()
        gh.assert_not_called()


if __name__ == "__main__":
    unittest.main()
