#!/usr/bin/env python3
"""Runs one test file of the Android lab (run_lab.sh) and stops it when no test began a while after the install.

  first_test_watch.py --log FILE [--limit SECONDS] [--cwd DIR] -- COMMAND...

COMMAND (flutter test FILE -d SERIAL ...) runs with its output, standard error included, printed and written to FILE.
flutter test prints "Installing build/.../app-phone-debug.apk..." once the app is on the emulator, then a line for each
test that begins ("00:00 +0: a test"). When no test began LIMIT seconds (300 by default) after the install line, the
command and its children are stopped, a line says so, and the exit status is 124: the lab then ends at once with what
it recorded, rather than at the 60 minute limit of its job. Seen once (Android lab 50356011390): the system gave the
app a new ApplicationInfo 0.5 s after its Flutter engine attached, the activity was made again, and the test driver,
bound to the first engine, never began a test; the cause on the system's side is not known, hence a bound and the
record, not a cure. The building before the install (Gradle, the Dart of the test) has no limit here.

Otherwise the exit status is the command's. POSIX only (process groups), as the lab runs on Linux.
"""
import argparse
import os
import queue
import re
import signal
import subprocess
import sys
import threading
import time

# A test that begins: "00:00 +0: the name of the test", "01:48 +1 -1: ...", "(setUpAll)" included; not the loading of
# the test file, which flutter test prints before it builds the app
BEGUN = re.compile(r'^\d+:\d\d \+\d+(?: ~\d+)?(?: -\d+)?: (?!loading )')
INSTALLED = re.compile(r'Installing \S+\.apk')


def stop(process: subprocess.Popen) -> None:
    """The command and its children: SIGTERM, then SIGKILL after 10 s"""
    for sent in (signal.SIGTERM, signal.SIGKILL):
        try:
            os.killpg(process.pid, sent)
        except ProcessLookupError:
            return
        try:
            process.wait(timeout=10)
            return
        except subprocess.TimeoutExpired:
            continue


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument('--log', required=True)
    parser.add_argument('--limit', type=float, default=300)
    parser.add_argument('--cwd')
    parser.add_argument('command', nargs=argparse.REMAINDER)
    args = parser.parse_args()
    command = args.command[1:] if args.command[:1] == ['--'] else args.command
    if not command:
        parser.error('no command')

    process = subprocess.Popen(command, cwd=args.cwd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                               start_new_session=True)
    lines = queue.Queue()

    def read() -> None:
        for raw in process.stdout:
            lines.put(raw)
        lines.put(None)

    threading.Thread(target=read, daemon=True).start()
    installed_at = None
    begun = False
    with open(args.log, 'wb') as log:
        while True:
            try:
                raw = lines.get(timeout=1)
            except queue.Empty:
                raw = b''
            if raw is None:
                break
            if raw:
                sys.stdout.buffer.write(raw)
                sys.stdout.flush()
                log.write(raw)
                log.flush()
                text = raw.decode('utf-8', 'replace').strip()
                if installed_at is None and INSTALLED.search(text):
                    installed_at = time.monotonic()
                elif installed_at is not None and BEGUN.match(text):
                    begun = True
            if installed_at is not None and not begun and time.monotonic() - installed_at > args.limit:
                said = (f'::error::no test began {args.limit:g} s after the install: the test run is stopped, the '
                        'lab ends with what it recorded\n').encode()
                sys.stdout.buffer.write(said)
                sys.stdout.flush()
                log.write(said)
                stop(process)
                return 124
    return process.wait()


if __name__ == '__main__':
    sys.exit(main())
