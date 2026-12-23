#!/usr/bin/env python3
"""First launch of the iOS app in new simulators, as App Review starts it: the job "First launch" of
.github/workflows/immuch360-ios-check.yml.

ITS LIMIT: it runs a DEBUG build of the app in a SIMULATOR. Apple reviews the RELEASE build on a real iPhone or iPad,
with another compiler mode for the Dart code (AOT, not JIT), optimised Swift, real memory limits and the launch
watchdog. A green run says that the paths below do not crash in a simulator; it cannot clear a release build on a
device (App Store 3.4.10, build 48, passed this very run and was rejected: "The app crashed after the initial launch").

On a NEW iPhone and a NEW iPad simulator of the newest iOS runtime of the image (the same models in every run, see
pick), with one generated photo of 48 MP in the photo library (no personal file):

  prepare  the simulators created, each booted in turn for the photo and Maestro's driver, then shut down: one
           simulator runs at a time, in prepare and in each phase below (two booted for an hour starved the runner of
           run 51032681069, which lost it)
  idle     a fresh install, then two launches without a tap, 90 s each, the app's process checked every 10 s
  path     the reviewer's path on a fresh install, each step followed by a check that the app still runs: the
           notification prompt answered "Allow"; the welcome page's "Restore settings from a file" with its file
           picker opened and cancelled; "Connect a TV or computer"; "Use without a server" with the photo prompt
           answered "Allow Full Access"; the generated photo opened in the viewer (its tile found on the screen, not at
           a fixed place); background and back; a cold relaunch
  demo     a fresh install signed in to demo.immich.app, a server that is not ours: it reports, it never fails the job
  verdict  the crash reports (.ips) written during the run, sorted by phase: one of the app's process (a crash, or a
           kill by the system) during idle or path fails the job, as a step that failed or an app that was not running
           at the end of a step; a summary for the job page
  cleanup  the simulators deleted

The welcome page is reached by reading Maestro's hierarchy, not by a fixed wait: the native launch screen can stay a
long time on a busy runner (two minutes once in the probe of 21 December 2026), and on the iPad the system's window
switcher can hold the screen after a launch (its "SBSwitcherWindow" and an "app card" are then all Maestro reads,
which is why the probe saw the welcome page's texts missing: it was not the app's tree); the app is then brought to
the front with simctl launch.

The tools for the tests (no simulator needed):
  pick --runtimes FILE             the devices of a run, from the JSON of "xcrun simctl list -j runtimes"
  screen --hierarchy FILE          what a Maestro hierarchy shows: the app, the system switcher or an empty tree
  tile --hierarchy FILE [--screenshot BMP]
                                   the point of the generated photo's tile, in points
  photo --screenshot BMP           whether the generated photo fills the middle of a screenshot (the viewer)
  reports --dir DIR --bundle ID --executable NAME
                                   the crash reports of a folder that belong to the app
  verdict --out DIR                (also run by the job) the summary of a run from its results.json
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

# The idle launch: 90 s, the app's process checked every 10 s. The tests shorten them and the pauses of the phases
# (FIRST_LAUNCH_WAIT, FIRST_LAUNCH_SAMPLE, FIRST_LAUNCH_PAUSE_SCALE); the job never sets them
WAIT = float(os.environ.get('FIRST_LAUNCH_WAIT') or 90)
SAMPLE = float(os.environ.get('FIRST_LAUNCH_SAMPLE') or 10)
PAUSE_SCALE = float(os.environ.get('FIRST_LAUNCH_PAUSE_SCALE') or 1)
FAMILIES = ('iphone', 'ipad')
# The model of each family: the newest "iPhone NN Pro" and the newest "iPad Pro 13-inch (Mn)" the runtimes offer,
# chosen by their number and never by the order simctl lists them in (the probe got another iPhone in each job)
MODELS = {'iphone': re.compile(r'^iPhone (\d+) Pro$'), 'ipad': re.compile(r'^iPad Pro 13-inch \(M(\d+)\)$')}
FALLBACK = {'iphone': re.compile(r'^iPhone (\d+)'), 'ipad': re.compile(r'^iPad Pro .*?(\d+)')}
# The colour of the generated photo: a plain magenta no camera photo of the simulator holds
PHOTO_SIZE = (8064, 6048)
WELCOME = 'Use without a server'
TIMELINE = 'Tab 1 of 4'
SWITCHER = ('SBSwitcherWindow', 'AppSwitcherContentView')
# The system prompts of the path: photos and notifications (answered by flows/answer-prompts.yaml when they come late)
PROMPTS = ('Allow Full Access', 'Allow Access to All Photos', 'Would Like to Send You Notifications')


def say(text: str) -> None:
    print(text, flush=True)


def run(command: list, timeout: float = 600, **kwargs) -> subprocess.CompletedProcess:
    try:
        return subprocess.run(command, text=True, capture_output=True, timeout=timeout, **kwargs)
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
    header = struct.unpack('<I', data[14:18])[0]
    width, height = struct.unpack('<ii', data[18:26])
    bits = struct.unpack('<H', data[28:30])[0]
    compression = struct.unpack('<I', data[30:34])[0]
    if bits not in (24, 32) or compression not in (0, 3):
        raise ValueError(f'BMP of {bits} bits, compression {compression}: not read')
    masks = (0xFF0000, 0xFF00, 0xFF)
    if compression == 3:
        start = 54 if header == 40 else 54
        masks = struct.unpack('<III', data[start:start + 12])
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


def read_report(path: pathlib.Path) -> tuple:
    text = path.read_text(encoding='utf-8', errors='replace')
    first, _, body = text.partition('\n')
    try:
        header = json.loads(first)
    except ValueError:
        header = {}
    return header, body


def classify(path: pathlib.Path, bundle: str, executable: str) -> str:
    """'crash' (a report of the app's process), 'stopped' (the app stopped by the job, simctl terminate or shutdown,
    and slow to quit: a SIGTERM timeout of launchd, not a crash; run 51132726370), 'killed' (a jetsam report that
    names the app), 'mentions' (another report that names it) or 'other'"""
    header, body = read_report(path)
    kind = str(header.get('bug_type', ''))
    names = {str(header.get(key, '')) for key in ('app_name', 'name', 'procName')}
    if kind != '298' and (header.get('bundleID') == bundle or executable in names or
                          path.name.startswith(f'{executable}-') or path.name.startswith(f'{executable}_')):
        try:
            termination = json.loads(body).get('termination') or {}
        except ValueError:
            termination = {}
        if termination.get('indicator') == 'XPC_EXIT_REASON_SIGTERM_TIMEOUT':
            return 'stopped'
        return 'crash'
    if bundle in body or bundle in json.dumps(header):
        return 'killed' if kind == '298' else 'mentions'
    return 'other'


def report_dirs() -> list:
    home = pathlib.Path.home()
    return [home / 'Library/Logs/DiagnosticReports', home / 'Library/Logs/DiagnosticReports/Retired']


def reports_since(since: float, dirs: list | None = None) -> list:
    found = []
    for folder in dirs or report_dirs():
        if folder.is_dir():
            for path in folder.iterdir():
                try:
                    if path.is_file() and path.suffix in ('.ips', '.crash') and path.stat().st_mtime >= since:
                        found.append(path)
                except OSError:
                    pass
    return sorted(found)


# ---------------------------------------------------------------- the simulators


class Run:
    """The state of a run in OUT: results.json (devices, app, phases and their steps)"""

    def __init__(self, out: pathlib.Path):
        self.out = out
        self.out.mkdir(parents=True, exist_ok=True)
        self.path = out / 'results.json'
        self.data = json.loads(self.path.read_text(encoding='utf-8')) if self.path.exists() else {
            'devices': [], 'phases': [], 'started': time.time()}

    def save(self) -> None:
        self.path.write_text(json.dumps(self.data, indent=1) + '\n', encoding='utf-8')


def simctl(*arguments: str, timeout: float = 300) -> subprocess.CompletedProcess:
    return run(['xcrun', 'simctl', *arguments], timeout=timeout)


def alive(udid: str, bundle: str, executable: str = '') -> bool:
    """Whether the app runs: launchd of the simulator lists it with a pid, or else its process is on the host under
    the simulator's folder (a simulator's apps are processes of the Mac). launchctl alone gave a false "NOT RUNNING"
    on an iPad just booted, whose screenshot showed the app (run 51079782021)"""
    for _ in range(2):
        listing = simctl('spawn', udid, 'launchctl', 'list', timeout=60)
        for line in listing.stdout.splitlines():
            if bundle in line:
                fields = line.split()
                if fields and fields[0].isdigit():
                    return True
        if listing.returncode == 0 and listing.stdout.strip():
            break
    if executable:
        processes = run(['ps', '-Ao', 'args'], timeout=60)
        for line in processes.stdout.splitlines():
            if f'/Devices/{udid}/' in line and f'.app/{executable}' in line:
                return True
    return False


def screenshot(udid: str, path: pathlib.Path) -> bytes | None:
    taken = simctl('io', udid, 'screenshot', '--type=bmp', str(path), timeout=120)
    if taken.returncode != 0 or not path.exists():
        return None
    return path.read_bytes()


def maestro_bin() -> str:
    return str(pathlib.Path.home() / '.maestro' / 'bin' / 'maestro')


def hierarchy(udid: str, path: pathlib.Path) -> dict:
    done = run([maestro_bin(), '--device', udid, 'hierarchy'], timeout=600)
    text = done.stdout
    start = text.find('{')
    try:
        tree = json.loads(text[start:]) if start >= 0 else {}
    except ValueError:
        tree = {}
    path.write_text(json.dumps(tree, indent=1) if tree else text + '\n--- stderr\n' + done.stderr, encoding='utf-8')
    return tree


def flow(udid: str, name: str, flows: pathlib.Path, out: pathlib.Path, env: dict) -> tuple:
    """Runs the Maestro flow NAME; (exit code, its output)"""
    logs = out / 'maestro' / name
    logs.mkdir(parents=True, exist_ok=True)
    command = [maestro_bin(), '--device', udid, 'test']
    for key, value in env.items():
        command += ['-e', f'{key}={value}']
    command += ['--debug-output', str(logs / 'debug'), '--test-output-dir', str(logs / 'test'),
                str(flows / f'{name}.yaml')]
    done = run(command, timeout=900, cwd=str(logs))
    output = done.stdout + done.stderr
    (logs / 'maestro.log').write_text(output, encoding='utf-8')
    say(f'::group::flow {name}: exit {done.returncode}')
    say('\n'.join(line for line in output.splitlines() if re.search(r'COMPLETED|FAILED|WARNED|SKIPPED|Error', line)))
    say('::endgroup::')
    return done.returncode, output


class Device:
    def __init__(self, record: dict, app: pathlib.Path, run_state: Run, flows: pathlib.Path):
        self.record = record
        self.udid = record['udid']
        self.family = record['family']
        self.app = app
        self.flows = flows
        self.out = run_state.out / self.family
        self.out.mkdir(parents=True, exist_ok=True)
        info = json.loads(run(['plutil', '-convert', 'json', '-o', '-', str(app / 'Info.plist')]).stdout or '{}')
        self.bundle = info.get('CFBundleIdentifier', '')
        self.executable = info.get('CFBundleExecutable', '')
        self.steps = []
        self.log = None
        self.log_handle = None

    def start(self) -> None:
        """Boots this device's simulator and starts the app's log (appended to app-system.log). One simulator runs at a
        time: run 51032681069 kept the iPhone and the iPad booted for an hour and lost its runner ("The hosted runner
        lost communication with the server"); the probes of 21 December 2026 ran one at a time"""
        booted = simctl('boot', self.udid, timeout=600)
        status = simctl('bootstatus', self.udid, '-b', timeout=1200)
        say(f'  {self.family}: booted ({booted.returncode}, status {status.returncode})')
        self.log_handle = open(self.out / 'app-system.log', 'a', encoding='utf-8')
        self.log = subprocess.Popen(
            ['xcrun', 'simctl', 'spawn', self.udid, 'log', 'stream', '--style', 'compact', '--level', 'debug',
             '--predicate', f'process == "{self.executable}" OR (process == "SpringBoard" AND eventMessage '
                            f'CONTAINS[c] "{self.bundle}")'],
            stdout=self.log_handle, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL, start_new_session=True)

    def stop(self) -> None:
        """The app's log ended and the simulator shut down, before the next device boots"""
        if self.log is not None:
            self.log.terminate()
            try:
                self.log.wait(timeout=20)
            except subprocess.TimeoutExpired:
                self.log.kill()
        if self.log_handle is not None:
            self.log_handle.close()
        # The app first, so that the shutdown does not have to stop it
        simctl('terminate', self.udid, self.bundle, timeout=60)
        pause(3)
        simctl('shutdown', self.udid, timeout=300)
        say(f'  {self.family}: shut down')

    def env(self, **extra: str) -> dict:
        return {'APP_ID': self.bundle, **extra}

    def fresh_install(self) -> bool:
        simctl('terminate', self.udid, self.bundle, timeout=60)
        simctl('uninstall', self.udid, self.bundle, timeout=300)
        installed = simctl('install', self.udid, str(self.app), timeout=600)
        simctl('privacy', self.udid, 'reset', 'all', self.bundle, timeout=60)
        say(f'  {self.family}: fresh install {installed.returncode} {installed.stderr.strip()[:200]}')
        return installed.returncode == 0

    def launch(self) -> bool:
        launched = simctl('launch', self.udid, self.bundle, timeout=120)
        return launched.returncode == 0

    def step(self, name: str, ok: bool, note: str = '', check_alive: bool = True) -> bool:
        running = alive(self.udid, self.bundle, self.executable) if check_alive else None
        shot = self.out / f'{len(self.steps) + 1:02d}-{name}.bmp'
        screenshot(self.udid, shot)
        passed = ok and (running is not False)
        self.steps.append({'step': name, 'ok': passed, 'alive': running, 'note': note, 'time': time.time()})
        say(f'  {self.family} {name}: {"ok" if passed else "FAILED"}, app running {running}' +
            (f', {note}' if note else ''))
        return passed

    def wait_for(self, wanted: str, seconds: float, label: str) -> tuple:
        """Reads the hierarchy until WANTED is in it; brings the app to the front when the system switcher holds the
        screen. (found, note)"""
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
                code, _ = flow(self.udid, 'answer-prompts', self.flows, self.out, self.env())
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


def phase(name: str):
    def decorate(function):
        def wrapper(args) -> int:
            state = Run(pathlib.Path(args.out))
            app = pathlib.Path(args.app).resolve() if getattr(args, 'app', None) else None
            # Absolute: Maestro runs in each flow's log folder (a relative path failed every flow, run 51079782021)
            flows = pathlib.Path(args.flows).resolve() if getattr(args, 'flows', None) else None
            failed = False
            for record in state.data['devices']:
                if args.family and record['family'] != args.family:
                    continue
                device = Device(record, app, state, flows)
                started = time.time()
                say(f'{name} on {record["device"]}, {record["runtime"]} ({record["udid"]})')
                try:
                    device.start()
                    function(device)
                except Exception as error:  # noqa: BLE001 - written in the results, the other device still runs
                    device.steps.append({'step': 'error', 'ok': False, 'alive': None, 'note': repr(error)[:300],
                                         'time': time.time()})
                    say(f'  error: {error!r}')
                finally:
                    device.stop()
                ok = all(step['ok'] for step in device.steps)
                failed = failed or not ok
                state.data['phases'].append({'phase': name, 'family': record['family'], 'start': started,
                                             'end': time.time(), 'ok': ok, 'steps': device.steps,
                                             'bundle': device.bundle, 'executable': device.executable})
                state.save()
            if name == 'demo':
                # A server that is not ours: the phase reports and never fails the job
                return 0
            return 1 if failed else 0
        return wrapper
    return decorate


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
    size = run(['sips', '-g', 'pixelWidth', '-g', 'pixelHeight', str(photo)]).stdout
    say(f'photo {photo.name}: {" ".join(size.split()[1:])}, {photo.stat().st_size} bytes')
    return photo


def command_prepare(args) -> int:
    state = Run(pathlib.Path(args.out))
    listing = json.loads(simctl('list', '-j', 'runtimes').stdout or '{}')
    (state.out / 'simctl-runtimes.json').write_text(json.dumps(listing, indent=1), encoding='utf-8')
    chosen = pick(listing)
    missing = [family for family in FAMILIES if family not in chosen]
    for family in missing:
        say(f'::error::no {family} on the runtimes of this image')
    if missing:
        return 1
    photo = make_photo(state.out / 'media')
    for family in FAMILIES:
        choice = chosen[family]
        created = simctl('create', f'first-launch-{family}', choice['type'], choice['runtime_id'])
        if created.returncode != 0:
            say(f'::error::simctl create {choice["device"]}: {created.stderr.strip()}')
            return 1
        udid = created.stdout.strip()
        say(f'{family}: {choice["device"]} on {choice["runtime"]} ({choice["build"]}), new simulator {udid}')
        simctl('erase', udid)
        simctl('boot', udid)
        simctl('bootstatus', udid, '-b', timeout=1200)
        added = simctl('addmedia', udid, str(photo), timeout=900)
        say(f'  photo added: {added.returncode} {added.stderr.strip()[:200]}')
        # Maestro's driver starts once here (several minutes on a new simulator), not inside a timed step
        warm = time.time()
        hierarchy(udid, state.out / f'warm-up-{family}.json')
        say(f'  Maestro ready in {round(time.time() - warm)} s')
        # Shut down until its phases: one simulator booted at a time (Device.start)
        simctl('shutdown', udid, timeout=300)
        say(f'  {family}: shut down until its phases')
        state.data['devices'].append({'family': family, 'udid': udid, **choice})
        state.save()
    return 0


@phase('idle')
def phase_idle(device: Device) -> None:
    if not device.step('fresh install', device.fresh_install(), check_alive=False):
        return
    for number in (1, 2):
        started = time.time()
        launched = device.launch()
        dead_at = None
        while time.time() - started < WAIT:
            time.sleep(SAMPLE)
            if not alive(device.udid, device.bundle, device.executable) and dead_at is None:
                dead_at = round(time.time() - started)
        note = f'launched {launched}, running at each {SAMPLE} s check for {WAIT} s' if dead_at is None else \
            f'NOT RUNNING {dead_at} s after the launch'
        device.step(f'idle launch {number}', launched and dead_at is None, note)
        simctl('terminate', device.udid, device.bundle, timeout=60)
        pause(5)


@phase('path')
def phase_path(device: Device) -> None:
    if not device.step('fresh install', device.fresh_install(), check_alive=False):
        return
    device.launch()
    code, output = flow(device.udid, 'p1-notifications', device.flows, device.out, device.env())
    answered = bool(re.search(r'Tap on (\(Optional\) )?"Allow"\.\.\. COMPLETED', output))
    found, note = device.wait_for(WELCOME, 300, 'welcome')
    if not device.step('first launch, notification prompt, welcome page', code == 0 and found,
                       f'prompt {"answered Allow" if answered else "not seen"}; {note}'):
        return
    code, _ = flow(device.udid, 'p2-restore', device.flows, device.out, device.env())
    if not device.step('Restore settings from a file, file picker opened and cancelled', code == 0):
        return
    simctl('terminate', device.udid, device.bundle, timeout=60)
    device.launch()
    found, note = device.wait_for(WELCOME, 240, 'relaunch-1')
    code, _ = flow(device.udid, 'p3-connect-tv', device.flows, device.out, device.env()) if found else (1, '')
    if not device.step('relaunch, Connect a TV or computer', found and code == 0, note):
        return
    simctl('terminate', device.udid, device.bundle, timeout=60)
    device.launch()
    found, note = device.wait_for(WELCOME, 240, 'relaunch-2')
    code, output = flow(device.udid, 'p4-without-server', device.flows, device.out, device.env()) if found else (1, '')
    granted = bool(re.search(r'Tap on .*Allow Full Access.*COMPLETED', output))
    timeline, note2 = device.wait_for(TIMELINE, 120, 'timeline')
    if not device.step('Use without a server, photo prompt, timeline', found and code == 0 and timeline,
                       f'photo prompt {"answered Allow Full Access" if granted else "not seen"}; {note}; {note2}'):
        return
    pause(10)
    tree = hierarchy(device.udid, device.out / 'hierarchy-tiles.json')
    shot = screenshot(device.udid, device.out / 'tiles.bmp')
    point = tile_point(tree, shot)
    if point is None and not granted:
        # The prompt was not seen by Maestro and the timeline shows no photo: the access given by simctl instead,
        # said in the results, so that the rest of the path still runs
        simctl('privacy', device.udid, 'grant', 'photos', device.bundle, timeout=60)
        simctl('terminate', device.udid, device.bundle, timeout=60)
        device.launch()
        device.wait_for(TIMELINE, 240, 'timeline-granted')
        pause(10)
        tree = hierarchy(device.udid, device.out / 'hierarchy-tiles-granted.json')
        shot = screenshot(device.udid, device.out / 'tiles-granted.bmp')
        point = tile_point(tree, shot)
        device.step('photo access given with simctl privacy (the prompt was not seen)', point is not None,
                    'the photo found on the timeline' if point else 'still no photo on the timeline')
    if point is None:
        device.step('the generated photo found on the timeline', False, 'neither its colour nor a day header found')
        return
    code, _ = flow(device.udid, 'p5-open-photo', device.flows, device.out, device.env(POINT=f'{point[0]},{point[1]}'))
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
    code, _ = flow(device.udid, 'p6-home', device.flows, device.out, device.env())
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


@phase('demo')
def phase_demo(device: Device) -> None:
    if not device.step('fresh install', device.fresh_install(), check_alive=False):
        return
    device.launch()
    found, note = device.wait_for(WELCOME, 300, 'demo-welcome')
    code, _ = flow(device.udid, 'demo-sign-in', device.flows, device.out, device.env()) if found else (1, '')
    timeline, note2 = device.wait_for(TIMELINE, 180, 'demo-timeline')
    if not device.step('signed in to demo.immich.app, timeline', found and code == 0 and timeline,
                       f'{note}; {note2}'):
        return
    tree = hierarchy(device.udid, device.out / 'hierarchy-demo-tiles.json')
    point = header_point(tree)
    if point:
        code, _ = flow(device.udid, 'p5-open-photo', device.flows, device.out, device.env(POINT=f'{point[0]},{point[1]}'))
        device.step('a photo of the demo server opened', code == 0, f'tapped at {point[0]},{point[1]}')
    code, _ = flow(device.udid, 'p6-home', device.flows, device.out, device.env())
    pause(10)
    device.launch()
    pause(10)
    device.step('background and back', code == 0)
    simctl('terminate', device.udid, device.bundle, timeout=60)
    device.launch()
    timeline, note = device.wait_for(TIMELINE, 180, 'demo-cold')
    device.step('cold relaunch, still signed in', timeline, note)


def verdict(results: dict, reports: list) -> tuple:
    """(lines of the summary, failed) from a run's results and the crash reports written during it"""
    lines = ['| phase | device | step | result | app running | note |', '|---|---|---|---|---|---|']
    failed = False
    devices = {record['family']: record for record in results.get('devices', [])}
    phases = results.get('phases', [])
    for item in phases:
        device = devices.get(item['family'], {})
        for step in item['steps']:
            lines.append(f'| {item["phase"]} | {device.get("device", item["family"])} | {step["step"]} | '
                         f'{"ok" if step["ok"] else "FAILED"} | {step["alive"]} | {step.get("note", "")} |')
        if not item['ok'] and item['phase'] != 'demo':
            failed = True
    for wanted in ('idle', 'path'):
        for family in devices:
            if not any(item['phase'] == wanted and item['family'] == family for item in phases):
                lines.append(f'| {wanted} | {devices[family].get("device")} | (not run) | FAILED | | |')
                failed = True
    bundle = next((item.get('bundle') for item in phases if item.get('bundle')), '')
    executable = next((item.get('executable') for item in phases if item.get('executable')), '')
    lines.append('')
    counted = {'crash': 0, 'stopped': 0, 'killed': 0, 'mentions': 0, 'other': 0}
    for path in reports:
        kind = classify(path, bundle, executable) if bundle else 'other'
        counted[kind] += 1
        if kind == 'other':
            continue
        when = path.stat().st_mtime
        # A report is written a few seconds after the end of a process: it belongs to the last phase started before it
        started = [item for item in phases if item['start'] - 5 <= when]
        owner = max(started, key=lambda item: item['start']) if started else None
        names = f'{owner["phase"]} {owner["family"]}' if owner else 'before the phases'
        blocking = kind in ('crash', 'killed') and (owner is None or owner['phase'] != 'demo')
        lines.append(f'- {kind}: {path.name} ({names})' + (' FAILS THE JOB' if blocking else ' (reported only)'
                                                           if kind in ('crash', 'killed') else ''))
        failed = failed or blocking
    lines.append(f'- crash reports written during the run: {sum(counted.values())}; of the app: {counted["crash"]} '
                 f'crash, {counted["killed"]} killed by the system, {counted["stopped"]} stopped by the job and slow to '
                 f'quit; naming it: {counted["mentions"]}; others (system '
                 f'services of the new simulators): {counted["other"]}')
    return lines, failed


def command_verdict(args) -> int:
    out = pathlib.Path(args.out)
    results = json.loads((out / 'results.json').read_text(encoding='utf-8')) if (out / 'results.json').exists() \
        else {'devices': [], 'phases': []}
    dirs = [pathlib.Path(folder) for folder in args.reports] if args.reports else None
    reports = reports_since(results.get('started', 0) - 5, dirs)
    copies = out / 'crash-reports'
    copies.mkdir(parents=True, exist_ok=True)
    for path in reports:
        shutil.copy2(path, copies / path.name)
    lines, failed = verdict(results, reports)
    head = ['## First launch in new simulators (debug build)', '',
            'This job runs a debug build in a simulator: it cannot clear the release build on a real iPhone or iPad.',
            '']
    text = '\n'.join(head + lines) + '\n'
    say(text)
    (out / 'summary.md').write_text(text, encoding='utf-8')
    summary = os.environ.get('GITHUB_STEP_SUMMARY')
    if summary:
        with open(summary, 'a', encoding='utf-8') as handle:
            handle.write(text)
    if not results.get('devices'):
        say('::error::no simulator was prepared')
        return 1
    if failed:
        say('::error::the first launch job failed: see the table above')
        return 1
    return 0


def command_cleanup(args) -> int:
    state = Run(pathlib.Path(args.out))
    for record in state.data['devices']:
        simctl('shutdown', record['udid'])
        deleted = simctl('delete', record['udid'])
        say(f'{record["family"]}: simulator {record["udid"]} deleted ({deleted.returncode})')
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
    state = screen_state(tree)
    print(state['state'])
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
    reports = reports_since(0, [pathlib.Path(args.dir)])
    app = 0
    for path in reports:
        kind = classify(path, args.bundle, args.executable)
        print(f'{kind}: {path.name}')
        app += kind in ('crash', 'killed')
    return 1 if app else 0


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    commands = parser.add_subparsers(dest='command', required=True)
    prepare = commands.add_parser('prepare')
    prepare.add_argument('--out', required=True)
    prepare.add_argument('--app', required=True)
    for name in ('idle', 'path', 'demo'):
        sub = commands.add_parser(name)
        sub.add_argument('--app', required=True)
        sub.add_argument('--flows', required=True)
        sub.add_argument('--out', required=True)
        sub.add_argument('--family', choices=FAMILIES, default=None)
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
    handlers = {'prepare': command_prepare, 'idle': phase_idle, 'path': phase_path, 'demo': phase_demo,
                'verdict': command_verdict, 'cleanup': command_cleanup, 'pick': command_pick,
                'screen': command_screen, 'tile': command_tile, 'photo': command_photo, 'reports': command_reports}
    return handlers[args.command](args)


if __name__ == '__main__':
    sys.exit(main())
