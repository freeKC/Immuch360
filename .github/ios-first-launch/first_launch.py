#!/usr/bin/env python3
"""First launch of the iOS app in new simulators, before the paid build of a release: the job "First launch" of
.github/workflows/immuch360-ios-check.yml (lot IOS-LAUNCH-INFRA, from the job of release-61-ios-b, lot IOS-61-RESUBMIT).

ITS LIMIT: it runs a DEBUG build of the app in a SIMULATOR. Apple reviews the RELEASE build on a real iPhone or iPad,
with another compiler mode for the Dart code (AOT, not JIT), optimised Swift, real memory limits and the launch
watchdog. A green run says that the app starts and stays up in a simulator; it cannot clear a release build on a
device (App Store 3.4.10, build 48, passed the same launches and was rejected: "The app crashed after the initial
launch").

The app is the closest build to the App Store build that a simulator takes: the same sources, Xcode and iOS SDK, the
light transfer off as in codemagic.yaml (no VORQALUX library, no page of Send by light, no Receive by light), built by
"flutter build ios --simulator --debug" (Flutter builds no release or profile app for a simulator), so in the Debug
configuration, for the arm64 simulator, signed for the simulator only and with the bundle identifier of a debug build.

The simulators are made ready by .github/ios/light_sim.py, the driver the lots of the light transfer made sturdy (no
other waiting here): created, booted, "simctl bootstatus" waited for, then Settings launched and shown before the app
is installed, since a simulator that says it booted may not launch an app yet (an iOS 16.4 simulator needed 73 to
105 s for its first app). One simulator runs at a time, shut down and deleted before the next one boots (two booted for
an hour starved the runner of run 51032681069). The devices are the newest "iPhone NN Pro" and "iPad Pro 13-inch (Mn)"
of the newest runtime, chosen by their number (see pick), the same in every run of an image.

  idle     BLOCKING. On a new iPhone, then a new iPad: a fresh install, no permission answered, then a first launch
           and a second (cold) launch without a tap, each watched WATCH seconds, the app's process read every SAMPLE
           seconds; the app's own log (its stdout and stderr, and its lines of the simulator's log), a screenshot at the
           end of each launch and every crash report kept. A launch that ends, or a crash report of the app, fails it.
  path     REPORTED ONLY, never fails the job (until it is steady): the first screens with Maestro on a new iPhone and
           a new iPad, each step followed by a check that the app still runs: the notification prompt answered
           "Allow"; the welcome page's "Restore settings from a file" and its file picker opened; a relaunch and
           "Connect a TV or computer"; a relaunch and "Use without a server" with the photo prompt answered "Allow Full
           Access"; a generated 48 MP photo found on the timeline (its tile read from the screen, not a fixed place) and
           opened in the viewer; Home and back; a cold relaunch. Maestro's driver is started once after each boot,
           before the steps, and a flow that ends on "iOS driver not ready in time" runs once more.
  verdict  the summary of a run: fails when an idle launch failed or did not run on a device, or when a crash report of
           the app came during the idle launches; the path and its crash reports are reported (a warning), never
           blocking. Writes summary.md (and the job summary) and first-launch.json, which the release kit reads.
  cleanup  the simulators of the run deleted (those a phase left), the screenshots made PNG

The tools for the tests (no simulator needed):
  pick --runtimes FILE             the devices of a run, from the JSON of "xcrun simctl list -j runtimes"
  screen --hierarchy FILE          what a Maestro hierarchy shows: the app, a system prompt, the switcher, nothing
  tile --hierarchy FILE [--screenshot BMP]
                                   the point of the generated photo's tile, in points
  photo --screenshot BMP           whether the generated photo fills the middle of a screenshot (the viewer)
  reports --dir DIR --bundle ID --executable NAME
                                   the crash reports of a folder that belong to the app
"""
from __future__ import annotations

import argparse
import json
import os
import pathlib
import re
import shutil
import struct
import subprocess
import sys
import time
import zlib

# The driver of the light transfer's simulator workflow: its simulators, their readiness and crash reports
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1] / 'ios'))
import light_sim  # noqa: E402

# Each idle launch is watched 150 s, the app's process read every 5 s. The tests shorten them and the pauses
# (FIRST_LAUNCH_WATCH, FIRST_LAUNCH_SAMPLE, FIRST_LAUNCH_PAUSE_SCALE); the job never sets them
WATCH = float(os.environ.get('FIRST_LAUNCH_WATCH') or 150)
SAMPLE = float(os.environ.get('FIRST_LAUNCH_SAMPLE') or 5)
PAUSE_SCALE = float(os.environ.get('FIRST_LAUNCH_PAUSE_SCALE') or 1)
# light_sim.py's limits for the boot and for Settings (a new simulator of the image boots in a few minutes)
BOOT_SECONDS = 900
WARMUP_SECONDS = 300
FAMILIES = ('iphone', 'ipad')
LABELS = {'iphone': 'iPhone', 'ipad': 'iPad'}
# The model of each family: the newest "iPhone NN Pro" and the newest "iPad Pro 13-inch (Mn)" the runtimes offer,
# chosen by their number and never by the order simctl lists them in (a probe got another iPhone in each job)
MODELS = {'iphone': re.compile(r'^iPhone (\d+) Pro$'), 'ipad': re.compile(r'^iPad Pro 13-inch \(M(\d+)\)$')}
FALLBACK = {'iphone': re.compile(r'^iPhone (\d+)'), 'ipad': re.compile(r'^iPad Pro .*?(\d+)')}
# The generated photo: a plain magenta no camera photo of the simulator holds
PHOTO_SIZE = (8064, 6048)
WELCOME = 'Use without a server'
TIMELINE = 'Tab 1 of 4'
SWITCHER = ('SBSwitcherWindow', 'AppSwitcherContentView')
# The system prompts of the path: photos and notifications (answered by flows/answer-prompts.yaml when they come late)
PROMPTS = ('Allow Full Access', 'Allow Access to All Photos', 'Would Like to Send You Notifications')
# Maestro's first hierarchy of a simulator just booted (run 51203550105 of release-61-ios-b)
DRIVER_LATE = 'iOS driver not ready in time'
# A crash report that fails the idle launches: a report of the app's process, or a kill by the system naming it
BLOCKING_REPORTS = ('crash', 'killed')


def say(text: str) -> None:
    print(text, flush=True)


def run(command: list, timeout: float = 600, keep_output: bool = True, **kwargs) -> subprocess.CompletedProcess:
    """[command] through light_sim.py's run (said, and written to commands.log of the run), 124 after [timeout]"""
    try:
        return light_sim.run(command, keep_output=keep_output, timeout=timeout, **kwargs)
    except subprocess.TimeoutExpired as error:
        out = error.stdout if isinstance(error.stdout, str) else ''
        return subprocess.CompletedProcess(command, 124, out, f'timeout after {timeout} s')


def pause(seconds: float) -> None:
    time.sleep(seconds * PAUSE_SCALE)


def version_key(text: str) -> tuple:
    return tuple(int(part) for part in re.findall(r'\d+', text or ''))


# ---------------------------------------------------------------- the devices


def pick(listing: dict) -> dict:
    """The device type and the runtime of each family, the same for the same image whatever the order of the listing"""
    runtimes = [runtime for runtime in listing.get('runtimes', [])
                if runtime.get('isAvailable', True) and (runtime.get('platform') == 'iOS' or
                                                         str(runtime.get('name', '')).startswith('iOS'))]
    chosen = {}
    for family in FAMILIES:
        kinds = {}
        for runtime in runtimes:
            for kind in runtime.get('supportedDeviceTypes', []):
                if str(kind.get('productFamily', '')).lower() == family:
                    kinds[kind['identifier']] = kind['name']
        best = None
        for pattern in (MODELS[family], FALLBACK[family]):
            ranked = sorted(((int(match.group(1)), name, identifier) for identifier, name in kinds.items()
                             if (match := pattern.match(name))), reverse=True)
            if ranked:
                best = ranked[0]
                break
        if best is None:
            continue
        _, name, identifier = best
        supporting = [runtime for runtime in runtimes
                      if any(kind['identifier'] == identifier for kind in runtime.get('supportedDeviceTypes', []))]
        runtime = max(supporting, key=lambda r: (version_key(r.get('version', '')), r.get('buildversion', ''),
                                                 r.get('identifier', '')))
        chosen[family] = {'device': name, 'type': identifier, 'runtime': runtime.get('name'),
                          'runtime_id': runtime.get('identifier'), 'build': runtime.get('buildversion')}
    return chosen


# ---------------------------------------------------------------- Maestro's hierarchy


def nodes(tree: dict) -> list:
    """(x0, y0, x1, y1, text, depth) of every node of a Maestro hierarchy that has bounds"""
    found = []

    def walk(node: dict, depth: int) -> None:
        attributes = node.get('attributes', {}) or {}
        match = re.match(r'\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]', attributes.get('bounds') or '')
        text = ' '.join(filter(None, (attributes.get('text'), attributes.get('accessibilityText'),
                                      attributes.get('title'), attributes.get('resource-id')))).strip()
        if match:
            x0, y0, x1, y1 = map(int, match.groups())
            found.append((x0, y0, x1, y1, text, depth))
        for child in node.get('children', []) or []:
            walk(child, depth + 1)

    walk(tree, 0)
    return found


def screen_size(tree: dict) -> tuple:
    items = nodes(tree)
    return (max((x1 for _, _, x1, _, _, _ in items), default=0), max((y1 for _, _, _, y1, _, _ in items), default=0))


def screen_state(tree: dict) -> dict:
    """What the hierarchy shows: 'switcher' when the system's window switcher holds the screen, 'prompt' when a system
    prompt of photos or notifications is up, 'app' when the app's own texts are there (beyond its name and the status
    bar), else 'empty' (the launch screen, or no tree)"""
    items = nodes(tree)
    texts = [text for *_, text, _ in items if text]
    if any(any(word in text for word in SWITCHER) for text in texts):
        return {'state': 'switcher', 'texts': texts}
    if any(any(word in text for word in PROMPTS) for text in texts):
        return {'state': 'prompt', 'texts': texts}
    status = re.compile(r'(battery|Wi-Fi|signal|Cellular|SSID|^\d{1,2}:\d\d|^(Mon|Tue|Wed|Thu|Fri|Sat|Sun) )', re.I)
    width, height = screen_size(tree)
    own = [text for x0, y0, x1, y1, text, _ in items
           if text and not status.search(text) and not (x0 <= 0 and y0 <= 0 and x1 >= width and y1 >= height)
           and not text.endswith('-Debug')]
    return {'state': 'app' if own else 'empty', 'texts': texts}


def has_text(tree: dict, wanted: str) -> bool:
    return any(wanted in text for *_, text, _ in nodes(tree))


def header_point(tree: dict) -> tuple | None:
    """Under the first day header of the timeline (a text with a year, wider than half the screen), 40 points right of
    the left edge and 40 points below it: inside the first tile"""
    width, _ = screen_size(tree)
    heads = sorted((y0, y1) for x0, y0, x1, y1, text, _ in nodes(tree)
                   if re.search(r'\b20\d\d\b', text) and (x1 - x0) > width / 2 and (y1 - y0) < 200)
    if not heads:
        return None
    return (40, heads[0][1] + 40)


# ---------------------------------------------------------------- screenshots (BMP from simctl io screenshot)


def read_bmp(data: bytes) -> tuple:
    """(width, height, pixel(x, y) -> (r, g, b)) of an uncompressed 24 or 32 bit BMP"""
    if data[:2] != b'BM':
        raise ValueError('not a BMP file')
    offset = struct.unpack('<I', data[10:14])[0]
    width, height = struct.unpack('<ii', data[18:26])
    bits = struct.unpack('<H', data[28:30])[0]
    compression = struct.unpack('<I', data[30:34])[0]
    if bits not in (24, 32) or compression not in (0, 3):
        raise ValueError(f'BMP of {bits} bits, compression {compression}: not read')
    masks = (0xFF0000, 0xFF00, 0xFF)
    if compression == 3:
        masks = struct.unpack('<III', data[54:66])
    shifts = [(mask & -mask).bit_length() - 1 for mask in masks]
    stride = ((bits * abs(width) + 31) // 32) * 4
    step = bits // 8
    bottom_up = height > 0
    rows = abs(height)

    def pixel(x: int, y: int) -> tuple:
        row = rows - 1 - y if bottom_up else y
        at = offset + row * stride + x * step
        value = int.from_bytes(data[at:at + step], 'little')
        return tuple((value & mask) >> shift for mask, shift in zip(masks, shifts))

    return abs(width), rows, pixel


def is_photo_colour(rgb: tuple) -> bool:
    r, g, b = rgb[:3]
    return r >= 200 and b >= 200 and g <= 80


def photo_block(data: bytes, cell: int = 8) -> tuple | None:
    """The middle (x, y) in pixels of the largest area of the generated photo's colour on a screenshot, or None"""
    width, height, pixel = read_bmp(data)
    columns, rows = width // cell, height // cell
    marked = set()
    for row in range(rows):
        for column in range(columns):
            samples = [pixel(column * cell + dx, row * cell + dy) for dx in (1, cell // 2, cell - 2)
                       for dy in (1, cell // 2, cell - 2)]
            if sum(is_photo_colour(s) for s in samples) >= 8:
                marked.add((column, row))
    best = None
    seen = set()
    for start in marked:
        if start in seen:
            continue
        stack, cells = [start], []
        seen.add(start)
        while stack:
            column, row = stack.pop()
            cells.append((column, row))
            for near in ((column + 1, row), (column - 1, row), (column, row + 1), (column, row - 1)):
                if near in marked and near not in seen:
                    seen.add(near)
                    stack.append(near)
        if best is None or len(cells) > len(best):
            best = cells
    if not best or len(best) < 9:
        return None
    xs = [column for column, _ in best]
    ys = [row for _, row in best]
    return ((min(xs) + max(xs) + 1) * cell // 2, (min(ys) + max(ys) + 1) * cell // 2)


def photo_share(data: bytes) -> float:
    """The share of the middle of a screenshot (the middle third across, the middle fifth down) in the photo's colour"""
    width, height, pixel = read_bmp(data)
    points = [(x, y) for x in range(width // 3, 2 * width // 3, 6) for y in range(2 * height // 5, 3 * height // 5, 6)]
    if not points:
        return 0.0
    return sum(is_photo_colour(pixel(x, y)) for x, y in points) / len(points)


def tile_point(tree: dict, screenshot: bytes | None) -> tuple | None:
    """The point, in the points of Maestro's hierarchy, of the generated photo's tile: where its colour is on the
    screenshot when it is there, else under the first day header"""
    width, _ = screen_size(tree)
    if screenshot and width:
        block = photo_block(screenshot)
        if block:
            pixels = read_bmp(screenshot)[0]
            scale = pixels / width
            return (round(block[0] / scale), round(block[1] / scale))
    return header_point(tree)


# ---------------------------------------------------------------- crash reports


def app_reports(since: float, bundle: str, executable: str, dirs: list | None = None) -> list:
    """[{name, kind, summary, time, path}] of the crash reports written since [since] (light_sim.py's reading: 'crash',
    'stopped' by the job and slow to quit, 'killed' by the system, 'mentions' or 'other')"""
    found = []
    for path in reports_since(since, dirs):
        kind, summary = light_sim.classify_report(path, bundle, executable)
        found.append({'name': path.name, 'kind': kind, 'summary': summary, 'time': path.stat().st_mtime,
                      'path': str(path)})
    return found


def reports_since(since: float, dirs: list | None = None) -> list:
    if dirs is None:
        return light_sim.reports_since(since)
    found = []
    for folder in dirs:
        if folder.is_dir():
            for path in folder.iterdir():
                if path.is_file() and path.suffix in ('.ips', '.crash') and path.stat().st_mtime >= since:
                    found.append(path)
    return sorted(found)


# ---------------------------------------------------------------- a run


class Run:
    """The state of a run in OUT: results.json (devices, app, phases and their steps)"""

    def __init__(self, out: pathlib.Path):
        self.out = out
        self.out.mkdir(parents=True, exist_ok=True)
        self.path = out / 'results.json'
        self.data = json.loads(self.path.read_text(encoding='utf-8')) if self.path.exists() else {
            'devices': {}, 'phases': [], 'simulators': [], 'started': time.time()}

    def save(self) -> None:
        self.path.write_text(json.dumps(self.data, indent=1) + '\n', encoding='utf-8')


def processes_of(udid: str, executable: str) -> list:
    """The pids of [executable] among the processes of the apps of simulator [udid] (light_sim.py's reading of "ps",
    which launchctl gave false readings for; Maestro's driver is an app of the simulator too)"""
    try:
        listing = subprocess.run(['ps', '-Aww', '-o', 'pid,args'], text=True, capture_output=True, timeout=60).stdout
    except (OSError, subprocess.SubprocessError):
        return []
    return [pid for pid, command in light_sim.app_processes(listing, udid) if f'.app/{executable}' in command]


class AppLog:
    """The app's lines of the simulator's log, and SpringBoard's and runningboard's lines that name it, from the boot to
    the shutdown"""

    def __init__(self, udid: str, bundle: str, executable: str, path: pathlib.Path):
        self.path = path
        self.handle = open(path, 'a', encoding='utf-8')
        predicate = (f'process == "{executable}" OR ((process == "SpringBoard" OR process == "runningboardd") AND '
                     f'eventMessage CONTAINS[c] "{bundle}")')
        command = ['xcrun', 'simctl', 'spawn', udid, 'log', 'stream', '--style', 'compact', '--level', 'debug',
                   '--predicate', predicate]
        say('$ ' + ' '.join(command) + ' &')
        self.process = subprocess.Popen(command, stdout=self.handle, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL,
                                        start_new_session=True)

    def stop(self) -> None:
        self.process.terminate()
        try:
            self.process.wait(timeout=20)
        except subprocess.TimeoutExpired:
            self.process.kill()
        self.handle.close()


class Device:
    """A new simulator of one family for one phase, made ready by light_sim.py, the app's log running"""

    def __init__(self, family: str, record: dict, app: pathlib.Path, state: Run, phase: str,
                 flows: pathlib.Path | None = None):
        self.family = family
        self.record = record
        self.app = app
        self.flows = flows
        self.state = state
        self.out = state.out / f'{phase}-{family}'
        self.out.mkdir(parents=True, exist_ok=True)
        self.bundle, self.executable = light_sim.app_of(app)
        self.steps = []
        # What the flows did on their own since the last step (a flow run again), added to the next step's note
        self.events = []
        self.simulator = None
        self.log = None
        self.ready = {}
        self.name = f'first-launch-{phase}-{family}'

    def start(self) -> bool:
        """light_sim.py's simulator: created, booted, bootstatus, Settings launched and shown before the app"""
        try:
            self.simulator = light_sim.Simulator(self.name, self.record['type'], self.record['runtime_id'], self.out,
                                                 boot_seconds=BOOT_SECONDS)
        except SystemExit as error:
            self.step('simulator ready', False, f'{error}', check_alive=False, shot=False)
            return False
        self.state.data['simulators'].append(self.simulator.udid)
        self.state.save()
        self.log = AppLog(self.simulator.udid, self.bundle, self.executable, self.out / 'app-system.log')
        warm = self.simulator.warm_up(self.out / '00-settings.png', WARMUP_SECONDS)
        self.ready = {**self.simulator.times, 'settings_ok': warm['ok'], 'note': warm['note']}
        say(f'  {self.family}: {self.record["device"]} on {self.record["runtime"]} ({self.simulator.udid}), ready: '
            f'{warm["note"]}')
        return True

    def stop(self) -> None:
        """The app stopped, its log ended, the simulator shut down and deleted before the next one boots"""
        if self.simulator is None:
            return
        simctl('terminate', self.simulator.udid, self.bundle, timeout=60)
        pause(3)
        if self.log is not None:
            self.log.stop()
        self.simulator.shutdown()
        deleted = simctl('delete', self.simulator.udid, timeout=300)
        if deleted.returncode == 0 and self.simulator.udid in self.state.data['simulators']:
            self.state.data['simulators'].remove(self.simulator.udid)
            self.state.save()
        say(f'  {self.family}: shut down and deleted ({deleted.returncode})')

    @property
    def udid(self) -> str:
        return self.simulator.udid if self.simulator else ''

    def env(self, **extra: str) -> dict:
        return {'APP_ID': self.bundle, **extra}

    def fresh_install(self) -> bool:
        simctl('terminate', self.udid, self.bundle, timeout=60)
        simctl('uninstall', self.udid, self.bundle, timeout=300)
        installed = simctl('install', self.udid, str(self.app), timeout=600)
        simctl('privacy', self.udid, 'reset', 'all', self.bundle, timeout=120)
        say(f'  {self.family}: fresh install {installed.returncode} {installed.stderr.strip()[:200]}')
        return installed.returncode == 0

    def launch(self, number: int | None = None) -> tuple:
        """simctl launch, the app's stdout and stderr into files of their own: (ok, pid, output)"""
        command = ['launch']
        if number is not None:
            command += [f'--stdout={self.out / f"launch-{number}-stdout.txt"}',
                        f'--stderr={self.out / f"launch-{number}-stderr.txt"}']
        launched = simctl(*command, self.udid, self.bundle, timeout=180)
        match = re.search(r':\s*(\d+)\s*$', launched.stdout.strip())
        return launched.returncode == 0, int(match.group(1)) if match else None, \
            (launched.stdout + launched.stderr).strip()[:300]

    def alive(self) -> bool:
        return bool(processes_of(self.udid, self.executable))

    def step(self, name: str, ok: bool, note: str = '', check_alive: bool = True, shot: bool = True, **extra) -> bool:
        running = self.alive() if check_alive else None
        if shot and self.simulator is not None:
            screenshot(self.udid, self.out / f'{len(self.steps) + 1:02d}-{name}.bmp')
        passed = ok and (running is not False)
        if self.events:
            note = '; '.join(filter(None, [note, *self.events]))
            self.events = []
        self.steps.append({'step': name, 'ok': passed, 'alive': running, 'note': note, 'time': time.time(), **extra})
        say(f'  {self.family} {name}: {"ok" if passed else "FAILED"}, app running {running}' +
            (f', {note}' if note else ''))
        return passed

    def wait_for(self, wanted: str, seconds: float, label: str) -> tuple:
        """Reads the hierarchy until WANTED is in it; answers a system prompt that came late; brings the app to the
        front when the system switcher holds the screen. (found, note)"""
        deadline = time.time() + seconds
        events = []
        started = time.time()
        index = 0
        while True:
            index += 1
            tree = hierarchy(self.udid, self.out / f'hierarchy-{label}-{index:02d}.json')
            state = screen_state(tree)
            if has_text(tree, wanted):
                events.append(f'"{wanted}" read after {round(time.time() - started)} s')
                return True, '; '.join(events)
            if state['state'] == 'prompt' and self.flows is not None:
                kind = 'photo' if any('Photo' in text or 'photo' in text for text in state['texts']) else 'notification'
                code, _ = flow(self, 'answer-prompts')
                events.append(f'a late {kind} prompt answered at {round(time.time() - started)} s (exit {code})')
                if time.time() <= deadline:
                    continue
            elif state['state'] == 'switcher':
                events.append(f'the system switcher held the screen at {round(time.time() - started)} s: app brought '
                              f'to the front')
                self.launch()
            elif state['state'] == 'empty':
                events.append(f'empty tree at {round(time.time() - started)} s')
            if time.time() > deadline:
                events.append(f'"{wanted}" not read in {round(seconds)} s')
                return False, '; '.join(events[-6:])
            pause(8)


def simctl(*arguments: str, timeout: float = 300) -> subprocess.CompletedProcess:
    return run(['xcrun', 'simctl', *arguments], timeout=timeout)


def screenshot(udid: str, path: pathlib.Path) -> bytes | None:
    taken = simctl('io', udid, 'screenshot', '--type=bmp', str(path), timeout=120)
    if taken.returncode != 0 or not path.exists():
        return None
    return path.read_bytes()


def maestro_bin() -> str:
    return str(pathlib.Path.home() / '.maestro' / 'bin' / 'maestro')


def hierarchy(udid: str, path: pathlib.Path) -> dict:
    done = run([maestro_bin(), '--device', udid, 'hierarchy'], timeout=600, keep_output=False)
    text = done.stdout
    start = text.find('{')
    try:
        tree = json.loads(text[start:]) if start >= 0 else {}
    except ValueError:
        tree = {}
    path.write_text(json.dumps(tree, indent=1) if tree else text + '\n--- stderr\n' + done.stderr, encoding='utf-8')
    return tree


def flow(device: Device, name: str, **env: str) -> tuple:
    """Runs the Maestro flow NAME; once more when it ended on Maestro's late driver, or when it failed while a system
    prompt holds the screen (the prompt answered first: the notification prompt came over the welcome page after the
    page was read, run 51937755259); (exit code, its output)"""
    output = ''
    code = 1
    for attempt in (1, 2):
        logs = device.out / 'maestro' / (name if attempt == 1 else f'{name}-again')
        logs.mkdir(parents=True, exist_ok=True)
        command = [maestro_bin(), '--device', device.udid, 'test']
        for key, value in device.env(**env).items():
            command += ['-e', f'{key}={value}']
        # Absolute: Maestro runs in the flow's log folder (a relative path failed every flow, run 51079782021)
        command += ['--debug-output', str(logs / 'debug'), '--test-output-dir', str(logs / 'test'),
                    str(device.flows / f'{name}.yaml')]
        done = run(command, timeout=900, cwd=str(logs))
        output = done.stdout + done.stderr
        code = done.returncode
        (logs / 'maestro.log').write_text(output, encoding='utf-8')
        say(f'::group::flow {name}, attempt {attempt}: exit {code}')
        say('\n'.join(line for line in output.splitlines()
                      if re.search(r'COMPLETED|FAILED|WARNED|SKIPPED|Error', line)))
        say('::endgroup::')
        if code == 0 or attempt == 2:
            break
        if DRIVER_LATE in output:
            device.events.append(f'{name}: Maestro\'s driver was late, the flow run again')
            continue
        if name == 'answer-prompts':
            break
        state = screen_state(hierarchy(device.udid, device.out / f'hierarchy-{name}-failed.json'))
        if state['state'] != 'prompt':
            break
        kind = 'photo' if any('Photo' in text or 'photo' in text for text in state['texts']) else 'notification'
        answered, _ = flow(device, 'answer-prompts')
        device.events.append(f'a {kind} prompt answered, the flow run again (answer-prompts exit {answered})')
    return code, output


def phase(name: str):
    """A phase over the two families, one new simulator at a time; its results saved after each device"""
    def decorate(function):
        def wrapper(args) -> int:
            state = Run(pathlib.Path(args.out))
            light_sim.TRANSCRIPT = state.out / 'commands.log'
            light_sim.TRANSCRIPT.touch()
            app = pathlib.Path(args.app).resolve()
            flows = pathlib.Path(args.flows).resolve() if getattr(args, 'flows', None) else None
            if not state.data['devices']:
                listing = json.loads(simctl('list', '-j', 'runtimes').stdout or '{}')
                (state.out / 'simctl-runtimes.json').write_text(json.dumps(listing, indent=1), encoding='utf-8')
                state.data['devices'] = pick(listing)
                state.save()
            failed = False
            for family in FAMILIES:
                if args.family and family != args.family:
                    continue
                record = state.data['devices'].get(family)
                if record is None:
                    say(f'::error::no {family} on the runtimes of this image')
                    failed = True
                    continue
                device = Device(family, record, app, state, name, flows)
                started = time.time()
                say(f'{name} on {record["device"]}, {record["runtime"]} ({record["build"]})')
                try:
                    if device.start():
                        function(device)
                except Exception as error:  # noqa: BLE001 - written in the results, the other device still runs
                    device.steps.append({'step': 'error', 'ok': False, 'alive': None, 'note': repr(error)[:300],
                                         'time': time.time()})
                    say(f'  error: {error!r}')
                finally:
                    device.stop()
                ok = bool(device.steps) and all(step['ok'] for step in device.steps)
                failed = failed or not ok
                state.data['phases'].append({'phase': name, 'family': family, 'start': started, 'end': time.time(),
                                             'ok': ok, 'steps': device.steps, 'bundle': device.bundle,
                                             'executable': device.executable, 'ready': device.ready,
                                             'udid': device.udid})
                state.save()
            if name == 'path':
                # Reported only until it is steady: it never fails the job
                say(f'the path: {"every step passed" if not failed else "NOT every step passed"} (reported only)')
                return 0
            return 1 if failed else 0
        return wrapper
    return decorate


def watch_launch(device: Device, number: int) -> bool:
    """Launch [number] of the app, without a tap, watched WATCH seconds: the app's process read every SAMPLE seconds,
    the crash reports of the app read at the end, a screenshot"""
    began = time.time()
    launched, pid, output = device.launch(number)
    samples = 0
    seen = 0
    ended_at = None
    # At least one reading, however long simctl took to answer
    while samples == 0 or time.time() - began < WATCH:
        time.sleep(SAMPLE)
        pids = processes_of(device.udid, device.executable)
        samples += 1
        running = (pid in pids) if pid else bool(pids)
        if running:
            seen += 1
        elif ended_at is None:
            ended_at = round(time.time() - began, 1)
    watched = round(time.time() - began, 1)
    reports = [report for report in app_reports(began - 1, device.bundle, device.executable)
               if report['kind'] in BLOCKING_REPORTS]
    ok = launched and ended_at is None and seen > 0 and not reports
    if not launched:
        note = f'simctl launch failed: {output}'
    elif ended_at is not None:
        note = f'NOT RUNNING {ended_at} s after the launch (pid {pid}, watched {watched} s)'
    else:
        note = f'pid {pid} running at each of {samples} checks, {SAMPLE:g} s apart, watched {watched} s'
    for report in reports:
        note += f'; {report["kind"]} report {report["name"]}: {report["summary"]}'
    return device.step(f'idle launch {number}', ok, note, watched=watched, pid=pid)


@phase('idle')
def phase_idle(device: Device) -> None:
    if not device.step('fresh install', device.fresh_install(), check_alive=False):
        return
    for number in (1, 2):
        watch_launch(device, number)
        simctl('terminate', device.udid, device.bundle, timeout=60)
        pause(5)


def make_photo(folder: pathlib.Path) -> pathlib.Path:
    """One photo of 48 MP made here: a magenta field with a white grid, as a JPEG (sips scales a small PNG up)"""
    folder.mkdir(parents=True, exist_ok=True)
    seed = folder / 'seed.png'
    width, height = 400, 300
    rows = bytearray()
    for y in range(height):
        rows.append(0)
        for x in range(width):
            rows += b'\xff\xff\xff' if (x % 100 < 2 or y % 100 < 2) else b'\xff\x00\xff'

    def chunk(kind: bytes, data: bytes) -> bytes:
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data) & 0xFFFFFFFF)

    seed.write_bytes(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', width, height, 8, 2, 0, 0, 0)) +
                     chunk(b'IDAT', zlib.compress(bytes(rows), 6)) + chunk(b'IEND', b''))
    photo = folder / 'generated-48mp.jpg'
    made = run(['sips', '-s', 'format', 'jpeg', '-z', str(PHOTO_SIZE[1]), str(PHOTO_SIZE[0]), str(seed),
                '--out', str(photo)], timeout=300)
    if made.returncode != 0 or not photo.is_file():
        raise RuntimeError(f'sips: {made.stderr.strip()[:300]}')
    return photo


@phase('path')
def phase_path(device: Device) -> None:
    photo = make_photo(device.state.out / 'media')
    added = simctl('addmedia', device.udid, str(photo), timeout=900)
    # Maestro's driver started once after the boot, before the steps (minutes on a new simulator), its time not counted
    warm = time.time()
    hierarchy(device.udid, device.out / 'hierarchy-driver.json')
    device.ready['maestro_driver'] = round(time.time() - warm, 1)
    say(f'  {device.family}: photo added ({added.returncode}), Maestro ready in {device.ready["maestro_driver"]} s')
    if not device.step('fresh install', device.fresh_install(), check_alive=False):
        return
    device.launch()
    code, output = flow(device, 'p1-notifications')
    answered = bool(re.search(r'Tap on (\(Optional\) )?"Allow"\.\.\. COMPLETED', output))
    found, note = device.wait_for(WELCOME, 300, 'welcome')
    if not device.step('first launch, notification prompt, welcome page', code == 0 and found,
                       f'prompt {"answered Allow" if answered else "not seen"}; {note}'):
        return
    code, _ = flow(device, 'p2-restore')
    if not device.step('Restore settings from a file, the file picker opened', code == 0):
        return
    # The picker is closed by a relaunch: the swipe that closes the iPhone's sheet missed the iPad's (run 51203550105)
    simctl('terminate', device.udid, device.bundle, timeout=60)
    device.launch()
    found, note = device.wait_for(WELCOME, 240, 'relaunch-1')
    code, _ = flow(device, 'p3-connect-tv') if found else (1, '')
    if not device.step('relaunch, Connect a TV or computer', found and code == 0, note):
        return
    simctl('terminate', device.udid, device.bundle, timeout=60)
    device.launch()
    found, note = device.wait_for(WELCOME, 240, 'relaunch-2')
    code, output = flow(device, 'p4-without-server') if found else (1, '')
    granted = bool(re.search(r'Tap on .*Allow Full Access.*COMPLETED', output))
    timeline, note2 = device.wait_for(TIMELINE, 120, 'timeline')
    if not device.step('Use without a server, photo prompt, timeline', found and code == 0 and timeline,
                       f'photo prompt {"answered Allow Full Access" if granted else "not seen"}; {note}; {note2}'):
        return
    pause(10)
    tree = hierarchy(device.udid, device.out / 'hierarchy-tiles.json')
    shot = screenshot(device.udid, device.out / 'tiles.bmp')
    point = tile_point(tree, shot)
    if point is None:
        device.step('the generated photo found on the timeline', False, 'neither its colour nor a day header found')
        return
    code, _ = flow(device, 'p5-open-photo', POINT=f'{point[0]},{point[1]}')
    share = 0.0
    for _ in range(4):
        shot = screenshot(device.udid, device.out / 'viewer.bmp')
        share = photo_share(shot) if shot else 0.0
        if share >= 0.5:
            break
        pause(10)
    if not device.step('the 48 MP photo opened in the viewer', code == 0 and share >= 0.5,
                       f'tapped at {point[0]},{point[1]}; {round(share * 100)} % of the middle of the screen is the '
                       f'photo'):
        return
    code, _ = flow(device, 'p6-home')
    device.step('background (Home)', code == 0)
    pause(10)
    device.launch()
    pause(15)
    shot = screenshot(device.udid, device.out / 'resumed.bmp')
    share = photo_share(shot) if shot else 0.0
    device.step('back to the front', True, f'{round(share * 100)} % of the middle shows the photo')
    simctl('terminate', device.udid, device.bundle, timeout=60)
    pause(3)
    device.launch()
    timeline, note = device.wait_for(TIMELINE, 240, 'cold')
    device.step('cold relaunch, the session without a server resumed', timeline, note)


# ---------------------------------------------------------------- the verdict


def verdict(results: dict, reports: list) -> tuple:
    """(lines of the summary, failed, the summary for the release kit) from a run's results and the crash reports
    ({name, kind, summary, time}) written during it"""
    devices = results.get('devices') or {}
    phases = results.get('phases') or []
    lines = ['| phase | device | runtime | step | result | app running | note |', '|---|---|---|---|---|---|---|']
    failed = False
    kit = {'idle': [], 'path': [], 'reports': {}}
    for item in phases:
        device = devices.get(item['family'], {})
        for step in item['steps']:
            lines.append(f'| {item["phase"]} | {device.get("device", item["family"])} | {device.get("runtime", "")} '
                         f'({device.get("build", "")}) | {step["step"]} | {"ok" if step["ok"] else "FAILED"} | '
                         f'{step["alive"]} | {step.get("note", "")} |')
            if item['phase'] == 'idle' and step['step'].startswith('idle launch'):
                kit['idle'].append({'device': device.get('device'), 'runtime': device.get('runtime'),
                                    'build': device.get('build'), 'launch': step['step'], 'ok': step['ok'],
                                    'watched': step.get('watched')})
        if item['phase'] == 'idle' and not item['ok']:
            failed = True
        if item['phase'] == 'path':
            kit['path'].append({'device': device.get('device'), 'passed': item['ok'],
                                'steps': len(item['steps']), 'ok_steps': sum(step['ok'] for step in item['steps'])})
    for family in FAMILIES:
        if family in devices:
            launches = [entry for entry in kit['idle'] if entry['device'] == devices[family].get('device')]
            if len(launches) < 2:
                lines.append(f'| idle | {devices[family].get("device")} | | (the two launches not run) | FAILED | | |')
                failed = True
        else:
            lines.append(f'| idle | {LABELS[family]} | | (no simulator of this family) | FAILED | | |')
            failed = True
    lines.append('')
    counted = {}
    for report in reports:
        counted[report['kind']] = counted.get(report['kind'], 0) + 1
        if report['kind'] == 'other':
            continue
        # A report is written a few seconds after the end of a process: it belongs to the last phase started before it
        started = [item for item in phases if item['start'] - 5 <= report['time']]
        owner = max(started, key=lambda item: item['start']) if started else None
        where = f'{owner["phase"]} {owner["family"]}' if owner else 'before the phases'
        if report['kind'] in BLOCKING_REPORTS and (owner is None or owner['phase'] == 'idle'):
            failed = True
            mark = ' FAILS THE JOB'
        elif report['kind'] in BLOCKING_REPORTS:
            mark = ' (the path: reported only)'
            say(f'::warning::a {report["kind"]} report of the app in the path ({where}): {report["name"]}')
        else:
            mark = ''
        lines.append(f'- {report["kind"]}: {report["name"]} ({where}){mark}' +
                     (f': {report["summary"]}' if report.get('summary') else ''))
    kit['reports'] = counted
    lines.append(f'- crash reports written during the run: {len(reports)}; of the app: {counted.get("crash", 0)} '
                 f'crash, {counted.get("killed", 0)} killed by the system, {counted.get("stopped", 0)} stopped by the '
                 f'job and slow to quit; naming it: {counted.get("mentions", 0)}; others (system services of the new '
                 f'simulators): {counted.get("other", 0)}')
    for entry in kit['path']:
        lines.append(f'- the path on {entry["device"]}: {"passed" if entry["passed"] else "NOT passed"} '
                     f'({entry["ok_steps"]} of {entry["steps"]} steps; reported only, never blocking)')
    if not kit['path']:
        lines.append('- the path: not run')
    kit['idle_ok'] = not failed
    return lines, failed, kit


def command_verdict(args) -> int:
    out = pathlib.Path(args.out)
    results = json.loads((out / 'results.json').read_text(encoding='utf-8')) if (out / 'results.json').exists() \
        else {'devices': {}, 'phases': []}
    dirs = [pathlib.Path(folder) for folder in args.reports] if args.reports else None
    phases = results.get('phases') or []
    bundle = next((item.get('bundle') for item in phases if item.get('bundle')), '')
    executable = next((item.get('executable') for item in phases if item.get('executable')), '')
    reports = app_reports(results.get('started', 0) - 5, bundle, executable, dirs) if bundle else [
        {'name': path.name, 'kind': 'other', 'summary': '', 'time': path.stat().st_mtime}
        for path in reports_since(results.get('started', 0) - 5, dirs)]
    copies = out / 'crash-reports'
    copies.mkdir(parents=True, exist_ok=True)
    for report in reports:
        if report.get('path') and report['kind'] != 'other':
            shutil.copy2(report['path'], copies / report['name'])
    lines, failed, kit = verdict(results, reports)
    head = ['## First launch in new simulators (debug build, light transfer off)', '',
            'This job runs a debug build in a simulator: it cannot clear the release build on a real iPhone or iPad. '
            'The idle launches block; the path through the first screens is reported only.', '']
    text = '\n'.join(head + lines) + '\n'
    say(text)
    (out / 'summary.md').write_text(text, encoding='utf-8')
    (out / 'first-launch.json').write_text(json.dumps({**kit, 'devices': results.get('devices') or {}}, indent=1) +
                                           '\n', encoding='utf-8')
    summary = os.environ.get('GITHUB_STEP_SUMMARY')
    if summary:
        with open(summary, 'a', encoding='utf-8') as handle:
            handle.write(text)
    if failed:
        say('::error::the idle first launch failed: see the table above')
        return 1
    return 0


def command_cleanup(args) -> int:
    state = Run(pathlib.Path(args.out))
    for udid in list(state.data.get('simulators') or []):
        simctl('shutdown', udid)
        deleted = simctl('delete', udid)
        say(f'simulator {udid} deleted ({deleted.returncode})')
    # The screenshots go into the artifact as PNG, smaller than BMP
    for shot in state.out.rglob('*.bmp'):
        converted = run(['sips', '-s', 'format', 'png', str(shot), '--out', str(shot.with_suffix('.png'))])
        if converted.returncode == 0:
            shot.unlink()
    return 0


def command_pick(args) -> int:
    listing = json.loads(pathlib.Path(args.runtimes).read_text(encoding='utf-8'))
    print(json.dumps(pick(listing), indent=1, sort_keys=True))
    return 0


def command_screen(args) -> int:
    tree = json.loads(pathlib.Path(args.hierarchy).read_text(encoding='utf-8'))
    print(screen_state(tree)['state'])
    return 0


def command_tile(args) -> int:
    tree = json.loads(pathlib.Path(args.hierarchy).read_text(encoding='utf-8'))
    shot = pathlib.Path(args.screenshot).read_bytes() if args.screenshot else None
    point = tile_point(tree, shot)
    if point is None:
        say('no tile found')
        return 1
    print(f'{point[0]},{point[1]}')
    return 0


def command_photo(args) -> int:
    share = photo_share(pathlib.Path(args.screenshot).read_bytes())
    print(f'{round(share * 100)} % of the middle is the photo: {"shown" if share >= 0.5 else "not shown"}')
    return 0 if share >= 0.5 else 1


def command_reports(args) -> int:
    app = 0
    for report in app_reports(0, args.bundle, args.executable, [pathlib.Path(args.dir)]):
        print(f'{report["kind"]}: {report["name"]}' + (f': {report["summary"]}' if report['summary'] else ''))
        app += report['kind'] in BLOCKING_REPORTS
    return 1 if app else 0


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    commands = parser.add_subparsers(dest='command', required=True)
    idle = commands.add_parser('idle')
    idle.add_argument('--app', required=True)
    idle.add_argument('--out', required=True)
    idle.add_argument('--family', choices=FAMILIES, default=None)
    path = commands.add_parser('path')
    path.add_argument('--app', required=True)
    path.add_argument('--flows', required=True)
    path.add_argument('--out', required=True)
    path.add_argument('--family', choices=FAMILIES, default=None)
    verdict_parser = commands.add_parser('verdict')
    verdict_parser.add_argument('--out', required=True)
    verdict_parser.add_argument('--reports', nargs='*', default=None)
    cleanup = commands.add_parser('cleanup')
    cleanup.add_argument('--out', required=True)
    pick_parser = commands.add_parser('pick')
    pick_parser.add_argument('--runtimes', required=True)
    screen = commands.add_parser('screen')
    screen.add_argument('--hierarchy', required=True)
    tile = commands.add_parser('tile')
    tile.add_argument('--hierarchy', required=True)
    tile.add_argument('--screenshot', default=None)
    photo = commands.add_parser('photo')
    photo.add_argument('--screenshot', required=True)
    reports = commands.add_parser('reports')
    reports.add_argument('--dir', required=True)
    reports.add_argument('--bundle', required=True)
    reports.add_argument('--executable', required=True)
    args = parser.parse_args(argv)
    handlers = {'idle': phase_idle, 'path': phase_path, 'verdict': command_verdict, 'cleanup': command_cleanup,
                'pick': command_pick, 'screen': command_screen, 'tile': command_tile, 'photo': command_photo,
                'reports': command_reports}
    return handlers[args.command](args)


if __name__ == '__main__':
    sys.exit(main())
