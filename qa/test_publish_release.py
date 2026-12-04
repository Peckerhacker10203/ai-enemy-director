"""Check stable publication, recovery and previous-release protection without network access."""

from hashlib import sha256
from importlib.util import module_from_spec, spec_from_file_location
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

spec = spec_from_file_location("publisher", Path(__file__).resolve().parents[1] / "packaging/publish_release.py")
publisher = module_from_spec(spec)
spec.loader.exec_module(publisher)


class PublicationTests(unittest.TestCase):
    def setUp(self):
        self.directory = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.sha = "a" * 40
        self.tag = "v0.8.2"
        self.existing_tag = None
        self.records = []
        self.commands = []
        self.public_latest = self.tag
        self.corrupt_uploaded_asset = False
        self.changelog = "---" * 20 + "\nVersion: 0.8.2\nDate: 2026-11-28\n  Graphics:\n    - New artwork.\n"
        sums = []
        for name in ("factorio-enemy-director_0.8.2.zip", "factorio-enemy-director-host_0.8.2.zip"):
            data = name.encode()
            (self.directory / name).write_bytes(data)
            sums.append(f"{sha256(data).hexdigest()}  {name}")
        (self.directory / "SHA256SUMS.txt").write_text("\n".join(sums))
        self.names = sorted(p.name for p in self.directory.iterdir())

        self.enterContext(patch.object(publisher, "gh", self.github))
        self.enterContext(patch.object(publisher, "tag_commit", lambda repo, tag: self.existing_tag))
        self.enterContext(patch.object(publisher, "download", self.download))

    def github(self, *args):
        if args[:2] == ("api", "--paginate"):
            return json.dumps([self.records])
        self.commands.append(args)
        if args[:3] == ("api", "--method", "POST"):
            self.existing_tag = self.sha
        elif args[:2] == ("release", "create"):
            self.record(self.tag, draft=True)
            self.records[-1]["assets"].clear()
        elif args[:2] == ("release", "upload"):
            target = next(r for r in self.records if r["tag_name"] == self.tag)
            for name in args[5:]:
                asset = self.asset(Path(name).name)
                if self.corrupt_uploaded_asset:
                    asset["size"] = -1
                target["assets"].append(asset)
        return ""

    def download(self, url):
        if url.endswith("/latest"):
            return json.dumps({"tag_name": self.public_latest}).encode()
        return (self.directory / url.rsplit("/", 1)[-1]).read_bytes()

    def asset(self, name):
        data = (self.directory / name).read_bytes()
        return dict(name=name, digest="sha256:" + sha256(data).hexdigest(), size=len(data), state="uploaded")

    def record(self, tag, draft=False):
        self.records.append(dict(tag_name=tag, draft=draft, prerelease=False,
                                 assets=[self.asset(name) for name in self.names]))

    def publish(self):
        publisher.publish("owner/repo", self.sha, self.tag[1:], self.directory, self.changelog)

    def test_new_release_becomes_latest_after_upload(self):
        self.record("v0.8.1")
        self.publish()
        self.assertEqual([c[:2] for c in self.commands],
                         [("api", "--method"), ("release", "create"), ("release", "upload"), ("release", "edit")])
        self.assertIn(f"sha={self.sha}", self.commands[0])
        self.assertIn("--draft", self.commands[1])
        self.assertIn("--latest=true", self.commands[-1])

    def test_legacy_track_never_claims_latest(self):
        publisher.publish("owner/repo", self.sha, self.tag[1:], self.directory,
                          self.changelog, series="2.0", minimum="2.0.77")
        self.assertIn("--latest=false", self.commands[-1])
        self.assertIn("AI Enemy Director 0.8.2 — Factorio 2.0.77 (Legacy)", self.commands[1])

    def test_release_title_uses_the_mod_display_name(self):
        publisher.publish("owner/repo", self.sha, self.tag[1:], self.directory,
                          self.changelog, display_name="AI Enemy Director (WIP)")
        command = next(cmd for cmd in self.commands if cmd[:2] == ("release", "create"))
        self.assertEqual(command[command.index("--title") + 1],
                         "AI Enemy Director (WIP) " + self.tag[1:] + " — Factorio 2.1.25")

    def test_select_notes_for_the_requested_series(self):
        other = self.changelog.replace("0.8.2", "0.8.3").replace("New artwork.", "Other build.")
        section = publisher.notes("owner/repo", "0.8.2", other + self.changelog)
        self.assertIn("New artwork.", section)
        self.assertNotIn("Other build.", section)

    def test_notes_keep_changelog_categories_as_headings(self):
        entry = ("---" * 20 + "\nVersion: 0.8.2\nDate: 2026-11-28\n  Major Features:\n    - Scouts.\n"
                 "    - Raids.\n  Bugfixes:\n    - Fixed arrival.\n")
        for newline in ("\n", "\r\n"):
            with self.subTest(newline=repr(newline)):
                section = publisher.notes("owner/repo", "0.8.2", entry.replace("\n", newline))
                self.assertTrue(section.startswith(
                    "### Major Features\n\n- Scouts.\n- Raids.\n\n### Bugfixes\n\n- Fixed arrival.\n\n**Joining"), section)

    def test_notes_keep_the_whole_text_of_an_item_of_several_lines(self):
        entry = ("---" * 20 + "\nVersion: 0.8.2\nDate: 2026-11-28\n  Features:\n    - Scouts that\n      go home\n"
                 "      again.\n    - Waves.\n")
        for newline in ("\n", "\r\n"):
            with self.subTest(newline=repr(newline)):
                section = publisher.notes("owner/repo", "0.8.2", entry.replace("\n", newline))
                self.assertTrue(section.startswith("### Features\n\n- Scouts that go home again.\n- Waves.\n\n"), section)

    def test_notes_reject_items_outside_a_category_and_empty_categories(self):
        head = "---" * 20 + "\nVersion: 0.8.2\nDate: 2026-11-28\n"
        with self.assertRaisesRegex(ValueError, "follow a category"):
            publisher.notes("owner/repo", "0.8.2", head + "    - Stray item.\n  Graphics:\n    - New artwork.\n")
        with self.assertRaisesRegex(ValueError, "category must contain"):
            publisher.notes("owner/repo", "0.8.2", head + "  Graphics:\n  Bugfixes:\n    - Fixed arrival.\n")
        with self.assertRaisesRegex(ValueError, "at least one changelog item"):
            publisher.notes("owner/repo", "0.8.2", head)

    def test_interrupted_draft_can_resume(self):
        self.existing_tag = self.sha
        self.record(self.tag, draft=True)
        self.records[0]["assets"].pop()
        self.publish()
        self.assertEqual([c[:2] for c in self.commands], [("release", "upload"), ("release", "edit")])
        self.assertEqual(len(self.commands[0][5:]), 1)

    def test_corrupt_uploaded_draft_is_never_published(self):
        self.corrupt_uploaded_asset = True
        with self.assertRaisesRegex(ValueError, "Conflicting draft asset"):
            self.publish()
        self.assertFalse(any(c[:2] == ("release", "edit") for c in self.commands))

    def test_published_version_is_verified_without_mutation(self):
        self.existing_tag = self.sha
        self.record(self.tag)
        self.publish()
        self.assertFalse(self.commands)

    def test_older_retry_does_not_replace_a_newer_latest(self):
        self.record("v0.10.0")
        self.public_latest = "v0.10.0"
        self.publish()
        self.assertIn("--latest=false", self.commands[-1])

    def test_mismatched_tag_stops_before_changes(self):
        self.existing_tag = "b" * 40
        with self.assertRaisesRegex(ValueError, "another commit"):
            self.publish()
        self.assertFalse(self.commands)

    def test_hash_mismatch_stops_before_changes(self):
        (self.directory / self.names[-1]).write_bytes(b"changed")
        with self.assertRaisesRegex(ValueError, "SHA256SUMS"):
            self.publish()
        self.assertFalse(self.commands)

    def test_incomplete_published_release_is_reported(self):
        self.existing_tag = self.sha
        self.record(self.tag)
        self.records[0]["assets"].pop()
        with self.assertRaisesRegex(ValueError, "Missing public assets"):
            self.publish()
        self.assertFalse(self.commands)

    def test_public_artifact_mismatch_is_reported(self):
        self.existing_tag = self.sha
        self.record(self.tag)
        with patch.object(publisher, "download", return_value=b"unexpected content"):
            with self.assertRaisesRegex(ValueError, "Public download differs"):
                self.publish()
        self.assertFalse(self.commands)

    def test_latest_propagation_is_retried(self):
        self.existing_tag = self.sha
        self.record(self.tag)
        latest = iter(["v0.8.1", self.tag])
        def delayed(url):
            if url.endswith("/latest"):
                return json.dumps({"tag_name": next(latest)}).encode()
            return self.download(url)
        with patch.object(publisher, "download", delayed), patch.object(publisher.time, "sleep") as wait:
            self.publish()
        wait.assert_called_once()
