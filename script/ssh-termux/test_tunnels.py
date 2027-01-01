"""Offline tests. No real keys, network connections or Android permissions."""
import concurrent.futures
import os
from pathlib import Path
import subprocess
import tempfile
import time
import unittest
import xml.etree.ElementTree as ET
from unittest.mock import patch

import tunnels

ROOT = Path(__file__).resolve().parents[2]


class Termux(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        network = patch.object(tunnels, "NETWORKS", Path(temp.name) / "networks")
        network.start()
        self.addCleanup(network.stop)
        self.home = Path(temp.name)
        self.exe = self.home / ".termux/tasker/tunnels"
        self.bin = self.home / "usr/bin"
        self.bin.mkdir(parents=True)
        self.env = dict(os.environ, HOME=temp.name, PREFIX=str(self.bin.parent),
                        PATH=f"{self.bin}:/usr/bin:/bin")
        for key in ("TERMUX__PREFIX", "SSH_AUTH_SOCK"):
            self.env.pop(key, None)
        (self.bin / "bash").symlink_to("/bin/bash")
        (self.bin / "python").symlink_to("/usr/bin/python3")
        self.stub("ssh-agent", "exit 1")
        self.stub("pkg", "exit 1")
        helper = self.bin.parent / "libexec/source-ssh-agent.sh"
        helper.parent.mkdir()
        helper.touch()
        self.stub("ifconfig", 'echo "tun0: flags=81"; echo "    inet $(cat "$HOME/ip")"')
        self.stub("ssh-add", '[ "$SSH_AUTH_SOCK" = "$PREFIX/var/run/ssh-agent.socket" ] && test -f "$HOME/key"')
        self.stub("ssh", '''echo "$*" >> "$HOME/calls"
if test -f "$HOME/fail"; then rm "$HOME/fail"; exit 255; fi
exec sleep 45''')
        self.key = self.home / "key"
        self.ip = self.home / "ip"
        self.calls = self.home / "calls"
        self.key.touch()
        self.ip.write_text("10.15.141.188")
        self.install("--tunnels")
        self.addCleanup(self.run_action, "down")

    def stub(self, name, text):
        path = self.bin / name
        path.write_text("#!/bin/bash\n" + text + "\n")
        path.chmod(0o700)

    def install(self, *args):
        return subprocess.check_output(["bash", ROOT / "setup/install.sh", "--distro",
            "android", "--site", "personal", *args], env=self.env, text=True)

    def run_action(self, *args):
        return subprocess.check_output([self.exe, *args], env=self.env, text=True, timeout=10).strip()

    def wait_calls(self, count):
        for _ in range(85):
            if self.calls.exists() and len(self.calls.read_text().splitlines()) >= count:
                return
            time.sleep(0.1)
        self.fail("No SSH invocation")

    def test_install(self):
        self.assertIn("Already installed", self.install("--tunnels"))
        self.exe.write_text("keep")
        self.install("--tunnels", "--backup", "--dry-run")
        self.install("--tunnels")
        self.assertEqual(self.exe.read_text(), "keep")
        self.install("--tunnels", "--backup")
        self.assertEqual(self.exe.with_name("tunnels.~1~").read_text(), "keep")
        self.assertEqual(self.run_action("selected"), "linux2")
        self.assertIn("linux2", self.run_action("profiles").split(","))
        self.assertFalse((self.home / ".tmux.conf").exists())

    def test_group_and_stop(self):
        with concurrent.futures.ThreadPoolExecutor(3) as pool:
            list(pool.map(self.run_action, ["up"] * 3))
        self.wait_calls(1)
        calls = self.calls.read_text().splitlines()
        self.assertEqual(len(calls), 1)
        cmd = calls[0]
        self.assertTrue(cmd.endswith(" linux2"))
        self.assertIn("-D 127.0.0.1:1080", cmd)
        for port in range(8000, 8008):
            self.assertIn(f"-L 127.0.0.1:{port}:127.0.0.1:{port}", cmd)
        self.assertIn("running", self.run_action("screen-off"))
        self.run_action("up")
        self.assertEqual(self.run_action("down"), "Stopped")
        self.assertEqual(self.run_action("status"), "Stopped")

    def test_gates(self):
        self.key.unlink()
        self.assertIn("ssh-add", self.run_action("up"))
        self.key.touch()
        self.ip.write_text("10.15.160.1")
        self.assertIn("mismatch", self.run_action("up"))
        self.ip.write_text("10.15.141.157")
        self.run_action("select")
        self.run_action("up")
        self.assertFalse(self.calls.exists())
        self.run_action("select", "linux2")
        self.wait_calls(1)
        self.ip.write_text("10.1.2.3")
        self.run_action("up")
        self.assertEqual(self.run_action("status"), "Stopped")

    def test_tasker_project(self):
        xml = ET.parse(Path(__file__).with_name("SSH-Tunnels.prj.xml"))
        tasks = {t.findtext("id"): t for t in xml.findall("Task")}
        self.assertEqual(set(tasks), set(xml.findtext("Project/tids").split(",")))
        for profile in xml.findall("Profile"):
            self.assertIn(profile.findtext("mid0"), tasks)
            self.assertEqual(profile.findtext("State/code"), "136")
        vpn = xml.find("Profile")
        for ref, action in [("mid0", "up"), ("mid1", "down")]:
            self.assertEqual(tasks[vpn.findtext(ref)].findtext(".//com.termux.execute.arguments"), action)
        for executable in xml.findall(".//com.termux.tasker.extra.EXECUTABLE"):
            self.assertEqual(executable.text, self.exe.name)

    def test_manual_pause(self):
        self.run_action("up")
        self.wait_calls(1)
        self.run_action("pause")
        self.assertEqual(self.run_action("resume"), "Paused")
        self.assertEqual(self.run_action("status"), "Paused")
        self.run_action("up")
        self.wait_calls(2)
        self.run_action("restart")
        self.wait_calls(3)

    def test_no_retry_after_network_change(self):
        (self.home / "fail").touch()
        self.run_action("up")
        self.wait_calls(1)
        self.ip.write_text("10.23.0.1")
        time.sleep(5.5)
        self.assertEqual(len(self.calls.read_text().splitlines()), 1)
        self.assertIn("mismatch", self.run_action("status"))

    def test_retry(self):
        (self.home / "fail").touch()
        self.run_action("up")
        self.wait_calls(2)
        self.assertIn("running", self.run_action("status"))

    def test_limits(self):
        for addr, expected in [("10.15.127.255", False), ("10.15.128.1", True),
                               ("10.15.159.254", True), ("10.15.160.0", False)]:
            self.assertEqual(tunnels.matches_vpn(f"tun0: flags\n  inet {addr}\n"), expected)
        self.assertFalse(tunnels.matches_vpn("tun0: flags\nwlan0: flags\n  inet 10.15.141.188"))
        for rule in ("0.0.0.0:1080", "-F", "65536"):
            with self.assertRaises(ValueError):
                tunnels.arguments({"host": "test", "dynamic": [rule]})


if __name__ == "__main__":
    unittest.main()
