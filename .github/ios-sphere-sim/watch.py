"""The catcher of the 360° player tests in the iOS simulator: run.sh starts it for each case, on the app's standard
output and its process (a Mac process: the simulator runs the app on the runner itself). The harness writes a line at
least every half second (its ticks), so an app that writes none for QUIET seconds is stuck: two samples of its
process are taken, each of SAMPLE_SECONDS, SAMPLE_GAP seconds apart, every thread with its stack (sample, else sudo
sample, else sudo spindump), while it lives. An app whose process ended is gone, and the time is written: run.sh keeps its crash report.
run.sh writes the stop file before it terminates the app, and waits for the watcher, which finishes the samples it has
begun: they are always taken before anything is terminated. The watcher never ends the app.

At e8a6a0366e case s on iOS 26.2 wrote nothing more 0.3 s after its item failed, and the job kept nothing that could
say why (lot IOS-INSV-STALL, follow-up of 23 Dec): this is the evidence the next such run keeps.

The report, PREFIX.watch, has one line per fact: "armed: ...", "silent: ...", "sample N: TOOL -> FILE (BYTES bytes)",
"sample N refused: ...", "gone: ...", "stopped: ...". check.py reads it with read_report. Tested by test_watch.py.

Usage: watch.py OUT_FILE PID PREFIX [--stop STOP_FILE] [--quiet SECONDS]
"""

import argparse
import collections
import os
import re
import subprocess
import sys
import threading
import time

# Seconds without a line before the app is called stuck: the ticks come every 0.5 s, the longest gap of a green run
# was 1.2 s (both runtimes at 144a87b12e)
QUIET = 5.0
# Before its first line: a launch on a loaded runner took 10 s to return (job 158579864722)
LAUNCH_QUIET = 30.0
SAMPLE_GAP = 2.0
# What each sampler is asked for: the second sample starts this plus SAMPLE_GAP after the first one started, whatever
# the time the first one then takes to read the symbols (36 s on a loaded runner, job 158622778841)
SAMPLE_SECONDS = 2
# Silences sampled per case at most: a second one after the app wrote again, not one every poll
MAX_SILENCES = 2
# Each one in turn until one writes its file: {pid} and {file} are replaced. No -mayDie: it reads the symbols before it
# samples, which took 30 s on the runner, past the self-test's hang; a process that dies leaves its crash report
SAMPLERS = (
    ['sample', '{pid}', str(SAMPLE_SECONDS), '-file', '{file}'],
    ['sudo', '-n', 'sample', '{pid}', str(SAMPLE_SECONDS), '-file', '{file}'],
    ['sudo', '-n', 'spindump', '{pid}', str(SAMPLE_SECONDS), '-file', '{file}'],
)
SAMPLER_TIMEOUT = 90

Event = collections.namedtuple('Event', 'kind at quiet')
Report = collections.namedtuple('Report', 'path armed events samples')


class Silence:
    """The rule, a pure function of what each poll sees: the size of the output, whether the process lives"""

    def __init__(self, start, quiet=QUIET, launch_quiet=LAUNCH_QUIET, max_silences=MAX_SILENCES):
        self.quiet = quiet
        self.launch_quiet = launch_quiet
        self.max_silences = max_silences
        self.size = 0
        self.last_line = start
        self.seen_line = False
        self.silent = False
        self.silences = 0
        self.gone = False

    def step(self, now, size, alive):
        """An Event when the app has just become silent or gone, else None"""
        if self.gone:
            return None
        if size > self.size:
            self.size = size
            self.last_line = now
            self.seen_line = True
            self.silent = False
        if not alive:
            self.gone = True
            return Event('gone', now, now - self.last_line)
        bound = self.quiet if self.seen_line else self.launch_quiet
        if not self.silent and self.silences < self.max_silences and now - self.last_line > bound:
            self.silent = True
            self.silences += 1
            return Event('silent', now, now - self.last_line)
        return None


def pid_alive(pid):
    """Whether [pid] is a process that has not ended (a zombie has ended)"""
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    state = subprocess.run(['ps', '-o', 'stat=', '-p', str(pid)], capture_output=True, text=True).stdout.strip()
    return bool(state) and not state.startswith('Z')


def size_of(path):
    try:
        return os.path.getsize(path)
    except OSError:
        return 0


def wall():
    now = time.time()
    return time.strftime('%H:%M:%S', time.localtime(now)) + f'.{int(now % 1 * 1000):03d}'


def take_sample(pid, path, samplers, write, index):
    """The first sampler that writes [path]; each refusal is written"""
    for template in samplers:
        command = [part.replace('{pid}', str(pid)).replace('{file}', path) for part in template]
        try:
            done = subprocess.run(command, capture_output=True, text=True, timeout=SAMPLER_TIMEOUT)
            code, error = done.returncode, (done.stderr or done.stdout).strip().replace('\n', ' ')[:200]
        except (OSError, subprocess.TimeoutExpired) as failure:
            code, error = -1, str(failure)[:200]
        if code == 0 and size_of(path) > 0:
            write(f'sample {index}: {" ".join(command[:3])} -> {os.path.basename(path)} ({size_of(path)} bytes), '
                  f'{wall()}')
            return True
        write(f'sample {index} refused: {" ".join(command[:3])}: exit {code} {error}')
    return False


def watch(out_file, pid, prefix, stop_file=None, quiet=QUIET, launch_quiet=LAUNCH_QUIET, gap=SAMPLE_GAP,
          samplers=SAMPLERS, poll=0.25, clock=time.monotonic):
    """Watches until [stop_file] exists, then returns (after the samples it has begun)"""
    start = clock()
    with open(prefix + '.watch', 'a') as report:
        def write(text):
            report.write(text + '\n')
            report.flush()

        write(f'armed: pid {pid}, a line at least every {quiet:.1f} s ({launch_quiet:.1f} s before the first one), '
              f'{wall()}')
        silence = Silence(start, quiet=quiet, launch_quiet=launch_quiet)
        while True:
            stopping = stop_file is not None and os.path.exists(stop_file)
            now = clock()
            event = silence.step(now, size_of(out_file), pid_alive(pid) if pid > 0 else True)
            if event is not None and event.kind == 'silent':
                write(f'silent: no line for {event.quiet:.1f} s at {now - start:.1f} s ({wall()}), '
                      f'the process {pid} lives')
                if pid > 0:
                    # Each sample in its own thread: the second one starts at its time, not after the first is read
                    lock = threading.Lock()

                    def locked(text):
                        with lock:
                            write(text)

                    threads = [threading.Thread(target=take_sample,
                                                args=(pid, f'{prefix}-sample{index}.txt', samplers, locked, index))
                               for index in (1, 2)]
                    threads[0].start()
                    time.sleep(SAMPLE_SECONDS + gap)
                    threads[1].start()
                    for thread in threads:
                        thread.join()
                else:
                    write('no pid to sample')
            elif event is not None and event.kind == 'gone':
                write(f'gone: the process {pid} ended by {now - start:.1f} s ({wall()}), '
                      f'{event.quiet:.1f} s after its last line')
            if stopping:
                write(f'stopped: {now - start:.1f} s, {wall()}')
                return
            time.sleep(poll)


def read_report(prefix):
    """The report of a case, None when no watcher ran for it"""
    path = prefix + '.watch'
    if not os.path.exists(path):
        return None
    armed = False
    events = []
    samples = []
    with open(path, errors='replace') as source:
        for line in source:
            line = line.rstrip('\n')
            if line.startswith('armed:'):
                armed = True
            elif line.startswith(('silent:', 'gone:')):
                events.append((line.split(':', 1)[0], line))
            match = re.match(r'sample \d: .* -> (\S+) \(\d+ bytes\)', line)
            if match:
                samples.append(os.path.join(os.path.dirname(path), match.group(1)))
    return Report(path, armed, events, samples)


def main():
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    parser.add_argument('out_file')
    parser.add_argument('pid', type=int)
    parser.add_argument('prefix')
    parser.add_argument('--stop')
    parser.add_argument('--quiet', type=float, default=QUIET)
    args = parser.parse_args()
    watch(args.out_file, args.pid, args.prefix, stop_file=args.stop, quiet=args.quiet)


if __name__ == '__main__':
    sys.exit(main())
