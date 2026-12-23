"""Tests of watch.py, the catcher of run.sh: an app that stops writing is sampled twice, two seconds apart, before
run.sh terminates it, and an app that dies is said to be gone. Pure Python, no simulator: the app is a child process of
the test and the sampler a fake command. Run in the simulator workflow before the cases, and anywhere with
python3 test_watch.py
"""

import os
import subprocess
import sys
import tempfile
import threading
import time
import unittest

# No __pycache__ next to watch.py (see check.py)
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import watch  # noqa: E402

# A sampler that writes the pid it was given and the time it ran into its file, then takes [seconds] as sample does
FAKE_SAMPLER = [
    sys.executable, '-c',
    'import sys, time; time.sleep(float(sys.argv[3])); '
    'open(sys.argv[2], "w").write("fake sample of %s at %.3f" % (sys.argv[1], time.time()))',
    '{pid}', '{file}', '0.2',
]
# A sampler as slow as sample was on a loaded runner (job 158622778841: 36 s for one sample of 2 s): it writes the
# time it started, then takes [seconds] before it writes its file
SLOW_SAMPLER = [
    sys.executable, '-c',
    'import sys, time; started = time.time(); time.sleep(float(sys.argv[3])); '
    'open(sys.argv[2], "w").write("slow sample of %s started at %.3f" % (sys.argv[1], started))',
    '{pid}', '{file}', '4.0',
]
FAILING_SAMPLER = [sys.executable, '-c', 'import sys; sys.exit(1)', '{pid}', '{file}']

# An app: writes [lines] lines [every] seconds apart into the file it is given, then stays silent [then] seconds
APP = ('import sys, time\n'
       'out = open(sys.argv[1], "a")\n'
       'for i in range(int(sys.argv[2])):\n'
       '    out.write("HARNESS t=%d tick\\n" % i); out.flush(); time.sleep(float(sys.argv[3]))\n'
       'time.sleep(float(sys.argv[4]))\n')


def read(path):
    with open(path) as source:
        return source.read()


class SilenceTest(unittest.TestCase):
    """The rule alone, fed by a clock of the test"""

    def test_lines_every_half_second_never_raise_anything(self):
        silence = watch.Silence(start=0.0, quiet=5.0)
        events = [silence.step(i * 0.5, size=10 * (i + 1), alive=True) for i in range(80)]
        self.assertEqual([e for e in events if e], [])

    def test_no_line_for_more_than_quiet_seconds_is_a_silence_once(self):
        silence = watch.Silence(start=0.0, quiet=5.0)
        self.assertIsNone(silence.step(1.0, size=100, alive=True))
        self.assertIsNone(silence.step(5.9, size=100, alive=True))
        event = silence.step(6.1, size=100, alive=True)
        self.assertEqual(event.kind, 'silent')
        self.assertAlmostEqual(event.quiet, 5.1)
        # The same silence is not raised again
        self.assertIsNone(silence.step(9.0, size=100, alive=True))

    def test_a_line_again_arms_the_next_silence_up_to_the_limit(self):
        silence = watch.Silence(start=0.0, quiet=5.0, max_silences=2)
        silence.step(0.5, size=10, alive=True)
        self.assertEqual(silence.step(6.0, size=10, alive=True).kind, 'silent')
        self.assertIsNone(silence.step(7.0, size=20, alive=True))
        self.assertEqual(silence.step(12.5, size=20, alive=True).kind, 'silent')
        self.assertIsNone(silence.step(13.0, size=30, alive=True))
        self.assertIsNone(silence.step(30.0, size=30, alive=True))

    def test_before_the_first_line_the_launch_has_longer(self):
        silence = watch.Silence(start=0.0, quiet=5.0, launch_quiet=30.0)
        self.assertIsNone(silence.step(20.0, size=0, alive=True))
        self.assertEqual(silence.step(30.5, size=0, alive=True).kind, 'silent')

    def test_output_already_written_when_the_watch_starts_counts_from_then(self):
        silence = watch.Silence(start=100.0, quiet=5.0)
        self.assertIsNone(silence.step(100.0, size=4000, alive=True))
        self.assertIsNone(silence.step(104.0, size=4000, alive=True))
        self.assertEqual(silence.step(105.5, size=4000, alive=True).kind, 'silent')

    def test_a_process_that_ended_is_gone_at_once_and_only_once(self):
        silence = watch.Silence(start=0.0, quiet=5.0)
        silence.step(0.5, size=10, alive=True)
        event = silence.step(1.0, size=10, alive=False)
        self.assertEqual(event.kind, 'gone')
        self.assertAlmostEqual(event.quiet, 0.5)
        self.assertIsNone(silence.step(1.5, size=10, alive=False))
        self.assertIsNone(silence.step(20.0, size=10, alive=False))


class WatchTest(unittest.TestCase):
    """watch.watch on a real child process, with a fake sampler and short times"""

    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix='test-watch-')
        self.out = os.path.join(self.dir, 'case.out')
        self.prefix = os.path.join(self.dir, 'case')
        self.stop = os.path.join(self.dir, 'case.stop')
        open(self.out, 'w').close()
        self.apps = []

    def tearDown(self):
        for app in self.apps:
            if app.poll() is None:
                app.kill()
            app.wait()

    def app(self, lines, every, then):
        process = subprocess.Popen([sys.executable, '-c', APP, self.out, str(lines), str(every), str(then)])
        self.apps.append(process)
        return process

    def run_watch(self, pid, stop_after, samplers=(FAKE_SAMPLER,), on_first_sample=None):
        """watch.watch in a thread; the stop file comes [stop_after] seconds later, as run.sh writes it before it
        terminates the app, or as soon as the first sample file appears with [on_first_sample]"""
        done = threading.Event()

        def stopper():
            deadline = time.monotonic() + stop_after
            while time.monotonic() < deadline and not done.is_set():
                if on_first_sample and os.path.exists(self.prefix + '-sample1.txt'):
                    break
                time.sleep(0.02)
            open(self.stop, 'w').close()

        thread = threading.Thread(target=stopper)
        thread.start()
        watch.watch(self.out, pid, self.prefix, stop_file=self.stop, quiet=0.6, launch_quiet=3.0, gap=0.5,
                    samplers=list(samplers), poll=0.05)
        done.set()
        thread.join()
        return watch.read_report(self.prefix)

    def test_an_app_that_writes_all_along_gets_no_sample(self):
        app = self.app(lines=40, every=0.05, then=0)
        report = self.run_watch(app.pid, stop_after=1.5)
        self.assertTrue(report.armed)
        self.assertEqual(report.events, [])
        self.assertEqual(report.samples, [])

    def test_a_silent_app_is_sampled_twice_two_gaps_apart_while_it_lives(self):
        app = self.app(lines=5, every=0.05, then=30)
        report = self.run_watch(app.pid, stop_after=4.0)
        self.assertEqual([kind for kind, _ in report.events], ['silent'])
        self.assertIn(f'the process {app.pid} lives', report.events[0][1])
        self.assertEqual([os.path.basename(path) for path in report.samples], ['case-sample1.txt', 'case-sample2.txt'])
        times = []
        for path in report.samples:
            text = read(path)
            self.assertIn(f'fake sample of {app.pid}', text)
            times.append(float(text.rsplit(' ', 1)[1]))
        # The second sample starts the gap after the first one ended
        self.assertGreaterEqual(times[1] - times[0], 0.5 + 0.2 - 0.05)
        # The watcher never ends the app: run.sh terminates it after the watcher is through
        self.assertIsNone(app.poll())

    def test_the_second_sample_starts_two_seconds_after_the_first_however_long_the_first_takes(self):
        # The samples are two moments of the app 2 s apart: a slow sampler must not push the second one to the
        # end of the first, past a hang that has ended meanwhile (the self-test of job 158622778841)
        app = self.app(lines=3, every=0.05, then=30)
        report = self.run_watch(app.pid, stop_after=12.0, samplers=(SLOW_SAMPLER,))
        self.assertEqual(len(report.samples), 2)
        starts = [float(read(path).rsplit(' ', 1)[1]) for path in report.samples]
        # The 2 s of a sample, then the gap of the test
        self.assertGreaterEqual(starts[1] - starts[0], 2.0 + 0.5 - 0.1)
        self.assertLess(starts[1] - starts[0], 2.0 + 0.5 + 1.0)

    def test_the_stop_file_waits_for_both_samples(self):
        app = self.app(lines=3, every=0.05, then=30)
        report = self.run_watch(app.pid, stop_after=10.0, on_first_sample=True)
        self.assertEqual(len(report.samples), 2)
        self.assertIsNone(app.poll())

    def test_the_next_sampler_is_tried_when_one_is_refused(self):
        app = self.app(lines=3, every=0.05, then=30)
        report = self.run_watch(app.pid, stop_after=4.0, samplers=(FAILING_SAMPLER, FAKE_SAMPLER))
        self.assertEqual(len(report.samples), 2)
        text = read(report.path)
        self.assertIn('sample 1 refused', text)

    def test_an_app_that_dies_is_gone_and_not_sampled(self):
        app = self.app(lines=3, every=0.05, then=0)
        report = self.run_watch(app.pid, stop_after=2.0)
        self.assertEqual([kind for kind, _ in report.events], ['gone'])
        self.assertIn(f'the process {app.pid} ended', report.events[0][1])
        self.assertEqual(report.samples, [])

    def test_no_report_without_a_watch(self):
        self.assertIsNone(watch.read_report(os.path.join(self.dir, 'other')))

    def test_the_command_line_of_run_sh(self):
        app = self.app(lines=3, every=0.05, then=0)
        app.wait()
        open(self.stop, 'w').close()
        subprocess.run([sys.executable, os.path.join(os.path.dirname(os.path.abspath(__file__)), 'watch.py'),
                        self.out, str(app.pid), self.prefix, '--stop', self.stop], check=True, timeout=30)
        report = watch.read_report(self.prefix)
        self.assertTrue(report.armed)
        self.assertEqual([kind for kind, _ in report.events], ['gone'])


if __name__ == '__main__':
    unittest.main(verbosity=2)
