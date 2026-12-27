"""Tests of the run and wait steps of measure/measure.sh against a fake adb: wait reads the log from the time its run
started, never an earlier run of the same name, waits for the run's end line (a matrix included, whose summaries carry
the entry labels), prints the summaries and the folder the run wrote, and says when the run failed or never ended."""

import os
import subprocess
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
MEASURE = os.path.join(HERE, "..", "measure", "measure.sh")

# The fake adb: "shell date ..." answers the headset's clock, "shell am start" is written down, "logcat -d -T <time>"
# answers the lines since that time and "logcat -d" without -T the whole buffer
FAKE_ADB = """#!/usr/bin/env python3
import os, sys
args = sys.argv[1:]
with open(os.environ["FAKE_ARGS"], "a") as f:
    f.write(" ".join(args) + "\\n")
if args[:2] == ["-s", "SERIAL"]:
    args = args[2:]
if args and args[0] == "shell":
    if "date" in " ".join(args[1:]):
        print("12-27 23:40:00.000")
    sys.exit(0)
if args and args[0] == "logcat":
    which = "FAKE_SINCE" if "-T" in args else "FAKE_ALL"
    with open(os.environ[which]) as f:
        sys.stdout.write(f.read())
    sys.exit(0)
sys.exit(1)
"""

PREFIX = "12-27 23:41:00.000  4242  4250 I Immuch360Probe: "
OLD_SUMMARY = PREFIX + 'summary {"format":1,"kind":"summary","run":"m2-tv-130","mode":"matrix","old":true}\n'
OLD_END = PREFIX + 'end {"format":1,"kind":"end","run":"m2-tv-130","asked":"m2-tv-130","mode":"matrix","error":null}\n'
ENTRY = PREFIX + 'summary {"format":1,"kind":"summary","run":"e00-1728x1728-60-auto","mode":"matrix"}\n'
SECOND = PREFIX + '{"format":1,"kind":"second","run":"e00-1728x1728-60-auto","mode":"matrix","t":3}\n'
END = PREFIX + 'end {"format":1,"kind":"end","run":"m2-tv-130-2","asked":"m2-tv-130","mode":"matrix","error":null}\n'
FAILED = (
    PREFIX + 'end {"format":1,"kind":"end","run":"m2-tv-130-2","asked":"m2-tv-130","mode":"matrix",'
    '"error":"java.lang.IllegalStateException: no camera"}\n'
)


class MeasureWaitTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        d = self.tmp.name
        self.adb = os.path.join(d, "adb")
        with open(self.adb, "w") as f:
            f.write(FAKE_ADB)
        os.chmod(self.adb, 0o755)
        self.out = os.path.join(d, "out")
        self.args = os.path.join(d, "args.txt")
        self.since = os.path.join(d, "since.txt")
        self.all = os.path.join(d, "all.txt")

    def logs(self, since, everything):
        with open(self.since, "w") as f:
            f.write(since)
        with open(self.all, "w") as f:
            f.write(everything)

    def measure(self, *argv):
        env = dict(
            os.environ,
            ADB=self.adb,
            QUEST="SERIAL",
            OUT=self.out,
            CONFIRM="stand",
            FAKE_ARGS=self.args,
            FAKE_SINCE=self.since,
            FAKE_ALL=self.all,
        )
        return subprocess.run(["bash", MEASURE, *argv], env=env, capture_output=True, text=True, timeout=60)

    def test_a_matrix_is_waited_for_from_its_start_never_an_earlier_run_of_the_same_name(self):
        self.logs(ENTRY + SECOND + END, OLD_SUMMARY + OLD_END + ENTRY + SECOND + END)
        run = self.measure("run", "optional", "matrix", "m2-tv-130")
        self.assertEqual(0, run.returncode, run.stderr)
        with open(os.path.join(self.out, "since-m2-tv-130.txt")) as f:
            self.assertEqual("12-27 23:40:00.000\n", f.read())
        done = self.measure("wait", "m2-tv-130", "5")
        self.assertEqual(0, done.returncode, done.stderr)
        self.assertIn('"run":"e00-1728x1728-60-auto"', done.stdout)
        self.assertNotIn('"old":true', done.stdout)
        self.assertNotIn('"kind":"second"', done.stdout)
        self.assertTrue(done.stdout.strip().endswith(END.split(": ", 1)[1].strip()))
        with open(self.args) as f:
            calls = f.read()
        self.assertIn("logcat -d -T 12-27 23:40:00.000 -s Immuch360Probe:I", calls)
        activity = "com.aprogsys.immuch360.lightprobe/com.aprogsys.immuch360.lightprobe.LightProbeActivity"
        self.assertIn("am start -n " + activity + " --es mode matrix --es run m2-tv-130", calls)

    def test_a_run_that_failed_ends_the_wait_with_its_error(self):
        self.logs(FAILED, FAILED)
        self.assertEqual(0, self.measure("run", "required", "matrix", "m2-tv-130").returncode)
        done = self.measure("wait", "m2-tv-130", "5")
        self.assertEqual(4, done.returncode)
        self.assertIn("no camera", done.stdout)

    def test_a_run_that_never_ends_times_out(self):
        self.logs(ENTRY + SECOND, ENTRY + SECOND)
        self.assertEqual(0, self.measure("run", "optional", "matrix", "m2-tv-130").returncode)
        done = self.measure("wait", "m2-tv-130", "2")
        self.assertEqual(1, done.returncode)
        self.assertIn("no end of m2-tv-130 after 2 s", done.stderr)

    def test_another_run_name_is_not_taken_for_this_one(self):
        other = END.replace('"asked":"m2-tv-130"', '"asked":"m2-tv-130b"')
        self.logs(other, other)
        self.assertEqual(0, self.measure("run", "optional", "matrix", "m2-tv-130").returncode)
        self.assertEqual(1, self.measure("wait", "m2-tv-130", "2").returncode)

    def test_without_the_start_time_the_whole_log_is_read(self):
        self.logs("", END)
        done = self.measure("wait", "m2-tv-130", "3")
        self.assertEqual(0, done.returncode, done.stderr)
        self.assertIn("the whole log is read", done.stderr)
        with open(self.args) as f:
            self.assertNotIn("-T", f.read())


if __name__ == "__main__":
    unittest.main()
