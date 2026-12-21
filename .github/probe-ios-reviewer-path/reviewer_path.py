#!/usr/bin/env python3
"""The reviewer's path in clean simulators (probe, not product code): what the App Review notes tell a reviewer to do
on a first launch, driven by Maestro, on a new iPhone and a new iPad of the newest iOS runtime.

Per device: a new simulator, erased and booted; a photo library added (a 48 MP photo, an 8192 x 4096 360 photo, six
12 MP photos, all made here with sips); then three flows, each on a fresh install of the app (uninstalled first):
  c-welcome  the welcome page's own buttons: "Restore settings from a file" (its file picker opened and cancelled),
             "Connect a TV or computer" (the camera prompt and the scanner, cancelled)
  a-local    "Use without a server", the photo prompt answered, the timeline, two photos opened, background and back,
             a cold second launch
  b-demo     "Connect to an Immich server", demo.immich.app signed in, the timeline, two photos opened, background
             and back, a cold second launch
After each flow: the app alive or not, a screenshot. Kept: Maestro's output, the system log of the app, every crash
report (.ips) written during the device, a summary.json.

usage: reviewer_path.py --app APP --flows FLOWS_DIR --media MEDIA_DIR --out OUT
"""

import argparse
import json
import os
import pathlib
import shutil
import signal
import subprocess
import sys
import time

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1] / 'probe-ios-first-launch'))
import first_launch as fl  # noqa: E402

PLAIN = ('iPhone 17 Pro', 'iPad Pro 13-inch (M5)')
TILES = {'iPhone': ('12%,34%', '37%,34%'), 'iPad': ('6%,30%', '18%,30%')}
# Where the "Use without a server" card is when Maestro cannot read the welcome page (seen on the iPad)
CARD = {'iPhone': '50%,44%', 'iPad': '69%,39%'}
FLOWS = tuple(os.environ.get('PROBE_FLOWS', 'c-welcome a-local b-demo').split())


def make_media(folder: pathlib.Path) -> list:
    folder.mkdir(parents=True, exist_ok=True)
    seed = folder / 'seed.png'
    # A small picture with some structure, scaled up by sips: a gradient of colours
    import struct
    import zlib
    width, height = 400, 300
    rows = bytearray()
    for y in range(height):
        rows.append(0)
        for x in range(width):
            rows += bytes(((x * 255) // width, (y * 255) // height, ((x ^ y) * 7) & 255))

    def chunk(kind: bytes, data: bytes) -> bytes:
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data) & 0xffffffff)

    seed.write_bytes(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', width, height, 8, 2, 0, 0, 0)) +
                     chunk(b'IDAT', zlib.compress(bytes(rows), 6)) + chunk(b'IEND', b''))
    wanted = [(f'photo{i}.jpg', 3024, 4032) for i in range(1, 7)]
    wanted += [('pano360.jpg', 4096, 8192), ('big48mp.jpg', 6048, 8064)]
    made = []
    for name, h, w in wanted:
        target = folder / name
        done = fl.run(['sips', '-s', 'format', 'jpeg', '-z', str(h), str(w), str(seed), '--out', str(target)],
                      timeout=300)
        fl.say(f'media {name}: {done.returncode} {done.stderr.strip()[:200]}')
        if done.returncode == 0 and target.is_file():
            made.append(target)
    return made


def app_reports(names: list, executable: str) -> list:
    return [name for name in names if name.startswith(executable) or 'Immuch360' in name or 'Runner' in name]


def run_flow(udid: str, flow: pathlib.Path, out: pathlib.Path, env: dict) -> dict:
    logs = out / f'maestro-{flow.stem}'
    logs.mkdir(parents=True, exist_ok=True)
    command = [str(pathlib.Path.home() / '.maestro/bin/maestro'), '--device', udid, 'test']
    for key, value in env.items():
        command += ['-e', f'{key}={value}']
    command += ['--debug-output', str(logs / 'debug'), '--test-output-dir', str(logs / 'test'), str(flow)]
    started = time.time()
    done = fl.run(command, timeout=1500, cwd=str(logs))
    (logs / 'maestro.log').write_text(done.stdout + '\n--- stderr\n' + done.stderr, encoding='utf-8')
    tail = (done.stdout + done.stderr)[-3000:]
    crashed_words = [w for w in ('crashed', 'Crashed', 'App crashed', 'not running', 'stopped unexpectedly')
                     if w in done.stdout + done.stderr]
    fl.say(f'::group::flow {flow.stem} exit {done.returncode} in {round(time.time() - started)} s')
    fl.say(tail)
    fl.say('::endgroup::')
    return {'flow': flow.stem, 'exit': done.returncode, 'seconds': round(time.time() - started),
            'maestro_crash_words': crashed_words}


def device(kind_family: str, runtime: dict, app: pathlib.Path, flows: pathlib.Path, media: list,
           out_root: pathlib.Path) -> dict:
    kind = fl.device_type(runtime, kind_family)
    out = out_root / kind_family.lower()
    out.mkdir(parents=True, exist_ok=True)
    bundle, executable = fl.app_of(app)
    summary = {'device': kind['name'], 'runtime': runtime['name'], 'runtime_build': runtime.get('buildversion'),
               'bundle': bundle, 'executable': executable, 'flows': []}
    since = time.time() - 2
    sim = None
    stream = None
    handle = None
    try:
        sim = fl.Simulator(f'review-{kind_family}', kind, runtime, out)
        summary['udid'] = sim.udid
        for path in media:
            added = fl.run(['xcrun', 'simctl', 'addmedia', sim.udid, str(path)], timeout=300)
            fl.say(f'  addmedia {path.name}: {added.returncode} {added.stderr.strip()[:200]}')
        handle = open(out / 'system.log', 'w', encoding='utf-8')
        predicate = (f'process == "{executable}" OR eventMessage CONTAINS "{bundle}" '
                     f'OR process == "ReportCrash" OR (process == "SpringBoard" AND eventMessage CONTAINS[c] "crash")')
        stream = subprocess.Popen(['xcrun', 'simctl', 'spawn', sim.udid, 'log', 'stream', '--style', 'compact',
                                   '--level', 'debug', '--predicate', predicate],
                                  stdout=handle, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL)
        time.sleep(3)
        tile1, tile2 = TILES[kind_family]
        for name in FLOWS:
            fl.run(['xcrun', 'simctl', 'terminate', sim.udid, bundle], timeout=60)
            fl.run(['xcrun', 'simctl', 'uninstall', sim.udid, bundle], timeout=300)
            installed = fl.run(['xcrun', 'simctl', 'install', sim.udid, str(app)], timeout=600)
            fl.say(f'  {name}: fresh install {installed.returncode} {installed.stderr.strip()[:200]}')
            before = {p.name for p in fl.diagnostic_reports(since)}
            item = run_flow(sim.udid, flows / f'{name}.yaml', out, {'TILE1': tile1, 'TILE2': tile2, 'CARD': CARD[kind_family]})
            state = fl.alive(sim.udid, bundle, executable)
            item['alive_after'] = state['running']
            item['launchctl'] = state['launchctl']
            item['screenshot'] = sim.screenshot(out / f'{name}-end.png')
            new = sorted({p.name for p in fl.diagnostic_reports(since)} - before)
            item['new_reports'] = new
            item['app_reports'] = app_reports(new, executable)
            fl.say(f'  {name}: alive after {item["alive_after"]}, app crash reports {item["app_reports"]}, '
                   f'maestro words {item["maestro_crash_words"]}')
            summary['flows'].append(item)
    except Exception as error:
        summary['error'] = repr(error)
        fl.say(f'  error: {error!r}')
    finally:
        if stream is not None:
            stream.send_signal(signal.SIGINT)
            try:
                stream.wait(timeout=30)
            except subprocess.TimeoutExpired:
                stream.kill()
        if handle is not None:
            handle.close()
        if sim is not None:
            crash_dir = (pathlib.Path.home() / 'Library/Developer/CoreSimulator/Devices' / sim.udid /
                         'data/Library/Logs/CrashReporter')
            if crash_dir.is_dir():
                for path in crash_dir.rglob('*'):
                    if path.is_file():
                        shutil.copy2(path, out / f'device-{path.name}')
            sim.shutdown()
            sim.delete()
        reports = fl.diagnostic_reports(since)
        summary['diagnostic_reports'] = sorted(p.name for p in reports)
        summary['app_reports'] = app_reports(summary['diagnostic_reports'], executable)
        for path in reports:
            shutil.copy2(path, out / path.name)
    text = (out / 'system.log').read_text(encoding='utf-8', errors='replace') if (out / 'system.log').exists() else ''
    summary['log_flags'] = sorted({w for w in ('EXCEPTION CAUGHT', 'Unhandled Exception', 'Fatal error', 'fatal error',
                                               'SIGABRT', 'SIGSEGV', 'EXC_BAD', 'Terminating app', 'BUG IN CLIENT',
                                               'Null check operator', 'MissingPlugin', 'jetsam') if w in text})
    (out / 'summary.json').write_text(json.dumps(summary, indent=2), encoding='utf-8')
    return summary


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument('--app', required=True)
    parser.add_argument('--flows', required=True)
    parser.add_argument('--media', required=True)
    parser.add_argument('--out', required=True)
    args = parser.parse_args()
    out = pathlib.Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    media = make_media(pathlib.Path(args.media))
    runtimes = fl.ios_runtimes()
    results = []
    for family in ('iPhone', 'iPad'):
        candidates = [r for r in runtimes if fl.device_type(r, family)]
        # A runtime that has a current plain model (iPhone 17 Pro, iPad Pro 13-inch (M5)) before a special one
        plain = [r for r in candidates if fl.device_type(r, family)['name'] in PLAIN]
        candidates = plain or candidates
        if not candidates:
            fl.say(f'no runtime with an {family}')
            continue
        results.append(device(family, candidates[-1], pathlib.Path(args.app), pathlib.Path(args.flows), media, out))
    (out / 'summary.json').write_text(json.dumps(results, indent=2), encoding='utf-8')
    for item in results:
        for flow in item.get('flows', []):
            fl.say(f'{item["device"]} {item["runtime"]} {flow["flow"]}: maestro exit {flow["exit"]}, alive after '
                   f'{flow["alive_after"]}, app crash reports {flow["app_reports"]}, words {flow["maestro_crash_words"]}')
        fl.say(f'{item["device"]}: all app crash reports {item.get("app_reports")}, log flags {item.get("log_flags")}, '
               f'error {item.get("error")}')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
