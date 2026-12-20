#!/usr/bin/env python3
"""The driver of Send by light in the iOS simulator (lot VQ5-IOS-SEND, .github/workflows/immuch360-ios-light-sim.yml):
it runs mobile/integration_test/light_send_ios_test.dart in a simulator of the free runner, part by part, and does from
outside the app what a user does, so that nothing in the app or the page clicks for itself.

  light_sim.py run --family iPhone|iPad --out DIR --states URL --receive-states BIN
      One simulator of that family on the newest iOS runtime of the image: the camera and Photos answered before any
      launch (simctl privacy); part "library" (the library loads, the states of send_states rebuilt in the app); part
      "page": once the page says READY, idb taps "Choose another file" (the page script answers it: CHOOSER), then the
      screen is recorded (simctl io recordVideo) and idb taps Start (a trusted tap, the only start the element takes);
      the page stays until the automatic stop or the hold; the recording becomes 8 bit luma PGM frames (ffmpeg, 30 a
      second: each 50 ms state is in one at least) and VORQALUX's receive_states, built at the pin, rebuilds the file,
      whose SHA-256 must be the one the app printed; part "missing": the app built for the simulator, its
      vorqalux_rx.framework moved out of it, signed again, launched: notLoaded, and the page still takes its file.
  light_sim.py floor --out DIR
      Part "floor" on every iOS runtime of the image, oldest first, an iPhone each: whether the page runs there (the
      element takes the file and plans its frame) or not. The lowest one where it runs is the WebKit floor of the
      notes (lightSendMinIos).

Each step prints what it saw; every log, the screenshots and a few frames are kept under DIR for the artifact.
"""
from __future__ import annotations

import argparse
import json
import pathlib
import plistlib
import re
import shutil
import signal
import subprocess
import sys
import threading
import time

MOBILE = pathlib.Path(__file__).resolve().parents[2] / 'mobile'
TEST = 'integration_test/light_send_ios_test.dart'
DEFINES = ['--dart-define=IMMUCH360_LIGHT_LINK=true']


def say(line: str) -> None:
    print(line, flush=True)


def run(command: list, **kwargs) -> subprocess.CompletedProcess:
    say('$ ' + ' '.join(str(part) for part in command))
    return subprocess.run(command, text=True, capture_output=True, **kwargs)


def simctl_json(*what: str) -> dict:
    return json.loads(subprocess.run(['xcrun', 'simctl', 'list', '-j', *what], text=True, capture_output=True,
                                     check=True).stdout)


def ios_runtimes() -> list:
    """The available iOS runtimes of the image, oldest first: (version tuple, identifier, name)"""
    found = []
    for runtime in simctl_json('runtimes')['runtimes']:
        if runtime.get('platform') == 'iOS' and runtime.get('isAvailable'):
            version = tuple(int(part) for part in runtime['version'].split('.'))
            found.append((version, runtime['identifier'], runtime['name'], runtime.get('supportedDeviceTypes', [])))
    return sorted(found)


def device_type(runtime: tuple, family: str) -> str:
    """A device type of [family] the runtime supports: the newest one listed (the last), so a current screen"""
    types = [kind for kind in runtime[3] if kind.get('productFamily') == family]
    if not types:
        raise SystemExit(f'no {family} device type for {runtime[2]}')
    return types[-1]['identifier']


class Simulator:
    def __init__(self, name: str, kind: str, runtime: str, out: pathlib.Path):
        self.out = out
        created = run(['xcrun', 'simctl', 'create', name, kind, runtime])
        if created.returncode != 0:
            raise SystemExit(f'simctl create: {created.stderr}')
        self.udid = created.stdout.strip()
        say(f'simulator {name}: {kind} on {runtime}, {self.udid}')
        run(['xcrun', 'simctl', 'boot', self.udid])
        booted = run(['xcrun', 'simctl', 'bootstatus', self.udid, '-b'], timeout=900)
        if booted.returncode != 0:
            raise SystemExit(f'the simulator did not boot: {booted.stderr}')

    def privacy(self, bundle: str) -> None:
        # No system prompt may stop a run: the camera and Photos answered before the launch
        for action, service in (('grant', 'camera'), ('grant', 'photos'), ('grant', 'photos-add')):
            result = run(['xcrun', 'simctl', 'privacy', self.udid, action, service, bundle])
            say(f'privacy {action} {service}: {result.returncode} {result.stderr.strip()}')

    def screenshot(self, path: pathlib.Path) -> None:
        run(['xcrun', 'simctl', 'io', self.udid, 'screenshot', str(path)])

    def shutdown(self) -> None:
        run(['xcrun', 'simctl', 'shutdown', self.udid])


class FlutterTest:
    """flutter test of one part in the background, its output kept and searched as it comes"""

    def __init__(self, udid: str, part: str, log: pathlib.Path, extra: list):
        self.log = log
        self.lines: list = []
        self.handle = open(log, 'w', encoding='utf-8')
        command = ['mise', 'exec', '--', 'flutter', 'test', TEST, '-d', udid, '--reporter', 'expanded', *DEFINES,
                   f'--dart-define=IMMUCH360_LIGHT_SIM_PART={part}', *extra]
        say('$ ' + ' '.join(command))
        self.process = subprocess.Popen(command, cwd=MOBILE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                        text=True, bufsize=1)
        self.reader = threading.Thread(target=self._read, daemon=True)
        self.reader.start()

    def _read(self) -> None:
        for line in self.process.stdout:
            self.handle.write(line)
            self.handle.flush()
            self.lines.append(line.rstrip('\n'))
            if 'LIGHT_SIM' in line:
                say('  ' + line.rstrip('\n')[line.index('LIGHT_SIM'):])

    def wait_for(self, text: str, seconds: float) -> str | None:
        end = time.time() + seconds
        seen = 0
        while time.time() < end:
            while seen < len(self.lines):
                line = self.lines[seen]
                seen += 1
                if text in line:
                    return line
            if self.process.poll() is not None and seen >= len(self.lines):
                self.reader.join(5)
                if seen >= len(self.lines):
                    return None
            time.sleep(0.2)
        return None

    def finish(self, seconds: float) -> int:
        try:
            code = self.process.wait(timeout=seconds)
        except subprocess.TimeoutExpired:
            self.process.kill()
            code = self.process.wait()
        self.reader.join(10)
        self.handle.close()
        return code

    def found(self, pattern: str) -> list:
        return [match for line in self.lines if (match := re.search(pattern, line))]


def idb(udid: str, *arguments: str) -> subprocess.CompletedProcess:
    return run(['idb', *arguments, '--udid', udid], timeout=120)


def find_button(udid: str, labels: tuple, out: pathlib.Path, name: str) -> tuple | None:
    """The centre of the first element whose label is one of [labels] in idb's tree of the screen, in points"""
    for attempt in range(10):
        described = idb(udid, 'ui', 'describe-all')
        (out / f'{name}-tree-{attempt}.json').write_text(described.stdout or described.stderr, encoding='utf-8')
        try:
            elements = json.loads(described.stdout)
        except json.JSONDecodeError:
            elements = []
        for element in elements:
            label = (element.get('AXLabel') or element.get('title') or '').strip()
            frame = element.get('frame') or {}
            if label in labels and frame.get('width', 0) > 0:
                return frame['x'] + frame['width'] / 2, frame['y'] + frame['height'] / 2
        time.sleep(1.5)
    return None


def tap(udid: str, point: tuple) -> None:
    idb(udid, 'ui', 'tap', f'{point[0]:.0f}', f'{point[1]:.0f}')


def debug_bundle() -> str:
    """The bundle identifier of a debug build: IMMICH_BUNDLE_ID_DEV of Signing.xcconfig, then .debug"""
    text = (MOBILE / 'ios' / 'Signing.xcconfig').read_text(encoding='utf-8')
    match = re.search(r'^IMMICH_BUNDLE_ID_DEV\s*=\s*(\S+)', text, re.MULTILINE)
    if not match:
        raise SystemExit('no IMMICH_BUNDLE_ID_DEV in Signing.xcconfig')
    return match.group(1) + '.debug'


def app_of(build: pathlib.Path) -> tuple:
    with open(build / 'Info.plist', 'rb') as handle:
        info = plistlib.load(handle)
    return info['CFBundleIdentifier'], info['CFBundleExecutable']


def decode(recording: pathlib.Path, out: pathlib.Path, receive_states: str, start: float, seconds: int) -> str | None:
    """The file receive_states rebuilds from [seconds] of the recording from [start]: its SHA-256, or None"""
    frames = out / f'frames-{seconds}s'
    frames.mkdir(parents=True, exist_ok=True)
    store = out / f'store-{seconds}s'
    converted = run(['ffmpeg', '-loglevel', 'error', '-ss', f'{start:.2f}', '-t', str(seconds), '-i', str(recording),
                     '-vf', 'fps=30,format=gray', str(frames / '%06d.pgm')])
    count = len(list(frames.glob('*.pgm')))
    say(f'{count} luma frames from {start:.1f} s, {seconds} s ({converted.returncode} {converted.stderr.strip()[:300]})')
    began = time.time()
    received = run([receive_states, str(frames), str(store)], timeout=1800)
    say(f'receive_states in {time.time() - began:.1f} s, exit {received.returncode}: '
        f'{(received.stdout + received.stderr).strip()[:600]}')
    (out / f'receive-{seconds}s.log').write_text(received.stdout + received.stderr, encoding='utf-8')
    # A few frames for the artifact, the rest left with the runner
    keep = out / f'frames-{seconds}s-sample'
    keep.mkdir(exist_ok=True)
    for index, frame in enumerate(sorted(frames.glob('*.pgm'))):
        if index % 60 == 0:
            shutil.copy(frame, keep / frame.name)
    match = re.search(r'SHA-256 ([0-9a-f]{64})', received.stdout)
    return match.group(1) if match else None


def part_page(simulator: Simulator, out: pathlib.Path, receive_states: str) -> list:
    problems = []
    test = FlutterTest(simulator.udid, 'page', out / 'page.log', ['--dart-define=LIGHT_SEND_HOLD_SECONDS=70'])
    if not test.wait_for('LIGHT_SIM READY', 1500):
        test.finish(30)
        return ['the page never said READY']
    time.sleep(2)
    simulator.screenshot(out / 'ready.png')
    # "Choose another file": the element calls its hidden file input, which the page script answers
    choose = find_button(simulator.udid, ('Choose another file',), out, 'choose')
    say(f'"Choose another file" at {choose}')
    if choose is None:
        problems.append('idb found no "Choose another file"')
    else:
        tap(simulator.udid, choose)
        if test.wait_for('LIGHT_SIM CHOOSER REFUSED', 60):
            time.sleep(1)
            simulator.screenshot(out / 'chooser.png')
        else:
            problems.append('no chooser event after the tap')
    start = find_button(simulator.udid, ('Start',), out, 'start')
    say(f'"Start" at {start}')
    if start is None:
        test.finish(30)
        return problems + ['idb found no Start']
    recording = out / 'sending.mp4'
    recorder = subprocess.Popen(['xcrun', 'simctl', 'io', simulator.udid, 'recordVideo', '--codec', 'h264', '--force',
                                 str(recording)], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    time.sleep(3)
    recorded_at = time.time()
    tap(simulator.udid, start)
    tapped_at = time.time()
    if not test.wait_for('LIGHT_SIM SENDING', 60):
        # A tap during the button's arming is not taken (vorqalux-sender.js START_ARM_MS): once more
        tap(simulator.udid, start)
        tapped_at = time.time()
        if not test.wait_for('LIGHT_SIM SENDING', 60):
            problems.append('the element did not start on the tap')
    time.sleep(3)
    simulator.screenshot(out / 'sending.png')
    held = test.wait_for('LIGHT_SIM HELD', 200)
    recorder.send_signal(signal.SIGINT)
    try:
        recorder.wait(timeout=60)
    except subprocess.TimeoutExpired:
        recorder.kill()
    code = test.finish(300)
    say(f'page part: exit {code}, held {held is not None}, recording {recording.stat().st_size if recording.exists() else 0} bytes')
    if code != 0:
        problems.append(f'the page part failed (exit {code})')
    files = test.found(r'LIGHT_SIM FILE (\S+) (\d+) ([0-9a-f]{64})')
    if not files:
        return problems + ['no FILE line']
    expected = files[0].group(3)
    if not recording.exists():
        return problems + ['no recording']
    offset = max(0.0, tapped_at - recorded_at - 1)
    rebuilt = decode(recording, out, receive_states, offset, 20)
    if rebuilt != expected:
        rebuilt = decode(recording, out, receive_states, offset, 75)
    say(f'rebuilt {rebuilt}, the app sent {expected}: {"EQUAL" if rebuilt == expected else "NOT equal"}')
    if rebuilt != expected:
        problems.append('the recording did not give the file back')
    for start_line in test.found(r'LIGHT_SIM START (.*)'):
        say(f'element: {start_line.group(1)}')
    return problems


def part_missing(simulator: Simulator, out: pathlib.Path) -> list:
    build = run(['mise', 'exec', '--', 'flutter', 'build', 'ios', '--simulator', '--debug', '-t', TEST, *DEFINES,
                 '--dart-define=IMMUCH360_LIGHT_SIM_PART=missing'], cwd=MOBILE, timeout=3600)
    (out / 'missing-build.log').write_text(build.stdout + build.stderr, encoding='utf-8')
    if build.returncode != 0:
        return [f'the build for the missing library failed: {build.stderr[-600:]}']
    app = MOBILE / 'build' / 'ios' / 'iphonesimulator' / 'Runner.app'
    if not app.exists():
        apps = sorted((MOBILE / 'build' / 'ios' / 'iphonesimulator').glob('*.app'))
        app = apps[0] if apps else app
    framework = app / 'Frameworks' / 'vorqalux_rx.framework'
    if not framework.exists():
        return [f'no vorqalux_rx.framework in {app}: nothing to take out']
    # Taken out of the app, not deleted: the app must start without it
    shutil.move(str(framework), str(out / 'vorqalux_rx.framework.taken-out'))
    signed = run(['codesign', '--force', '--sign', '-', '--timestamp=none', str(app)])
    say(f'signed again: {signed.returncode} {signed.stderr.strip()[:300]}')
    bundle, executable = app_of(app)
    simulator.privacy(bundle)
    installed = run(['xcrun', 'simctl', 'install', simulator.udid, str(app)])
    if installed.returncode != 0:
        return [f'install failed: {installed.stderr}']
    log = out / 'missing.log'
    with open(log, 'w', encoding='utf-8') as handle:
        launch = subprocess.Popen(['xcrun', 'simctl', 'launch', '--console-pty', '--terminate-running-process',
                                   simulator.udid, bundle], stdout=handle, stderr=subprocess.STDOUT)
        end = time.time() + 600
        text = ''
        while time.time() < end:
            time.sleep(2)
            text = log.read_text(encoding='utf-8', errors='replace')
            if 'LIGHT_SIM MISSING OK' in text or 'Some tests failed' in text or launch.poll() is not None:
                break
        simulator.screenshot(out / 'missing.png')
        alive = run(['xcrun', 'simctl', 'spawn', simulator.udid, 'launchctl', 'list'])
        running = bundle in alive.stdout
        launch.send_signal(signal.SIGINT)
        try:
            launch.wait(timeout=30)
        except subprocess.TimeoutExpired:
            launch.kill()
    for line in text.splitlines():
        if 'LIGHT_SIM' in line:
            say('  ' + line[line.index('LIGHT_SIM'):])
    say(f'missing library: {executable} still running {running}')
    problems = []
    if 'LIGHT_SIM STATUS notLoaded' not in text:
        problems.append('the app did not say notLoaded')
    if 'LIGHT_SIM MISSING OK' not in text:
        problems.append('the page did not take its file without the library')
    return problems


def command_run(args) -> int:
    out = pathlib.Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    runtimes = ios_runtimes()
    for runtime in runtimes:
        say(f'runtime {runtime[2]} ({runtime[1]})')
    newest = runtimes[-1]
    simulator = Simulator(f'vq5-light-{args.family}', device_type(newest, args.family), newest[1], out)
    problems = []
    try:
        # The bundle of a debug build of the app (Signing.xcconfig), before any launch
        simulator.privacy(debug_bundle())
        library = FlutterTest(simulator.udid, 'library', out / 'library.log',
                              [f'--dart-define=IMMUCH360_LIGHT_SIM_STATES={args.states}'])
        code = library.finish(3600)
        say(f'library part: exit {code}')
        if code != 0:
            problems.append(f'the library part failed (exit {code})')
        problems += part_page(simulator, out, args.receive_states)
        problems += part_missing(simulator, out)
    finally:
        simulator.screenshot(out / 'last.png')
        simulator.shutdown()
    for problem in problems:
        say(f'PROBLEM: {problem}')
    say('all parts as expected' if not problems else f'{len(problems)} problems')
    return 1 if problems else 0


def command_floor(args) -> int:
    out = pathlib.Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    results = []
    for runtime in ios_runtimes():
        name = '.'.join(str(part) for part in runtime[0])
        simulator = Simulator(f'vq5-floor-{name}', device_type(runtime, 'iPhone'), runtime[1], out)
        simulator.privacy(debug_bundle())
        try:
            test = FlutterTest(simulator.udid, 'floor', out / f'floor-{name}.log', [])
            code = test.finish(3600)
            simulator.screenshot(out / f'floor-{name}.png')
        finally:
            simulator.shutdown()
        runs = code == 0 and bool(test.found(r'LIGHT_SIM READY'))
        results.append((runtime[0], runs))
        say(f'iOS {name}: the page {"runs" if runs else "does NOT run"} (exit {code})')
    working = [version for version, runs in results if runs]
    say('WebKit floor: ' + ('.'.join(str(part) for part in working[0]) if working else 'none of the runtimes'))
    return 0 if working else 1


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = parser.add_subparsers(dest='command', required=True)
    run_parser = sub.add_parser('run')
    run_parser.add_argument('--family', choices=['iPhone', 'iPad'], required=True)
    run_parser.add_argument('--out', required=True)
    run_parser.add_argument('--states', required=True)
    run_parser.add_argument('--receive-states', required=True)
    floor_parser = sub.add_parser('floor')
    floor_parser.add_argument('--out', required=True)
    args = parser.parse_args(argv)
    return command_run(args) if args.command == 'run' else command_floor(args)


if __name__ == '__main__':
    sys.exit(main())
