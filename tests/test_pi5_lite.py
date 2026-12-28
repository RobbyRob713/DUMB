import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[1]


class PiLiteTests(unittest.TestCase):
    def test_isolation(self):
        compose = yaml.safe_load((ROOT / "compose.pi5.yaml").read_text())
        self.assertEqual(list(compose["services"]), ["dumb"])
        app = compose["services"]["dumb"]
        self.assertEqual(app["ports"], ["127.0.0.1:3005:3005"])
        self.assertEqual(app["mem_limit"], "768m")
        self.assertEqual(app["memswap_limit"], "768m")
        self.assertEqual(app["restart"], "no")
        for key in ("devices", "network_mode", "cap_add", "privileged", "dns"):
            self.assertNotIn(key, app)
        defaults = json.loads((ROOT / "utils/dumb_config.json").read_text())
        for name, service in defaults.items():
            if name != "dumb" and isinstance(service, dict):
                for item in [service, *service.get("instances", {}).values()]:
                    self.assertFalse(item.get("enabled"), name)

    def simulate(self, mode):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)
            stub = path / "stub"
            stub.write_text(
                """#!/bin/sh
case "${0##*/}" in
    uname) echo aarch64 ;;
    docker)
        echo "$*" >> "$TMP/calls"
        case "$*" in
            context*) echo unix:///var/run/docker.sock ;;
            *'up -d'*) touch "$TMP/up" ;;
            *'ps --status'*) echo running ;;
        esac ;;
    dig)
        if [ "$MODE" = dns ] && [ -f "$TMP/up" ]; then exit 1; fi
        echo 192.0.2.1 ;;
    awk)
        if [ "$MODE" = low ]; then exit 1; fi
        if [ "$MODE" = pressure ] && [ -f "$TMP/up" ]; then exit 1; fi ;;
    curl) [ "$MODE" != timeout ] ;;
    systemctl|sleep) exit 0 ;;
esac
"""
            )
            stub.chmod(0o700)
            for name in "uname docker dig awk curl systemctl sleep".split():
                (path / name).symlink_to(stub)
            result = subprocess.run(
                ["sh", str(ROOT / "pi5/start.sh")],
                env={
                    "PATH": f"{tmp}:/usr/bin:/bin",
                    "MODE": mode,
                    "TMP": tmp,
                    "PUID": "1000",
                    "PGID": "1000",
                },
                capture_output=True,
                timeout=10,
                check=False,
            )
            return result.returncode, (path / "calls").read_text()

    def test_start(self):
        code, calls = self.simulate("ok")
        self.assertEqual(code, 0)
        self.assertIn("up -d", calls)
        self.assertNotIn("stop dumb", calls)

    def test_refuse_low_memory(self):
        code, calls = self.simulate("low")
        self.assertNotEqual(code, 0)
        self.assertNotIn("up -d", calls)

    def test_rollback(self):
        for mode in ("dns", "pressure", "timeout"):
            with self.subTest(mode=mode):
                code, calls = self.simulate(mode)
                self.assertNotEqual(code, 0)
                self.assertIn("stop dumb", calls)
