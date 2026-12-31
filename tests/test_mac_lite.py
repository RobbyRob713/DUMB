import os
import subprocess
import tempfile
import unittest
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[1]


class MacLiteTests(unittest.TestCase):
    def test_isolation_and_resource_limits(self):
        compose = yaml.safe_load((ROOT / "compose.mac.yaml").read_text())
        self.assertEqual(compose["name"], "dumb-mac-lite")
        self.assertEqual(list(compose["services"]), ["dumb"])
        app = compose["services"]["dumb"]
        self.assertEqual(app["image"], "dumb-mac-lite:local")
        self.assertEqual(app["platform"], "linux/arm64")
        self.assertEqual(app["entrypoint"], ["sh", "/mac/entrypoint.sh"])
        self.assertEqual(app["ports"], ["127.0.0.1:3005:3005"])
        self.assertEqual(app["mem_limit"], "2g")
        self.assertEqual(app["memswap_limit"], "2g")
        self.assertEqual(app["cpus"], 4.0)
        self.assertEqual(app["pids_limit"], 384)
        self.assertEqual(app["restart"], "no")
        self.assertEqual(app["pull_policy"], "never")
        for key in ("dns", "devices", "network_mode", "cap_add", "privileged"):
            self.assertNotIn(key, app)
        self.assertEqual(set(compose["volumes"]), {"config", "log", "data", "debrid", "prowlarr"})
        for mapping in app["volumes"]:
            self.assertIn(mapping.split(":")[0], compose["volumes"])

    def simulate_entrypoint(self, **overrides):
        data = {
            "memory.max": "2147483648",
            "memory.swap.max": "0",
            "pids.max": "384",
            "cpu.max": "400000 100000",
        }
        data.update(overrides)
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)
            for name, content in data.items():
                (path / name).write_text(content + "\n")
            script = path / "entrypoint.sh"
            script.write_text((ROOT / "mac/entrypoint.sh").read_text().replace(
                "root=/sys/fs/cgroup", f"root='{path}'"))
            stub = path / "python"
            stub.write_text('#!/bin/sh\nprintf "main-started\\n"\n')
            stub.chmod(0o700)
            return subprocess.run(
                ["sh", str(script)],
                env={**os.environ, "PATH": f"{tmp}:/usr/bin:/bin"},
                check=False, capture_output=True, text=True,
            )

    def test_valid_cgroup(self):
        result = self.simulate_entrypoint()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("main-started", result.stdout)

    def test_rejects_invalid_cgroups(self):
        for key, value in (
            ("memory.max", "max"), ("memory.swap.max", "max"),
            ("pids.max", "max"), ("cpu.max", "max 100000"),
            ("cpu.max", "200000 100000"),
        ):
            with self.subTest(key=key, value=value):
                result = self.simulate_entrypoint(**{key: value})
                self.assertNotEqual(result.returncode, 0)
                self.assertNotIn("main-started", result.stdout)

    def test_script_syntax(self):
        subprocess.run(["bash", "-n", str(ROOT / "mac/lite.sh")], check=True)
        subprocess.run(["sh", "-n", str(ROOT / "mac/entrypoint.sh")], check=True)


if __name__ == "__main__":
    unittest.main()
