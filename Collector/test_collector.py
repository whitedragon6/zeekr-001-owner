"""Exercise the local collector in a temporary workspace with no account or network."""
from copy import deepcopy
import io
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

import collector


class FakeVault:
    class VaultError(Exception):
        pass

    def __init__(self):
        self.item = None

    def load(self):
        return deepcopy(self.item)

    def save(self, value):
        self.item = deepcopy(value)

    def delete(self):
        self.item = None


class FakeSource:
    class LoginRequired(Exception):
        pass

    class TemporaryError(Exception):
        pass

    def __init__(self):
        self.now = 1_800_000_000_000
        self.vehicle = "test-car-A"
        self.logins = self.reads = 0
        self.fail = None
        self.return_vehicle = self.mutate_vehicle = None
        self.row = dict(at=self.now-1000, battery_pct=60, range_km=243, odometer_km=901,
                        tyres_kpa=[244,245,246,247], cabin_c=21.25, other="not-for-export")

    async def login(self):
        self.logins += 1
        return dict(vehicle=self.vehicle, revision=0)

    async def read(self, session):
        self.reads += 1
        session["revision"] += 1
        if self.mutate_vehicle:
            session["vehicle"] = self.mutate_vehicle
        if self.fail:
            raise self.fail("private-test-message")
        return dict(session,vehicle=self.return_vehicle or session["vehicle"]), dict(
            {"checked": self.now}, **self.row)


class TestCollector(unittest.TestCase):
    def setUp(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        drive = root / "simulated-drive"
        drive.mkdir()
        self.feed = drive / "simulated-share" / "feed.json"
        self.source, self.vault = FakeSource(), FakeVault()
        self.enterContext(patch.multiple(collector, HOME=root, DRIVE=drive, FEED=self.feed,
                                         ROOT=root/"job", now_ms=lambda: self.source.now))
        self.enterContext(patch.dict(sys.modules, source=self.source, vault=self.vault))

    def call(self, cmd, expected=0):
        terminal=io.StringIO()
        terminal.isatty=lambda: True
        with patch.multiple(sys, stdin=terminal, stdout=terminal, stderr=terminal,
                            argv=["collector.py",cmd]), patch.object(collector.os,"umask"):
            code=collector.main()
        self.assertEqual(code, expected, cmd)
        text=terminal.getvalue()
        for secret in ["private-test-message","test-car-A","test-car-B","not-for-export"]:
            self.assertNotIn(secret,text)
        return text

    def packet(self):
        return collector.existing(self.vault.load())

    def due(self):
        self.source.now=max(self.source.now,collector.state()["next"])

    def test_setup_status_and_duplicate_refresh(self):
        self.call("status")
        self.call("setup")
        self.assertEqual((self.source.logins,self.source.reads),(1,1))
        self.assertEqual(collector.state()["next"]-self.source.now,290000)
        self.call("setup")
        self.call("poll")
        self.assertEqual((self.source.logins,self.source.reads),(1,1))
        self.due()
        self.source.row.update(range_km=None, odometer_km=None, cabin_c=None, tyres_kpa=[245]*3)
        self.call("poll")
        pkt=self.packet()
        self.assertEqual(pkt["readings"],[dict(at=self.source.row["at"],checked=self.source.now,
                                               battery_pct=60,range_km=243,odometer_km=901)])
        self.assertEqual(pkt["details"],dict(cabin_c=None,tyres_kpa=None))
        self.assertEqual(pkt["issued"],self.source.now)
        self.assertEqual(self.vault.item["session"]["revision"],2)
        status=self.call("status")
        self.assertIn("车辆上报",status)
        self.assertIn("缓存条数 1",status)
        self.assertEqual(self.source.reads,2)

    def test_history_only_uses_five_fields_and_stale_has_no_fast_poll(self):
        self.call("setup")
        self.assertEqual(self.packet()["details"],dict(tyres_kpa=[244,245,246,247],cabin_c=21.25))
        self.due()
        self.source.row.update(at=self.source.now-1000,battery_pct=59)
        self.call("poll")
        self.assertEqual(collector.state()["next"]-self.source.now,110000)
        self.source.now+=3_600_000
        self.source.row.update(at=self.source.now-2_000_000,battery_pct=58)
        self.call("poll")
        self.assertEqual(collector.state()["next"]-self.source.now,290000)
        pkt=self.packet()
        self.assertEqual(len(pkt["readings"]),3)
        self.assertEqual(pkt["readings"][-1]["at"],self.source.now-2_000_000)
        for row in pkt["readings"]:
            self.assertEqual(set(row),{"at","checked","battery_pct","odometer_km","range_km"})
        self.assertNotIn("test-car-A",str(pkt))
        self.assertNotIn("not-for-export",str(pkt))

    def test_old_conflicting_and_invalid_records_cannot_overwrite(self):
        self.call("setup")
        original=self.feed.read_bytes()
        t=self.source.row["at"]
        for changes in [dict(at=t-1),dict(at=t+1,checked=t+1),dict(battery_pct=61),
                        dict(at=9_999_999_999_999),dict(battery_pct=True),dict(range_km=-1)]:
            self.due()
            with self.subTest(changes=changes),patch.dict(self.source.row,changes):
                self.call("poll",1)
                self.assertEqual(self.feed.read_bytes(),original)
                self.assertEqual(collector.state()["next"]-self.source.now,1_800_000)

    def test_backoff_and_token_rotation_after_failure(self):
        self.call("setup")
        previous=self.feed.read_bytes()
        for error in (self.source.TemporaryError,TimeoutError):
            self.due()
            self.source.fail=error
            before=self.source.reads
            self.call("poll")
            self.assertEqual(collector.state()["next"]-self.source.now,1_800_000)
            self.assertNotIn("private-test-message",str(collector.state()))
            self.assertEqual(self.vault.item["session"]["revision"],before+1)
            self.source.now+=1_799_999
            self.call("poll")
            self.assertEqual(self.source.reads,before+1)
            self.assertEqual(previous,self.feed.read_bytes())
        self.source.fail=None
        self.due()
        self.call("poll")
        self.assertEqual(self.packet()["issued"],self.source.now)

    def test_auth_pause_relogin_and_change_of_vehicle(self):
        self.call("setup")
        previous=self.feed.read_bytes()
        self.due()
        self.source.fail=self.source.LoginRequired
        self.call("poll")
        self.assertTrue(collector.state()["paused"])
        self.source.now+=86_400_000
        self.call("poll")
        self.assertEqual(self.source.reads,2)
        self.source.fail=None
        self.source.vehicle="test-car-B"
        self.call("setup",1)
        self.assertEqual(self.vault.item["session"]["vehicle"],"test-car-A")
        self.assertEqual(previous,self.feed.read_bytes())
        self.source.vehicle="test-car-A"
        self.call("setup")
        self.assertFalse(collector.state()["paused"])

    def test_unexpected_vehicle_in_returned_session(self):
        self.call("setup")
        previous=self.feed.read_bytes()
        self.due()
        self.source.return_vehicle="test-car-B"
        self.call("poll",1)
        self.assertEqual(self.feed.read_bytes(),previous)
        self.assertEqual(self.vault.item["session"]["vehicle"],"test-car-A")

    def test_mutated_input_vehicle_not_saved_even_if_return_value_matches(self):
        self.call("setup")
        saved, feed = self.vault.load(), self.feed.read_bytes()
        self.source.mutate_vehicle = "test-car-B"
        for returned in ("test-car-B", "test-car-A"):
            with self.subTest(returned=returned):
                self.due()
                self.source.return_vehicle = returned
                self.call("poll", 1)
                self.assertEqual(self.vault.item, saved)
                self.assertEqual(self.feed.read_bytes(), feed)

    def test_mutated_input_vehicle_not_saved_on_exception(self):
        self.call("setup")
        saved, feed = self.vault.load(), self.feed.read_bytes()
        self.source.mutate_vehicle = "test-car-B"
        for error in (self.source.TemporaryError, self.source.LoginRequired):
            with self.subTest(error=error):
                self.due()
                self.source.fail = error
                self.call("poll")
                self.assertEqual(self.vault.item, saved)
                self.assertEqual(self.feed.read_bytes(), feed)

    def test_removed_or_corrupt_feed_stops_read(self):
        self.call("setup")
        self.feed.unlink()
        self.due()
        self.call("poll",1)
        self.assertFalse(self.feed.exists())
        self.feed.write_bytes(b"unreadable")
        self.due()
        self.call("poll",1)
        self.assertEqual(self.feed.read_bytes(),b"unreadable")
        self.assertEqual(self.source.reads,1)

    def test_history_limit_and_replacement_of_same_report(self):
        with patch.object(collector,"LIMIT",3):
            self.call("setup")
            for _ in range(4):
                self.due()
                self.source.row.update(at=self.source.now-100, battery_pct=self.source.row["battery_pct"]-1)
                self.call("poll")
            self.due()
            self.call("poll")
            self.assertEqual([r["battery_pct"] for r in self.packet()["readings"]],[58,57,56])

    def test_other_owner_or_wrong_code_cannot_overwrite_or_delete(self):
        self.call("setup")
        first=self.vault.load()
        previous=self.feed.read_bytes()
        self.vault.item=None
        self.source.vehicle="test-car-B"
        self.call("setup",1)
        self.assertEqual(self.source.logins,1)
        self.assertIsNone(self.vault.item)
        self.vault.item=dict(first,key="01"*32)
        with self.assertRaises(collector.Problem):
            self.packet()
        self.call("logout")
        self.assertEqual(self.feed.read_bytes(),previous)
        self.assertIsNone(self.vault.item)

    def test_rotation_and_revocation(self):
        self.call("setup")
        first=self.vault.load()
        original=self.packet()
        self.call("rotate")
        self.assertNotEqual(self.vault.item["key"],first["key"])
        self.assertEqual(self.packet(),original)
        with self.assertRaises(collector.Problem):
            collector.existing(first)
        self.call("logout")
        self.assertFalse(self.feed.exists())
        self.assertIsNone(self.vault.item)
        self.assertFalse(collector.state())
        self.assertEqual(self.source.reads,1)

    def test_failed_rotation_restores_original_profile(self):
        self.call("setup")
        first=self.vault.load()
        original=self.feed.read_bytes()
        with patch.object(collector,"write",side_effect=OSError("private-test-message")):
            self.call("rotate",1)
        self.assertEqual(self.vault.item,first)
        self.assertEqual(self.feed.read_bytes(),original)
        self.assertIsNotNone(self.packet())


if __name__ == "__main__":
    unittest.main()
