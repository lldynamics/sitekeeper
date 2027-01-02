from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


class TimeoutTests(unittest.TestCase):
    def run_command(self, seconds, code, *args):
        runner = Path(__file__).with_name("run_with_timeout.py")
        return subprocess.run(
            [sys.executable, "-B", str(runner), str(seconds), "fixture", sys.executable, "-c", code, *args],
            timeout=10, capture_output=True, text=True
        )

    def test_preserves_failure(self):
        result = self.run_command(5, "raise SystemExit(42)")
        self.assertEqual(result.returncode, 42, result.stderr)

    def test_timeout_stops_descendants(self):
        with tempfile.TemporaryDirectory() as folder:
            marker = Path(folder) / "marker"
            # A lost child would write the marker while the wrapper waits for termination.
            result = self.run_command(1, """
import subprocess, sys, time
subprocess.Popen([sys.executable, "-c", "import sys,time;time.sleep(2);open(sys.argv[1],'x').close()", sys.argv[1]])
time.sleep(6)
""", str(marker))
            self.assertEqual(result.returncode, 124, result.stderr)
            self.assertIn("timed out", result.stderr)
            self.assertFalse(marker.exists())

    def test_forces_stubborn_descendant_to_exit(self):
        # The descendant retains the output pipe, so communicate() cannot
        # finish within the deadline if the second signal misses the group.
        result = self.run_command(1, """
import subprocess, sys, time
subprocess.Popen([sys.executable, "-c", "import signal,time; signal.signal(signal.SIGTERM, signal.SIG_IGN); time.sleep(12)"])
time.sleep(6)
""")
        self.assertEqual(result.returncode, 124, result.stderr)
