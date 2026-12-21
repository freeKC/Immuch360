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
      whose SHA-256 must be the one the app printed; part "close": a page that fails while UIKit presents it closes at
      once and the next page opens, idb swipes a ready page down (closed as "user"), then taps Start and presses Home
      during the sending (closed as "background"), and once the app is back no element of the page shows; part
      "missing": the app built for the simulator, its
      vorqalux_rx.framework moved out of it, signed again, launched: notLoaded, and the page still takes its file.
  light_sim.py floor --out DIR --only VERSION
      Part "floor" on the iOS runtime of VERSION (16.4: the runtime the job downloaded), on an iPhone: whether the page
      runs there (the element takes the file and plans its frame) or not, within FLOOR_BOOT_SECONDS for the boot and
      FLOOR_TEST_SECONDS for the build and the page, so that it reports before its step's limit. The lowest version
      where it runs is the WebKit floor of the notes (lightSendMinIos). One runtime a job: a run over every runtime of
      the Xcode 27 image never ended, twice (runs 50687470880 and 50701469717).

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

# The floor's runtime within the 60 minutes of its step (immuch360-ios-light-sim.yml): the first boot of a runtime the
# job downloaded took 5 min 15 s (iOS 16.4), the build and the page 17 min (run 50701469717)
FLOOR_BOOT_SECONDS = 600
FLOOR_TEST_SECONDS = 2400


def say(line: str) -> None:
    print(line, flush=True)


def run(command: list, **kwargs) -> subprocess.CompletedProcess:
    say('$ ' + ' '.join(str(part) for part in command))
    return subprocess.run(command, text=True, capture_output=True, **kwargs)


def simctl_json(*what: str) -> dict:
    return json.loads(subprocess.run(['xcrun', 'simctl', 'list', '-j', *what], text=True, capture_output=True,
                                     check=True).stdout)


def ios_runtimes() -> list:
    """The available iOS runtimes of the image, oldest first: (version tuple, identifier, name, device types). A runtime
    of one device only (com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4 on the Xcode 27 image) is left out"""
    found = []
    for runtime in simctl_json('runtimes')['runtimes']:
        general = re.search(r'\.SimRuntime\.iOS-\d+-\d+$', runtime.get('identifier', ''))
        if runtime.get('platform') == 'iOS' and runtime.get('isAvailable') and general:
            version = tuple(int(part) for part in runtime['version'].split('.'))
            found.append((version, runtime['identifier'], runtime['name'], runtime.get('supportedDeviceTypes', [])))
    return sorted(found)


def device_type(runtime: tuple, family: str) -> str:
    """A device type of [family] the runtime supports: the newest common model listed (an "iPhone 17", an "iPad Pro"),
    else the newest of any kind"""
    types = [kind for kind in runtime[3] if kind.get('productFamily') == family]
    if not types:
        raise SystemExit(f'no {family} device type for {runtime[2]}')
    common = [kind for kind in types if re.match(r'^(iPhone \d+( Pro)?|iPad Pro|iPad Air)\b', kind.get('name', ''))]
    chosen = (common or types)[-1]
    say(f'{family}: {chosen.get("name")} ({len(types)} {family} types on {runtime[2]})')
    return chosen['identifier']


class Simulator:
    def __init__(self, name: str, kind: str, runtime: str, out: pathlib.Path, boot_seconds: int = 900):
        self.out = out
        created = run(['xcrun', 'simctl', 'create', name, kind, runtime])
        if created.returncode != 0:
            raise SystemExit(f'simctl create: {created.stderr}')
        self.udid = created.stdout.strip()
        say(f'simulator {name}: {kind} on {runtime}, {self.udid}')
        run(['xcrun', 'simctl', 'boot', self.udid])
        try:
            booted = run(['xcrun', 'simctl', 'bootstatus', self.udid, '-b'], timeout=boot_seconds)
        except subprocess.TimeoutExpired:
            self.shutdown()
            raise SystemExit(f'the simulator did not boot in {boot_seconds} s')
        if booted.returncode != 0:
            raise SystemExit(f'the simulator did not boot: {booted.stderr}')

    def privacy(self, bundle: str) -> None:
        # No system prompt may stop a run: the camera and Photos answered before the launch
        for action, service in (('grant', 'camera'), ('grant', 'photos'), ('grant', 'photos-add')):
            result = run(['xcrun', 'simctl', 'privacy', self.udid, action, service, bundle])
            say(f'privacy {action} {service}: {result.returncode} {result.stderr.strip()}')

    def screenshot(self, path: pathlib.Path) -> bool:
        taken = run(['xcrun', 'simctl', 'io', self.udid, 'screenshot', str(path)])
        if taken.returncode != 0:
            say(f'screenshot {path.name}: {taken.returncode} {taken.stderr.strip()[:300]}')
        return taken.returncode == 0 and path.exists()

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

    def wait_for(self, text: str, seconds: float, after: int = 0) -> str | None:
        """The first line with [text] from line [after] on, within [seconds]"""
        end = time.time() + seconds
        seen = after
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


def _elements(tree) -> list:
    """Every element of idb's tree, the nested children included"""
    found = []
    for element in tree if isinstance(tree, list) else [tree]:
        if isinstance(element, dict):
            found.append(element)
            found += _elements(element.get('children') or [])
    return found


def find_in_tree(udid: str, labels: tuple, out: pathlib.Path, name: str) -> tuple | None:
    """The centre of the first element whose label is one of [labels] in idb's tree of the screen, in points"""
    for attempt in range(3):
        described = idb(udid, 'ui', 'describe-all', '--nested')
        (out / f'{name}-tree-{attempt}.json').write_text(described.stdout or described.stderr, encoding='utf-8')
        try:
            elements = _elements(json.loads(described.stdout))
        except json.JSONDecodeError:
            elements = []
        for element in elements:
            label = (element.get('AXLabel') or element.get('title') or '').strip()
            frame = element.get('frame') or {}
            if label in labels and frame.get('width', 0) > 0:
                return frame['x'] + frame['width'] / 2, frame['y'] + frame['height'] / 2
        time.sleep(1.5)
    return None


def _box(pixels: list) -> tuple | None:
    if len(pixels) < 30:
        return None
    xs = [x for x, _ in pixels]
    ys = [y for _, y in pixels]
    return min(xs), min(ys), max(xs), max(ys)


def find_on_screen(simulator: 'Simulator', which: str, scale: float, out: pathlib.Path) -> tuple | None:
    """The centre of the element's Start (its blue, #2f55d4, vorqalux-sender.js L395) or of "Choose another file" (the
    text of a secondary button, #cfd6ff, L398, on the line of Start or below it) in a screenshot, in points"""
    from PIL import Image  # pillow, installed by the workflow

    shot = out / f'{which}-find.png'
    if not simulator.screenshot(shot):
        return None
    image = Image.open(shot).convert('RGB')
    width, height = image.size
    data = image.load()

    def near(colour: tuple, rgb: tuple, tolerance: int) -> bool:
        return all(abs(a - b) <= tolerance for a, b in zip(colour, rgb))

    blue = [(x, y) for y in range(0, height, 2) for x in range(0, width, 2) if near(data[x, y], (47, 85, 212), 14)]
    start = _box(blue)
    say(f'{which}: Start box {start} in a {width}x{height} screenshot')
    if start is None:
        return None
    if which.endswith('start'):
        return (start[0] + start[2]) / 2 / scale, (start[1] + start[3]) / 2 / scale
    left, top, right, bottom = start
    for band in ((top - 12, bottom + 12, right + 4, width), (bottom + 4, min(height, bottom + 400), 0, width)):
        text = [(x, y) for y in range(max(0, band[0]), min(height, band[1]))
                for x in range(band[2], band[3]) if near(data[x, y], (207, 214, 255), 30)]
        box = _box(text)
        if box is not None:
            say(f'{which}: text box {box}')
            return (box[0] + box[2]) / 2 / scale, (box[1] + box[3]) / 2 / scale
    return None


def start_on_screen(simulator: 'Simulator', name: str, out: pathlib.Path) -> bool:
    """Whether the element's Start (its blue, #2f55d4) shows in a screenshot"""
    from PIL import Image  # pillow, installed by the workflow

    shot = out / f'{name}.png'
    if not simulator.screenshot(shot):
        return False
    image = Image.open(shot).convert('RGB')
    width, height = image.size
    data = image.load()
    blue = [(x, y) for y in range(0, height, 2) for x in range(0, width, 2)
            if all(abs(a - b) <= 14 for a, b in zip(data[x, y], (47, 85, 212)))]
    return _box(blue) is not None


def find_button(simulator: 'Simulator', labels: tuple, which: str, scale: float, out: pathlib.Path) -> tuple | None:
    """idb's accessibility tree first, the colours of the element in a screenshot then"""
    point = find_in_tree(simulator.udid, labels, out, which)
    if point is None:
        point = find_on_screen(simulator, which, scale, out)
    return point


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
    screens = test.found(r'LIGHT_SIM SCREEN (\{.*\})')
    scale = float(json.loads(screens[0].group(1)).get('scale', 3.0)) if screens else 3.0
    # "Choose another file": the element calls its hidden file input, which the page script answers
    choose = find_button(simulator, ('Choose another file',), 'choose', scale, out)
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
    start = find_button(simulator, ('Start',), 'start', scale, out)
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


def screen_points(test: FlutterTest) -> tuple:
    """The screen of the simulator in points, from the app's SCREEN line"""
    screens = test.found(r'LIGHT_SIM SCREEN (\{.*\})')
    reading = json.loads(screens[0].group(1)) if screens else {}
    native = float(reading.get('nativeScale') or reading.get('scale') or 3.0)
    return float(reading.get('nativeWidth', 1170)) / native, float(reading.get('nativeHeight', 2532)) / native


def part_close(simulator: Simulator, out: pathlib.Path) -> list:
    problems = []
    test = FlutterTest(simulator.udid, 'close', out / 'close.log', [])
    # A page that failed while UIKit still presented it: told at once, gone, and the next page opens
    if not test.wait_for('LIGHT_SIM EARLY GONE', 1500):
        early = test.found(r'LIGHT_SIM EARLY (\S+)')
        test.finish(60)
        return [f'the page that failed as it came: {early[0].group(1) if early else "no closing"}, no next page']
    say('a page that failed as it came: closed at once, the next one opened')
    simulator.screenshot(out / 'close-early-next.png')
    # A swipe down on the ready page: closed as the user's
    if not test.wait_for('LIGHT_SIM SWIPE NOW', 300):
        test.finish(60)
        return problems + ['no page to swipe']
    time.sleep(2)
    width, height = screen_points(test)
    since = len(test.lines)
    closed = None
    for duration in ('0.2', '0.1'):
        swiped = idb(simulator.udid, 'ui', 'swipe', f'{width / 2:.0f}', f'{height * 0.25:.0f}', f'{width / 2:.0f}',
                     f'{height * 0.75:.0f}', '--duration', duration)
        say(f'swipe down in {duration} s: {swiped.returncode} {swiped.stderr.strip()[:200]}')
        closed = test.wait_for('The light page closed: user', 30, after=since)
        if closed:
            break
    if closed and test.wait_for('LIGHT_SIM SWIPE OK', 60, after=since):
        say('the swipe down closed the page as the user\'s')
    else:
        problems.append('the swipe down did not close the page')
    # Home during a sending: closed as "background", nothing of the page on the return
    if not test.wait_for('LIGHT_SIM HOME START', 300, after=since):
        test.finish(60)
        return problems + ['no page for the Home button']
    time.sleep(2)
    scale = float(json.loads(test.found(r'LIGHT_SIM SCREEN (\{.*\})')[-1].group(1)).get('scale', 3.0))
    start = find_button(simulator, ('Start',), 'close-start', scale, out)
    if start is None:
        test.finish(60)
        return problems + ['idb found no Start for the Home button']
    since = len(test.lines)
    tap(simulator.udid, start)
    if not test.wait_for('LIGHT_SIM SENDING', 60, after=since):
        tap(simulator.udid, start)
        if not test.wait_for('LIGHT_SIM SENDING', 60, after=since):
            test.finish(60)
            return problems + ['the element did not start before the Home button']
    time.sleep(3)
    since = len(test.lines)
    home = idb(simulator.udid, 'ui', 'button', 'HOME')
    say(f'Home button: {home.returncode} {home.stderr.strip()[:200]}')
    if home.returncode != 0:
        other = run(['xcrun', 'simctl', 'launch', simulator.udid, 'com.apple.mobilesafari'])
        say(f'Safari opened over the app instead: {other.returncode} {other.stderr.strip()[:200]}')
    time.sleep(6)
    simulator.screenshot(out / 'close-home.png')
    back = idb(simulator.udid, 'launch', '--foreground-if-running', debug_bundle())
    say(f'the app back on the screen: {back.returncode} {back.stderr.strip()[:200]}')
    if back.returncode != 0:
        back = run(['xcrun', 'simctl', 'launch', simulator.udid, debug_bundle()])
        say(f'the app back by simctl: {back.returncode} {back.stdout.strip()} {back.stderr.strip()[:200]}')
    background = test.wait_for('The light page closed: background', 90, after=since)
    say(f'closing told: {background[background.index("The light"):] if background else "none"}')
    if not background:
        problems.append('leaving the screen did not close the page as "background"')
    if test.wait_for('LIGHT_SIM RETURNED', 120, after=since):
        time.sleep(2)
        if start_on_screen(simulator, 'close-returned', out):
            problems.append('the page shows again after the return')
        else:
            say('on the return: no element of the page on the screen')
    else:
        problems.append('the app did not come back')
    code = test.finish(300)
    say(f'close part: exit {code}')
    if code != 0:
        problems.append(f'the close part failed (exit {code})')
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
    # A debug app started without flutter writes its prints to the unified log, not to its console
    log = out / 'missing.log'
    with open(log, 'w', encoding='utf-8') as handle:
        stream = subprocess.Popen(['xcrun', 'simctl', 'spawn', simulator.udid, 'log', 'stream', '--style', 'compact',
                                   '--level', 'debug', '--predicate', 'eventMessage CONTAINS "LIGHT_SIM"'],
                                  stdout=handle, stderr=subprocess.STDOUT)
        time.sleep(3)
        launched = run(['xcrun', 'simctl', 'launch', '--terminate-running-process', simulator.udid, bundle])
        say(f'launched: {launched.returncode} {launched.stdout.strip()} {launched.stderr.strip()[:200]}')
        end = time.time() + 900
        text = ''
        while time.time() < end:
            time.sleep(3)
            text = log.read_text(encoding='utf-8', errors='replace')
            if 'LIGHT_SIM MISSING OK' in text or 'LIGHT_SIM CLOSED' in text:
                break
        time.sleep(3)
        text = log.read_text(encoding='utf-8', errors='replace')
        simulator.screenshot(out / 'missing.png')
        alive = run(['xcrun', 'simctl', 'spawn', simulator.udid, 'launchctl', 'list'])
        running = bundle in alive.stdout
        stream.send_signal(signal.SIGINT)
        try:
            stream.wait(timeout=30)
        except subprocess.TimeoutExpired:
            stream.kill()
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
    # The newest runtime for this family: an image may also hold a runtime of one device only (iOS 27.2 iPhone19-4)
    newest = [runtime for runtime in runtimes if any(kind.get('productFamily') == args.family for kind in runtime[3])][-1]
    say(f'{args.family} on {newest[2]}')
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
        problems += part_close(simulator, out)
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
        if not any(kind.get('productFamily') == 'iPhone' for kind in runtime[3]):
            continue
        if '.'.join(str(part) for part in runtime[0][:len(args.only.split('.'))]) != args.only:
            continue
        # The identifier's tail: two runtimes of one version (a runtime of one device) keep their own logs
        name = runtime[1].rsplit('.', 1)[-1]
        simulator = Simulator(f'vq5-floor-{name}', device_type(runtime, 'iPhone'), runtime[1], out,
                              boot_seconds=FLOOR_BOOT_SECONDS)
        simulator.privacy(debug_bundle())
        # PROBE (temporary, follow-up of 21 December 2026): the page's milestones and WebKit's errors, from the
        # unified log
        probe_log = out / f'floor-{name}-probe.log'
        probe_handle = open(probe_log, 'w', encoding='utf-8')
        probe_stream = subprocess.Popen(
            ['xcrun', 'simctl', 'spawn', simulator.udid, 'log', 'stream', '--style', 'compact', '--level', 'debug',
             '--predicate', 'eventMessage CONTAINS "LIGHTPROBE" OR (process BEGINSWITH "com.apple.WebKit" AND '
             '(messageType == error OR messageType == fault)) OR eventMessage CONTAINS "WebContent"'],
            stdout=probe_handle, stderr=subprocess.STDOUT)
        try:
            test = FlutterTest(simulator.udid, 'floor', out / f'floor-{name}.log', [])
            code = test.finish(FLOOR_TEST_SECONDS)
            simulator.screenshot(out / f'floor-{name}.png')
        finally:
            probe_stream.terminate()
            probe_handle.close()
            simulator.shutdown()
        lines = probe_log.read_text(encoding='utf-8', errors='replace').splitlines()
        say(f'PROBE {len(lines)} lines of the unified log')
        for line in [line for line in lines if 'LIGHTPROBE' in line][:200]:
            say('PROBE ' + line[:400])
        for line in [line for line in lines if 'LIGHTPROBE' not in line][:150]:
            say('PROBE-WEBKIT ' + line[:400])
        runs = code == 0 and bool(test.found(r'LIGHT_SIM READY'))
        results.append((runtime[0], runs))
        say(f'{runtime[2]}: the page {"runs" if runs else "does NOT run"} (exit {code})')
    if not results:
        say(f'no iOS {args.only} runtime with an iPhone on this image')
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
    floor_parser.add_argument('--only', required=True, help='one iOS version (16.4): the runtime the job downloaded')
    args = parser.parse_args(argv)
    return command_run(args) if args.command == 'run' else command_floor(args)


if __name__ == '__main__':
    sys.exit(main())
