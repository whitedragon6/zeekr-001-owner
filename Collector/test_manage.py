"""Offline tests. No installed launch agent, Keychain, network or vehicle access."""
import io
import os
import plistlib
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import Mock, patch

import manage
import vault


class ManagerTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        base = Path(temp.name) / "独立 模拟"
        self.path = base / "Application Support/ZeekrOwnerJournal"
        self.agent = base / "LaunchAgents" / (manage.LABEL + ".plist")
        self.source = base / "资料"
        self.source.mkdir(parents=True)
        for name in (*manage.FILES, "ignore.py"):
            (self.source / name).write_text(name)
        self.enterContext(patch.multiple(manage, SOURCE=self.source, ROOT=self.path, AGENTS=self.agent.parent))
        self.active = False
        self.calls = []
        self.fail = ""
        self.enterContext(patch.object(subprocess, "run", self.fake))
        self.enterContext(patch.object(vault.c, "CDLL", side_effect=AssertionError("No Keychain")))
        self.terminal = io.StringIO()
        self.terminal.isatty = lambda: True
        self.enterContext(patch.multiple(manage.sys, stdin=self.terminal, stdout=self.terminal, stderr=self.terminal))

    def fake(self, args, **kwargs):
        self.calls.append(args)
        result = 0
        if args[0] == "/bin/launchctl":
            self.assertIn(manage.LABEL, args[-1])
            self.assertEqual(kwargs["stdout"], subprocess.DEVNULL)
            if args[1] == "print":
                result = 0 if self.active else 113
            elif args[1] == "bootstrap":
                self.assertTrue(self.agent.is_file())
                self.active = True
            elif args[1] == "bootout":
                self.active = False
            else:
                self.failTest(args)
        elif "venv" in args:
            (self.path / ".venv/bin").mkdir(parents=True, exist_ok=True)
            (self.path / ".venv/bin/python").touch()
        elif self.fail in args:
            result = 1
        return subprocess.CompletedProcess(args, result)

    def test_install(self):
        manage.run("install")
        self.assertTrue(self.active)
        self.assertFalse((self.path / "ignore.py").exists())
        self.assertTrue((self.path / "LICENSE.zeekr-ha-integration.txt").is_file())
        self.assertEqual(self.path.stat().st_mode & 0o777, 0o700)
        for file in [self.agent, *(self.path / name for name in manage.FILES)]:
            self.assertEqual(file.stat().st_mode & 0o777, 0o600)
        agent = plistlib.loads(self.agent.read_bytes())
        self.assertEqual(agent["StartInterval"], 60)
        self.assertEqual(agent["ProgramArguments"], [str(self.path / ".venv/bin/python"),
                         "-E", "-s", "-B", str(self.path / "collector.py"), "poll"])
        self.assertEqual(agent["StandardOutPath"], os.devnull)
        self.assertEqual(agent["StandardErrorPath"], os.devnull)
        self.assertIn("setup_source.py", self.calls[-4])
        self.assertEqual(self.calls[-3][-1], "setup")
        self.assertEqual(self.calls[-1][1], "bootstrap")

    def test_no_setup_no_background_task(self):
        self.fail = "setup"
        with self.assertRaises(manage.Problem):
            manage.run("install")
        with self.assertRaises(manage.Problem):
            manage.run("resume")
        self.assertFalse(self.active or self.agent.exists())

    def test_missing_license_or_symlink(self):
        (self.source / "LICENSE.zeekr-ha-integration.txt").unlink()
        with self.assertRaises(manage.Problem):
            manage.run("install")
        self.assertFalse(self.path.exists())
        self.path.parent.mkdir(parents=True)
        self.path.symlink_to(self.source)
        with self.assertRaises(manage.Problem):
            manage.run("install")
        self.assertFalse(self.calls)

    def test_pause_resume_logout(self):
        manage.run("install")
        unrelated = self.path / "用户文件"
        unrelated.touch()
        manage.run("pause")
        self.assertFalse(self.active or self.agent.exists())
        manage.run("resume")
        self.assertTrue(self.active)
        for name in ("status", "code", "rotate"):
            manage.run(name)
            self.assertEqual(self.calls[-1][-1], name)
        with patch("builtins.input", return_value=""):
            manage.run("logout")
        self.assertTrue(self.active)
        with patch("builtins.input", return_value="解绑"):
            manage.run("logout")
        self.assertEqual(self.calls[-1][-1], "logout")
        self.assertFalse(self.active or self.agent.exists())
        self.assertTrue(unrelated.is_file())
        with self.assertRaises(manage.Problem):
            manage.run("resume")

    def test_do_not_replace_another_task_or_redirect_code(self):
        manage.run("install")
        self.terminal.isatty = lambda: False
        with self.assertRaises(manage.Problem):
            manage.run("code")
        self.agent.write_bytes(b"other")
        with self.assertRaises(manage.Problem):
            manage.run("pause")
        self.assertTrue(self.active)
        self.assertEqual(self.agent.read_bytes(), b"other")

    def test_vault_interface(self):
        request = Mock(side_effect=[None, None, b'{"counter":1}', b'bad', None])
        with patch.object(vault, "_request", request):
            self.assertIsNone(vault.load())
            vault.save({"counter": 1})
            request.assert_called_with("save", b'{"counter":1}')
            self.assertEqual(vault.load(), {"counter": 1})
            with self.assertRaises(vault.VaultError):
                vault.load()
            vault.delete()
            request.assert_called_with("delete")


if __name__ == "__main__":
    unittest.main()
