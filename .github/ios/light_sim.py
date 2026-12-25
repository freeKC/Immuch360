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
      whose SHA-256 must be the one the app printed; part "export" (lot VQ6-SETTINGS-LIGHT): the export page of the
      settings, its Send by light, the code typed, the long warning and the sheet with nothing presented by UIKit and
      nothing asked of the service, then after Continue the light page presented with the sealed settings file, a
      screenshot of the sheet and of the page; part "close": a page that fails while UIKit presents it closes at
      once and the next page opens, idb swipes a ready page down (closed as "user"), then taps Start and presses Home
      during the sending (closed as "background"), and once the app is back no element of the page shows; part
      "missing": the app built for the simulator, its
      vorqalux_rx.framework moved out of it, signed again, launched: notLoaded, and the page still takes its file.
  light_sim.py floor --out DIR --only VERSION
      Part "floor" on the iOS runtime of VERSION (16.4: the runtime the job downloaded), on an iPhone: whether the page
      runs there (the element takes the file and plans its frame) or not, within FLOOR_BOOT_SECONDS for the boot,
      FLOOR_WARMUP_SECONDS for Settings and the privacy answers, FLOOR_TEST_SECONDS for the build and the page and
      FLOOR_EVIDENCE_SECONDS for the system log, so that it reports before its step's limit. The lowest version where
      it runs is the WebKit floor of the notes (lightSendMinIos). One runtime a job: a run over every runtime of the
      Xcode 27 image never ended, twice (runs 50687470880 and 50701469717). Each round keeps its evidence, green or
      red: every command with its output and exit code (commands.log), the time of each step, Settings launched and
      shown before the app is installed (the simulator really ready), the simulator's system log of the round
      (SpringBoard, FrontBoard, runningboard, WebKit, the app), the app's process as the Mac sees it, the crash reports
      that name the app, a screenshot at the failure; and its verdict line says which happened: the simulator refused
      or lost the launch, the app started and crashed, the app ran and the page stayed silent, or the page ran and
      failed its check (floor_verdict).

  light_sim.py receive --family iPhone|iPad --out DIR --states URL
      Receive by light (lot VQ5-IOS-RX, mobile/integration_test/light_receive_ios_test.dart): one simulator of that
      family on the newest iOS runtime of the image, and one launch of the app per part of RECEIVE_PARTS, each with the
      access to Photos it needs set before it (simctl privacy, the app stopped first: no system prompt stops a run).
      The simulator has no camera: the debug build's test frame source replays the states of send_states (a photo, a
      plain file, a settings file, served at URL) through the camera's own Swift submit path, and the receive page does
      the rest: the offer, Receive tapped, the landing. "photo-full": the JPEG in Photos and in the album Immuch360,
      read back (its SHA-256); "photo-addonly": in Photos without an album; "readback": that photo read back with full
      access, in no album Immuch360; "photo-none": Photos refused, the JPEG kept in the app; "files": a plain file kept
      under Application Support and Save to Files presented, then a settings .json kept as a plain file; "settings"
      (lot VQ6-SETTINGS-LIGHT): from the first restore page, Receive by light in its settings mode with the code the
      debug build is given (SETTINGS_LIGHT_CODE), a settings file sealed with it (.github/ios/settings-light-accounts.json)
      through the Swift path, Receive, and the restore page with its preview and no passphrase, nothing landed. A
      screenshot at each landing and at the sheet.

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
RECEIVE_TEST = 'integration_test/light_receive_ios_test.dart'
# The parts of Receive by light (light_sim.py receive): the access to Photos set before each launch of the app, and the
# line the part prints when everything in it went as expected
RECEIVE_PARTS = (
    ('photo-full', (('grant', 'photos'), ('grant', 'photos-add')), 'LIGHT_SIM RX PART photo-full ok'),
    ('photo-addonly', (('revoke', 'photos'), ('grant', 'photos-add')), 'LIGHT_SIM RX PART photo-addonly ok'),
    ('readback', (('grant', 'photos'), ('grant', 'photos-add')), 'LIGHT_SIM RX PART readback ok'),
    ('photo-none', (('revoke', 'photos'), ('revoke', 'photos-add')), 'LIGHT_SIM RX PART photo-none ok'),
    ('files', (('grant', 'photos'), ('grant', 'photos-add')), 'LIGHT_SIM RX PART files ok'),
    # Settings by light (lot VQ6-SETTINGS-LIGHT): the restore page with the code, nothing landed
    ('settings', (('grant', 'photos'), ('grant', 'photos-add')), 'LIGHT_SIM RX PART settings ok'),
)
# The code the receive page's settings mode shows in the debug build, the one .github/ios/settings-light-accounts.json is
# sealed with (a test code, never a real one), and the one the part "export" types
SETTINGS_LIGHT_CODE = 'K7M2Q9XRTH'
# The part "export" of Send by light: the build is there already, the page opens without a sending
EXPORT_PART_SECONDS = 2700
# One part: the first builds the app (about 30 minutes on the runner), the others reuse the build
RECEIVE_PART_SECONDS = 2700
DEFINES = ['--dart-define=IMMUCH360_LIGHT_LINK=true']

# The floor's runtime within the 60 minutes of its step (immuch360-ios-light-sim.yml): the first boot of a runtime the
# job downloaded took 5 min 15 s (iOS 16.4), the build and the page 17 min (run 50701469717)
FLOOR_BOOT_SECONDS = 600
# Settings launched and shown, then the app's privacy answers (one of them took 87 s in run 51050874414)
FLOOR_WARMUP_SECONDS = 300
FLOOR_TEST_SECONDS = 2400
# The system log of the round read back, the app stopped, the simulator shut down
FLOOR_EVIDENCE_SECONDS = 300

# A system app: its launch tells a simulator that launches apps from one that only says it booted
SETTINGS = 'com.apple.Preferences'
# flutter test could not start the app (run 51050874414: FBSOpenApplicationServiceErrorDomain code=4)
LAUNCH_FAILED = ('Unable to launch', 'FBSOpenApplicationServiceErrorDomain', 'Unable to start the app')
# The app's process ended under flutter test
APP_LOST = ('Lost connection to device', 'Service protocol connection closed', 'the Dart VM Service was not discovered')
TEST_FAILED = LAUNCH_FAILED + APP_LOST + ('[E]', 'TimeoutException', 'Some tests failed')
# WebKit's own lines about the page, in the system log: what the page did before it posted anything
WEBKIT_MILESTONES = (
    ('didCommitLoadForFrame', 'page committed'),
    ('didFinishDocumentLoadForFrame', 'document loaded'),
    ('didFinishLoadForFrame', 'page loaded'),
    ('didFailProvisionalLoadForFrame', 'load failed'),
    ('didFailLoadForFrame', 'load failed'),
    ('didBecomeUnresponsive', 'web process unresponsive'),
    ('didBecomeResponsive', 'web process responsive again'),
    ('LightPage:', 'the light page said'),
)

# Every command of a floor round, its exit code, its time and its whole output (light_sim.py floor sets it)
TRANSCRIPT: pathlib.Path | None = None


def say(line: str) -> None:
    print(line, flush=True)


def run(command: list, keep_output: bool = True, **kwargs) -> subprocess.CompletedProcess:
    """[command], said, and written to TRANSCRIPT with its exit code, its time and its output ([keep_output] False: an
    output kept in a file of its own). A command past its timeout is written down too, then raised"""
    line = ' '.join(str(part) for part in command)
    say('$ ' + line)
    began = time.time()
    try:
        result = subprocess.run(command, text=True, capture_output=True, **kwargs)
    except subprocess.TimeoutExpired as error:
        _transcribe(line, f'timed out after {time.time() - began:.1f} s', f'{error.stdout or ""}', f'{error.stderr or ""}')
        raise
    stdout = result.stdout if keep_output else f'({len(result.stdout or "")} characters, kept in their own file)'
    _transcribe(line, f'exit {result.returncode} in {time.time() - began:.1f} s', stdout or '', result.stderr or '')
    return result


def _transcribe(line: str, end: str, stdout: str, stderr: str) -> None:
    if TRANSCRIPT is None:
        return
    with open(TRANSCRIPT, 'a', encoding='utf-8') as handle:
        handle.write(f'{time.strftime("%Y-%m-%dT%H:%M:%S")} $ {line}\n  {end}\n')
        for name, text in (('stdout', stdout), ('stderr', stderr)):
            if text.strip():
                handle.write(f'  {name}:\n' + ''.join(f'    {part}\n' for part in text.rstrip('\n').split('\n')))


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
        # The seconds of each step, for the round's verdict
        self.times: dict = {}
        began = time.time()
        created = run(['xcrun', 'simctl', 'create', name, kind, runtime])
        self.times['create'] = round(time.time() - began, 1)
        if created.returncode != 0:
            raise SystemExit(f'simctl create: {created.stderr}')
        self.udid = created.stdout.strip()
        say(f'simulator {name}: {kind} on {runtime}, {self.udid}')
        began = time.time()
        run(['xcrun', 'simctl', 'boot', self.udid])
        self.times['boot'] = round(time.time() - began, 1)
        began = time.time()
        try:
            booted = run(['xcrun', 'simctl', 'bootstatus', self.udid, '-b'], timeout=boot_seconds)
        except subprocess.TimeoutExpired:
            self.shutdown()
            raise SystemExit(f'the simulator did not boot in {boot_seconds} s')
        self.times['bootstatus'] = round(time.time() - began, 1)
        say(f'booted: create {self.times["create"]} s, boot {self.times["boot"]} s, '
            f'bootstatus {self.times["bootstatus"]} s')
        if booted.returncode != 0:
            raise SystemExit(f'the simulator did not boot: {booted.stderr}')

    def warm_up(self, path: pathlib.Path, seconds: float) -> dict:
        """Settings launched, shown in a screenshot and closed, before the app is installed: a simulator that says it
        booted may not launch apps yet. {'ok', 'note'}, and the seconds of each step in times"""
        began = time.time()
        try:
            launched = run(['xcrun', 'simctl', 'launch', self.udid, SETTINGS], timeout=max(30.0, seconds - 60))
            note = f'exit {launched.returncode} {(launched.stdout + launched.stderr).strip()[:300]}'
            ok = launched.returncode == 0
        except subprocess.TimeoutExpired:
            note, ok = 'no answer', False
        self.times['settings'] = round(time.time() - began, 1)
        time.sleep(3)
        began = time.time()
        shown = self.screenshot(path)
        self.times['settings screenshot'] = round(time.time() - began, 1)
        try:
            run(['xcrun', 'simctl', 'terminate', self.udid, SETTINGS], timeout=60)
        except subprocess.TimeoutExpired:
            say('simctl terminate Settings: no answer in 60 s')
        note = (f'Settings: simctl launch {note} after {self.times["settings"]} s, screenshot '
                f'{path.name if shown else "NOT taken"}')
        say(note)
        return {'ok': ok, 'note': note}

    def privacy(self, bundle: str, timeout: float | None = None) -> None:
        # No system prompt may stop a run: the camera and Photos answered before the launch
        began = time.time()
        for action, service in (('grant', 'camera'), ('grant', 'photos'), ('grant', 'photos-add')):
            result = run(['xcrun', 'simctl', 'privacy', self.udid, action, service, bundle], timeout=timeout)
            say(f'privacy {action} {service}: {result.returncode} {result.stderr.strip()}')
        self.times['privacy'] = round(time.time() - began, 1)

    def screenshot(self, path: pathlib.Path) -> bool:
        try:
            taken = run(['xcrun', 'simctl', 'io', self.udid, 'screenshot', str(path)], timeout=120)
        except subprocess.TimeoutExpired:
            say(f'screenshot {path.name}: no answer in 120 s')
            return False
        if taken.returncode != 0:
            say(f'screenshot {path.name}: {taken.returncode} {taken.stderr.strip()[:300]}')
        return taken.returncode == 0 and path.exists()

    def terminate(self, bundle: str) -> None:
        """The app stopped before a shutdown, which would otherwise kill it and write a report that is no crash (lot
        IOS-61-RESUBMIT, run 51132726370: XPC_EXIT_REASON_SIGTERM_TIMEOUT)"""
        try:
            run(['xcrun', 'simctl', 'terminate', self.udid, bundle], timeout=60)
        except subprocess.TimeoutExpired:
            say(f'simctl terminate {bundle}: no answer in 60 s')
        time.sleep(3)

    def shutdown(self) -> None:
        run(['xcrun', 'simctl', 'shutdown', self.udid])


class FlutterTest:
    """flutter test of one part in the background, its output kept and searched as it comes"""

    def __init__(self, udid: str, part: str, log: pathlib.Path, extra: list, test: str = TEST):
        self.log = log
        self.lines: list = []
        self.handle = open(log, 'w', encoding='utf-8')
        command = ['mise', 'exec', '--', 'flutter', 'test', test, '-d', udid, '--reporter', 'expanded', *DEFINES,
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

    def finish(self, seconds: float, on_line=None) -> int:
        """The exit code of flutter test, killed after [seconds]; [on_line] sees each line as it comes"""
        end = time.time() + seconds
        seen = 0
        while self.process.poll() is None and time.time() < end:
            while on_line and seen < len(self.lines):
                on_line(self.lines[seen])
                seen += 1
            time.sleep(0.5)
        if self.process.poll() is None:
            self.process.kill()
        code = self.process.wait()
        self.reader.join(10)
        while on_line and seen < len(self.lines):
            on_line(self.lines[seen])
            seen += 1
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


def log_predicate(bundle: str) -> str:
    """The lines of the simulator's system log a floor round keeps: SpringBoard's and runningboard's errors and every
    line of theirs that names the app, FrontBoard, runningboard, WebKit, and the app's own lines"""
    return ' OR '.join([
        'subsystem BEGINSWITH "com.apple.FrontBoard"',
        'subsystem BEGINSWITH "com.apple.runningboard"',
        '(process == "SpringBoard" AND (messageType == error OR messageType == fault))',
        '(process == "runningboardd" AND (messageType == error OR messageType == fault))',
        'subsystem == "com.apple.WebKit"',
        'process BEGINSWITH "com.apple.WebKit"',
        f'eventMessage CONTAINS[c] "{bundle}"',
        'eventMessage CONTAINS "LightPage"',
        'eventMessage CONTAINS "LIGHT_SIM"',
    ])


class SystemLog:
    """The simulator's system log (log stream) of the whole round, from before Settings to after the test"""

    def __init__(self, udid: str, path: pathlib.Path, bundle: str):
        self.path = path
        self.handle = open(path, 'w', encoding='utf-8')
        command = ['xcrun', 'simctl', 'spawn', udid, 'log', 'stream', '--style', 'compact', '--level', 'info',
                   '--predicate', log_predicate(bundle)]
        say('$ ' + ' '.join(command) + ' &')
        self.process = subprocess.Popen(command, stdout=self.handle, stderr=subprocess.STDOUT,
                                        stdin=subprocess.DEVNULL, start_new_session=True)

    def stop(self) -> None:
        self.process.terminate()
        try:
            self.process.wait(timeout=20)
        except subprocess.TimeoutExpired:
            self.process.kill()
        self.handle.close()
        say(f'system log of the round: {self.path.stat().st_size} bytes in {self.path.name}')


def log_show(udid: str, since: str, path: pathlib.Path, bundle: str, seconds: float) -> str:
    """The same lines read back from the simulator's log store since [since] (what a stalled stream may have missed)"""
    try:
        shown = run(['xcrun', 'simctl', 'spawn', udid, 'log', 'show', '--style', 'compact', '--info', '--start', since,
                     '--predicate', log_predicate(bundle)], keep_output=False, timeout=seconds)
        text = shown.stdout + shown.stderr
    except subprocess.TimeoutExpired as error:
        text = f'{error.stdout or ""}\nlog show: no end in {seconds} s\n'
    path.write_text(text, encoding='utf-8')
    return text


def app_processes(listing: str, udid: str) -> list:
    """The processes of the apps installed in simulator [udid], in a "ps -Ao pid,args" listing of the Mac: [pid,
    command]. A simulator's apps are processes of the Mac under the simulator's folder; launchctl inside the simulator
    gave false readings on these runners (lot IOS-61-RESUBMIT, run 51079782021)"""
    marker = f'/Devices/{udid}/data/Containers/Bundle/Application/'
    found = []
    for line in listing.splitlines():
        fields = line.strip().split(None, 1)
        if len(fields) == 2 and fields[0].isdigit() and marker in fields[1]:
            found.append([int(fields[0]), fields[1]])
    return found


class ProcessWatch:
    """The app's process on the Mac every 3 s of the round: when each pid was first and last seen"""

    def __init__(self, udid: str, since: float):
        self.udid = udid
        self.since = since
        self.seen: dict = {}
        self.done = threading.Event()
        self.thread = threading.Thread(target=self._watch, daemon=True)
        self.thread.start()

    def _watch(self) -> None:
        while not self.done.is_set():
            try:
                listing = subprocess.run(['ps', '-Aww', '-o', 'pid,args'], text=True, capture_output=True, timeout=30).stdout
            except (OSError, subprocess.SubprocessError):
                listing = ''
            now = round(time.time() - self.since, 1)
            for pid, command in app_processes(listing, self.udid):
                self.seen.setdefault(pid, [command, now, now])[2] = now
            self.done.wait(3)

    def stop(self, path: pathlib.Path) -> list:
        self.done.set()
        self.thread.join(40)
        lines = [f'pid {pid}: seen from {first} s to {last} s of the round: {command}'
                 for pid, (command, first, last) in sorted(self.seen.items())]
        path.write_text('\n'.join(lines or ['no process of an installed app seen']) + '\n', encoding='utf-8')
        for line in lines or ['no process of an installed app seen']:
            say(f'process: {line}')
        return lines


def report_dirs() -> list:
    home = pathlib.Path.home()
    return [home / 'Library/Logs/DiagnosticReports', home / 'Library/Logs/DiagnosticReports/Retired']


def reports_since(since: float) -> list:
    """The crash reports of the Mac written since [since] (a simulator's app writes its own there)"""
    found = []
    for folder in report_dirs():
        if folder.is_dir():
            for path in folder.iterdir():
                try:
                    if path.is_file() and path.suffix in ('.ips', '.crash') and path.stat().st_mtime >= since:
                        found.append(path)
                except OSError:
                    pass
    return sorted(found)


def _report_summary(body: dict) -> str:
    exception = body.get('exception') or {}
    parts = [' '.join(part for part in (exception.get('type'), f'({exception["signal"]})' if exception.get('signal')
                                        else '', exception.get('subtype')) if part)]
    termination = body.get('termination') or {}
    if termination:
        parts.append(f'termination {termination.get("namespace", "")} {termination.get("indicator", "")}'.strip())
    for image, messages in (body.get('asi') or {}).items():
        parts.append(f'{image}: {" ".join(str(message) for message in messages)}')
    images = body.get('usedImages') or []
    threads = body.get('threads') or []
    index = body.get('faultingThread', 0)
    if isinstance(index, int) and 0 <= index < len(threads):
        thread = threads[index]
        label = thread.get('queue') or thread.get('name') or ''
        frames = []
        for frame in (thread.get('frames') or [])[:8]:
            image_index = frame.get('imageIndex')
            image = images[image_index].get('name', '?') if isinstance(image_index, int) and \
                0 <= image_index < len(images) else '?'
            frames.append(f'{image} {frame["symbol"]}' if frame.get('symbol') else
                          f'{image} +{frame.get("imageOffset", "?")}')
        parts.append(f'thread {index}' + (f' ({label})' if label else '') + ': ' + ', '.join(frames))
    return '; '.join(part for part in parts if part)


def classify_report(path: pathlib.Path, bundle: str, executable: str) -> list:
    """[kind, summary]: "crash" (a report of the app's process: its exception, termination, faulting thread and first
    frames), "stopped" (the app stopped by the job and slow to quit, a SIGTERM timeout of launchd: no crash),
    "killed" (a jetsam report that names the app), "mentions" (another report that names the app) or "other\""""
    text = path.read_text(encoding='utf-8', errors='replace')
    first, _, rest = text.partition('\n')
    try:
        header = json.loads(first)
    except ValueError:
        header = {}
    try:
        body = json.loads(rest)
    except ValueError:
        body = {}
    kind = str(header.get('bug_type', ''))
    names = {str(header.get(key, '')) for key in ('app_name', 'name', 'procName')}
    mine = header.get('bundleID') == bundle or (executable and (executable in names or
                                                                path.name.startswith(f'{executable}-')))
    if kind != '298' and mine:
        if (body.get('termination') or {}).get('indicator') == 'XPC_EXIT_REASON_SIGTERM_TIMEOUT':
            return ['stopped', 'stopped by the job and slow to quit (XPC_EXIT_REASON_SIGTERM_TIMEOUT)']
        summary = _report_summary(body) if body else ' '.join(
            line.strip() for line in text.splitlines()
            if line.startswith(('Exception Type', 'Termination Reason', 'Triggered by Thread')))
        return ['crash', summary or 'a report of the app (no exception read)']
    if bundle in text:
        return ['killed' if kind == '298' else 'mentions', f'{",".join(sorted(names - {""}))} names the app']
    return ['other', '']


def built_app() -> tuple:
    """The bundle identifier and executable of the app flutter test built for the simulator, or ('', '')"""
    for app in sorted((MOBILE / 'build' / 'ios' / 'iphonesimulator').glob('*.app')):
        try:
            return app_of(app)
        except (OSError, KeyError, plistlib.InvalidFileException):
            continue
    return '', ''


def _first_time(line: str) -> str:
    match = re.match(r'\d{4}-\d\d-\d\d \d\d:\d\d:\d\d(\.\d+)?', line)
    return match.group(0)[11:] if match else ''


def page_milestones(page: list, system: str) -> str:
    """What the page did, from its LIGHT_SIM lines and WebKit's lines: did the page load, did it get a rendering
    update (light.js posts a "size" error when none came in 10 s, else prepares the element), did the element plan"""
    said = []
    for pattern, meaning in WEBKIT_MILESTONES:
        lines = [line for line in system.splitlines() if pattern in line]
        if lines and meaning not in ' '.join(said):
            said.append(f'{meaning} {_first_time(lines[0])}'.strip() + (f' ({len(lines)} lines)' if len(lines) > 1
                                                                          else ''))
    webkit = ', '.join(said) if said else 'no line of WebKit about the page in the system log'
    posted = [line.split(' ', 1)[0] for line in page if line.split(' ', 1)[0] in
              ('PREPARED', 'PLAN', 'ERROR', 'TAKEN', 'STATE')]
    script = f'the page posted {", ".join(dict.fromkeys(posted))}' if posted else 'the page posted nothing'
    sizes = [line for line in page if line.startswith('ERROR size')]
    if sizes:
        update = f'no rendering update ({sizes[0][6:200]})'
    elif 'PREPARED' in posted or 'PLAN' in posted:
        update = 'a rendering update came (the element was prepared)'
    else:
        update = 'rendering update unknown'
    plans = [line for line in page if line.startswith('PLAN')]
    plan = f'last plan {plans[-1][5:300]}' if plans else 'no plan'
    return f'WebKit: {webkit}; {script}; {update}; {plan}'


def floor_verdict(evidence: dict) -> list:
    """[kind, sentence] of a floor round from its evidence ({lines: the output of flutter test, exit, system: the
    system log, reports: [{name, kind, summary}], process: whether the app's process was seen, warmup: {ok, note},
    bundle}): "ran"; "crash" (the app started and crashed); "simulator" (not ready: Settings did not launch);
    "launch" (the simulator refused or lost the launch); "build" (no app to launch); "silent" (the app ran and the
    page stayed silent); "page" (the page ran and failed its check)"""
    lines = evidence.get('lines') or []
    system = evidence.get('system') or ''
    bundle = evidence.get('bundle') or ''
    page = [line[line.index('LIGHT_SIM ') + 10:] for line in lines if 'LIGHT_SIM ' in line]
    if evidence.get('exit') == 0 and 'READY' in page:
        plans = [line for line in page if line.startswith('PLAN')]
        return ['ran', f'the page ran: {plans[-1] if plans else "READY"}']
    crashes = [report for report in evidence.get('reports') or [] if report.get('kind') == 'crash']
    if crashes:
        return ['crash', f'the app started and crashed: {crashes[0]["name"]}: {crashes[0]["summary"]}']
    warmup = evidence.get('warmup') or {}
    if not warmup.get('ok', True):
        return ['simulator', f'the simulator was not ready: {warmup.get("note", "")}']
    process = 'the process of the app was seen' if evidence.get('process') else 'no process of the app seen'
    lost = next((line.strip() for line in lines if any(mark in line for mark in APP_LOST)), None)
    if lost and page:
        return ['crash', f'the app started and its process ended ({lost[:200]}), no crash report of the app; '
                         f'{process}; {page_milestones(page, system)}']
    refused = [line.strip() for line in lines if any(mark in line for mark in LAUNCH_FAILED)]
    if refused or (not page and not evidence.get('process')):
        if not refused and not any('Xcode build done' in line for line in lines):
            errors = [line.strip() for line in lines if 'rror' in line]
            return ['build', f'no app to launch: {errors[-1][:300] if errors else "the build did not end"}']
        words = ('fail', 'error', 'denied', 'unable', 'timed out', 'timeout', 'bootstrap', 'invalid', 'terminat')
        told = [line.strip()[:400] for line in system.splitlines()
                if bundle and bundle.lower() in line.lower() and any(word in line.lower() for word in words)]
        system_said = ' | '.join(told[:3]) if told else 'no FrontBoard, SpringBoard or runningboard line names the app'
        return ['launch', f'the simulator refused or lost the launch ({" ".join(refused)[:400] or "no line of the app"}'
                          f'); {process}; system: {system_said}']
    milestones = page_milestones(page, system)
    if not any(line.startswith('PLAN') for line in page):
        return ['silent', f'the app ran and the page stayed silent: {process}; {milestones}']
    failure = next((line.strip() for line in lines if 'TimeoutException' in line or 'Expected:' in line), '')
    return ['page', f'the page ran and failed its check: {milestones}' + (f'; {failure[:200]}' if failure else '')]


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


def part_export(simulator: Simulator, out: pathlib.Path) -> list:
    """Part "export" (lot VQ6-SETTINGS-LIGHT): the export page reaches the light page only through the sheet; a
    screenshot of the sheet and of the page"""
    shots = {'sheet': False, 'page': False}

    def on_line(line: str) -> None:
        if 'LIGHT_SIM EXPORT SHEET' in line and not shots['sheet']:
            shots['sheet'] = True
            time.sleep(1)
            simulator.screenshot(out / 'export-sheet.png')
        if 'LIGHT_SIM EXPORT PAGE' in line and not shots['page']:
            shots['page'] = True
            time.sleep(1)
            simulator.screenshot(out / 'export-page.png')

    test = FlutterTest(simulator.udid, 'export', out / 'export.log', [])
    code = test.finish(EXPORT_PART_SECONDS, on_line=on_line)
    ok = any('LIGHT_SIM EXPORT ok' in line for line in test.lines)
    say(f'export part: exit {code}, {"as expected" if ok and code == 0 else "NOT as expected"}')
    if ok and code == 0:
        return []
    return [f'the export part failed (exit {code}, "LIGHT_SIM EXPORT ok" {"seen" if ok else "not seen"})']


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
        problems += part_export(simulator, out)
        problems += part_close(simulator, out)
        problems += part_missing(simulator, out)
    finally:
        simulator.screenshot(out / 'last.png')
        simulator.shutdown()
    for problem in problems:
        say(f'PROBLEM: {problem}')
    say('all parts as expected' if not problems else f'{len(problems)} problems')
    return 1 if problems else 0


def receive_part(simulator: 'Simulator', out: pathlib.Path, bundle: str, part: str, privacy: tuple, done: str,
                 extra: list) -> tuple:
    """One part of Receive by light: the app stopped, the access to Photos of the part set, then the part's launch,
    with a screenshot at each landing and at the sheet: (problems, the lines of the run)"""
    simulator.terminate(bundle)
    for action, service in privacy:
        result = run(['xcrun', 'simctl', 'privacy', simulator.udid, action, service, bundle], timeout=300)
        say(f'privacy {action} {service}: {result.returncode} {result.stderr.strip()}')
    shots = {'n': 0}

    def on_line(line: str) -> None:
        if 'LIGHT_SIM RX LANDED' in line or 'LIGHT_SIM RX SHEET' in line:
            shots['n'] += 1
            simulator.screenshot(out / f'receive-{part}-{shots["n"]}.png')

    test = FlutterTest(simulator.udid, part, out / f'receive-{part}.log', extra, test=RECEIVE_TEST)
    code = test.finish(RECEIVE_PART_SECONDS, on_line=on_line)
    ok = any(done in line for line in test.lines)
    say(f'receive part {part}: exit {code}, {"as expected" if ok and code == 0 else "NOT as expected"}')
    if ok and code == 0:
        return [], test
    return [f'the receive part {part} failed (exit {code}, "{done}" {"seen" if ok else "not seen"})'], test


def command_receive(args) -> int:
    out = pathlib.Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    newest = [runtime for runtime in ios_runtimes()
              if any(kind.get('productFamily') == args.family for kind in runtime[3])][-1]
    say(f'Receive by light, {args.family} on {newest[2]}')
    simulator = Simulator(f'vq5-receive-{args.family}', device_type(newest, args.family), newest[1], out)
    bundle = debug_bundle()
    problems = []
    asset = None
    try:
        # The camera answered before any launch; Photos is set by each part
        simulator.privacy(bundle)
        for part, privacy, done in RECEIVE_PARTS:
            extra = [f'--dart-define=IMMUCH360_LIGHT_SIM_STATES={args.states}']
            if part == 'settings':
                extra.append(f'--dart-define=IMMUCH360_SETTINGS_LIGHT_CODE_FOR_TEST={SETTINGS_LIGHT_CODE}')
            if part == 'readback':
                if asset is None:
                    problems.append('no photo of the add-only part to read back')
                    continue
                extra.append(f'--dart-define=IMMUCH360_LIGHT_SIM_ASSET={asset}')
            found, test = receive_part(simulator, out, bundle, part, privacy, done, extra)
            problems += found
            if part == 'photo-addonly':
                landed = test.found(r'LIGHT_SIM RX LANDED photos (\S+)')
                asset = landed[0].group(1) if landed else None
                say(f'the add-only photo: {asset}')
    finally:
        simulator.screenshot(out / 'receive-last.png')
        simulator.shutdown()
    for problem in problems:
        say(f'PROBLEM: {problem}')
    say('Receive by light: all parts as expected' if not problems else f'Receive by light: {len(problems)} problems')
    return 1 if problems else 0


def floor_round(runtime: tuple, name: str, out: pathlib.Path, bundle: str) -> tuple:
    """One floor round on [runtime], its evidence kept under [out]: (verdict, exit code of flutter test)"""
    began = time.time()
    since = time.strftime('%Y-%m-%d %H:%M:%S')
    evidence = {'bundle': bundle, 'lines': [], 'exit': None, 'system': '', 'reports': [], 'process': False,
                'warmup': {'ok': True}}
    steps: dict = {}
    try:
        simulator = Simulator(f'vq5-floor-{name}', device_type(runtime, 'iPhone'), runtime[1], out,
                              boot_seconds=FLOOR_BOOT_SECONDS)
    except SystemExit as error:
        simulator = None
        evidence['warmup'] = {'ok': False, 'note': f'{error}'}
    if simulator is not None:
        log = SystemLog(simulator.udid, out / f'system-{name}.log', bundle)
        watch = ProcessWatch(simulator.udid, began)
        test = None
        failure = {'shot': False}

        def on_line(line: str) -> None:
            if not failure['shot'] and any(mark in line for mark in TEST_FAILED):
                failure['shot'] = True
                shot = out / f'floor-{name}-failure.png'
                say(f'failure seen at {time.time() - began:.0f} s of the round: {line.strip()[:200]}; screenshot '
                    f'{shot.name if simulator.screenshot(shot) else "NOT taken"}')

        try:
            evidence['warmup'] = simulator.warm_up(out / f'warmup-{name}.png', FLOOR_WARMUP_SECONDS)
            try:
                simulator.privacy(bundle, timeout=FLOOR_WARMUP_SECONDS / 4)
            except subprocess.TimeoutExpired as error:
                evidence['warmup'] = {'ok': False, 'note': f'{evidence["warmup"]["note"]}; simctl privacy: no answer '
                                                           f'in {error.timeout} s'}
            test_began = time.time()
            test = FlutterTest(simulator.udid, 'floor', out / f'floor-{name}.log', [])
            evidence['exit'] = test.finish(FLOOR_TEST_SECONDS, on_line=on_line)
            steps['test'] = round(time.time() - test_began, 1)
            simulator.screenshot(out / f'floor-{name}.png')
        except (OSError, subprocess.SubprocessError) as error:
            # A command of the simulator that never answered: the round still ends with its evidence and verdict
            say(f'the round stopped: {error!r}')
            if test is None:
                evidence['warmup'] = {'ok': False, 'note': f'the round stopped before the app: {error!r}'}
        finally:
            evidence['lines'] = list(test.lines) if test is not None else []
            evidence['process'] = bool(watch.stop(out / f'processes-{name}.txt'))
            evidence['system'] = log_show(simulator.udid, since, out / f'system-{name}-show.log', bundle,
                                          FLOOR_EVIDENCE_SECONDS)
            log.stop()
            simulator.terminate(bundle)
            simulator.shutdown()
            steps = {**simulator.times, **steps}
        evidence['system'] = log.path.read_text(encoding='utf-8', errors='replace') + '\n' + evidence['system']
    # The crash reports of the round that name the app, copied into the artifact
    _, executable = built_app()
    listed = []
    for path in reports_since(began - 5):
        kind, summary = classify_report(path, bundle, executable)
        listed.append(f'{kind}: {path.name}' + (f': {summary}' if summary else ''))
        if kind != 'other':
            evidence['reports'].append({'name': path.name, 'kind': kind, 'summary': summary})
            folder = out / f'reports-{name}'
            folder.mkdir(exist_ok=True)
            shutil.copy(path, folder / path.name)
    (out / f'reports-{name}.txt').write_text('\n'.join(listed or ['no crash report written in the round']) + '\n',
                                             encoding='utf-8')
    say(f'crash reports of the round: {len(listed)}, {len(evidence["reports"])} naming the app')
    verdict = floor_verdict(evidence)
    say('steps: ' + ', '.join(f'{step} {seconds} s' for step, seconds in steps.items()))
    say(f'VERDICT {runtime[2]}: {verdict[0]}: {verdict[1]}')
    (out / f'verdict-{name}.json').write_text(json.dumps({
        'runtime': runtime[2], 'kind': verdict[0], 'verdict': verdict[1], 'exit': evidence['exit'],
        'steps': steps, 'warmup': evidence['warmup'], 'process': evidence['process'],
        'reports': evidence['reports']}, indent=1, ensure_ascii=False) + '\n', encoding='utf-8')
    return verdict, evidence['exit']


def command_floor(args) -> int:
    global TRANSCRIPT
    out = pathlib.Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    TRANSCRIPT = out / 'commands.log'
    TRANSCRIPT.touch()
    bundle = debug_bundle()
    results = []
    for runtime in ios_runtimes():
        if not any(kind.get('productFamily') == 'iPhone' for kind in runtime[3]):
            continue
        if '.'.join(str(part) for part in runtime[0][:len(args.only.split('.'))]) != args.only:
            continue
        # The identifier's tail: two runtimes of one version (a runtime of one device) keep their own logs
        name = runtime[1].rsplit('.', 1)[-1]
        verdict, code = floor_round(runtime, name, out, bundle)
        runs = verdict[0] == 'ran'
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
    receive_parser = sub.add_parser('receive')
    receive_parser.add_argument('--family', choices=['iPhone', 'iPad'], required=True)
    receive_parser.add_argument('--out', required=True)
    receive_parser.add_argument('--states', required=True)
    args = parser.parse_args(argv)
    if args.command == 'receive':
        return command_receive(args)
    return command_run(args) if args.command == 'run' else command_floor(args)


if __name__ == '__main__':
    sys.exit(main())
