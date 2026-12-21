#!/usr/bin/env python3
"""First launch of the iOS app in clean simulators, and a listing of a device app bundle (probe, not product code).

sims:   for each scenario a new simulator (created, erased, booted, nothing set but the locale of the locale case), the
        app installed, launched with its console attached, 90 s, screenshot, alive or not, terminated, launched a
        second time, 90 s, screenshot, alive or not. Kept: the console of each launch, the system log of the process,
        the crash reports (.ips) written during the case, the screenshots, a summary.json.
bundle: the Mach-O files of an .app (Runner, frameworks, dylibs, app extensions): linked libraries resolved inside the
        bundle or the system, minos of each binary, MinimumOSVersion of each framework, Info.plist, privacy manifests.
"""

import argparse
import json
import os
import pathlib
import plistlib
import re
import shutil
import signal
import subprocess
import sys
import time

WAIT = 90


def say(text: str) -> None:
    print(text, flush=True)


def run(command: list, timeout: float = 600, **kwargs) -> subprocess.CompletedProcess:
    try:
        return subprocess.run(command, text=True, capture_output=True, timeout=timeout, **kwargs)
    except subprocess.TimeoutExpired as error:
        return subprocess.CompletedProcess(command, 124, error.stdout or '', f'timeout after {timeout} s')


def simctl_json(*what: str) -> dict:
    return json.loads(run(['xcrun', 'simctl', 'list', '-j', *what]).stdout)


def version_key(text: str) -> tuple:
    return tuple(int(part) for part in re.findall(r'\d+', text))


def ios_runtimes() -> list:
    runtimes = [r for r in simctl_json('runtimes')['runtimes']
                if r.get('platform', r.get('name', '')).startswith('iOS') and r.get('isAvailable')]
    return sorted(runtimes, key=lambda r: version_key(r['version']))


def device_type(runtime: dict, family: str) -> dict | None:
    kinds = [k for k in runtime.get('supportedDeviceTypes', []) if k.get('productFamily') == family]
    if not kinds:
        return None
    # A plain current model when there is one (what a reviewer holds), else the last one listed
    for wanted in ('iPhone 17 Pro', 'iPhone 17', 'iPhone 16 Pro', 'iPad Pro 13-inch (M5)', 'iPad Air 13-inch (M3)',
                   'iPad (A16)'):
        for kind in kinds:
            if kind['name'] == wanted:
                return kind
    return kinds[-1]


def app_of(app: pathlib.Path) -> tuple:
    with open(app / 'Info.plist', 'rb') as handle:
        info = plistlib.load(handle)
    return info['CFBundleIdentifier'], info['CFBundleExecutable']


def launchctl_line(udid: str, bundle: str) -> str:
    listing = run(['xcrun', 'simctl', 'spawn', udid, 'launchctl', 'list'], timeout=60)
    lines = [line for line in listing.stdout.splitlines() if bundle in line]
    return ' | '.join(lines) if lines else '(no launchctl entry)'


def host_processes(udid: str, executable: str) -> list:
    listing = run(['ps', '-axo', 'pid,stat,etime,command'], timeout=60)
    return [line.strip() for line in listing.stdout.splitlines() if udid in line and f'.app/{executable}' in line]


def alive(udid: str, bundle: str, executable: str) -> dict:
    line = launchctl_line(udid, bundle)
    processes = host_processes(udid, executable)
    pid_running = False
    for part in line.split(' | '):
        fields = part.split('\t') if '\t' in part else part.split()
        if fields and fields[0].isdigit():
            pid_running = True
    return {'launchctl': line, 'processes': processes, 'running': pid_running or bool(processes)}


class Simulator:
    def __init__(self, name: str, kind: dict, runtime: dict, out: pathlib.Path):
        self.out = out
        created = run(['xcrun', 'simctl', 'create', name, kind['identifier'], runtime['identifier']])
        if created.returncode != 0:
            raise RuntimeError(f'simctl create: {created.stderr.strip()}')
        self.udid = created.stdout.strip()
        say(f'{name}: {kind["name"]} on {runtime["name"]} ({runtime.get("buildversion", "")}), {self.udid}')
        erased = run(['xcrun', 'simctl', 'erase', self.udid])
        say(f'  erase: {erased.returncode} {erased.stderr.strip()[:200]}')
        self.boot()

    def boot(self) -> None:
        booted = run(['xcrun', 'simctl', 'boot', self.udid])
        say(f'  boot: {booted.returncode} {booted.stderr.strip()[:200]}')
        status = run(['xcrun', 'simctl', 'bootstatus', self.udid, '-b'], timeout=1200)
        say(f'  bootstatus: {status.returncode} {status.stdout.strip()[-200:]}')
        # The first seconds after a boot the system still starts its services
        time.sleep(20)

    def shutdown(self) -> None:
        run(['xcrun', 'simctl', 'shutdown', self.udid], timeout=300)

    def delete(self) -> None:
        run(['xcrun', 'simctl', 'delete', self.udid], timeout=300)

    def spawn(self, *command: str) -> subprocess.CompletedProcess:
        return run(['xcrun', 'simctl', 'spawn', self.udid, *command], timeout=120)

    def screenshot(self, path: pathlib.Path) -> bool:
        taken = run(['xcrun', 'simctl', 'io', self.udid, 'screenshot', str(path)], timeout=120)
        return taken.returncode == 0


def diagnostic_reports(since: float) -> list:
    found = []
    for folder in (pathlib.Path.home() / 'Library/Logs/DiagnosticReports',
                   pathlib.Path.home() / 'Library/Logs/DiagnosticReports/Retired'):
        if folder.is_dir():
            for path in folder.iterdir():
                try:
                    if path.is_file() and path.stat().st_mtime >= since:
                        found.append(path)
                except OSError:
                    pass
    return found


def one_launch(sim: Simulator, bundle: str, executable: str, out: pathlib.Path, tag: str) -> dict:
    console = out / f'{tag}-console.log'
    result = {'tag': tag}
    with open(console, 'w', encoding='utf-8') as handle:
        started = time.time()
        launcher = subprocess.Popen(['xcrun', 'simctl', 'launch', '--console-pty', sim.udid, bundle],
                                    stdout=handle, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL)
        time.sleep(6)
        state = alive(sim.udid, bundle, executable)
        if launcher.poll() is not None and not state['running']:
            # simctl may refuse --console-pty without a terminal: a plain launch then, the console in the system log
            handle.write(f'\n[probe] simctl launch --console-pty ended with {launcher.returncode}: plain launch\n')
            handle.flush()
            plain = run(['xcrun', 'simctl', 'launch', sim.udid, bundle], timeout=120)
            handle.write(f'[probe] plain launch: {plain.returncode} {plain.stdout.strip()} {plain.stderr.strip()}\n')
            handle.flush()
            result['launch'] = 'plain'
        else:
            result['launch'] = 'console-pty'
        samples = []
        first_dead = None
        while time.time() - started < WAIT:
            time.sleep(10)
            state = alive(sim.udid, bundle, executable)
            seconds = round(time.time() - started)
            samples.append({'t': seconds, 'running': state['running']})
            if not state['running'] and first_dead is None:
                first_dead = seconds
        result['screenshot'] = sim.screenshot(out / f'{tag}.png')
        final = alive(sim.udid, bundle, executable)
        result.update({'samples': samples, 'first_seen_dead_s': first_dead, 'alive_at_end': final['running'],
                       'launchctl': final['launchctl'], 'processes': final['processes']})
        terminated = run(['xcrun', 'simctl', 'terminate', sim.udid, bundle], timeout=120)
        result['terminate'] = f'{terminated.returncode} {terminated.stderr.strip()[:200]}'
        try:
            launcher.wait(timeout=30)
        except subprocess.TimeoutExpired:
            launcher.kill()
            launcher.wait(timeout=30)
        result['launcher_exit'] = launcher.returncode
    text = console.read_text(encoding='utf-8', errors='replace')
    result['console_flags'] = sorted({word for word in ('EXCEPTION CAUGHT', 'Unhandled Exception', 'Fatal error',
                                                         'fatal error', 'SIGABRT', 'SIGSEGV', 'SIGKILL', 'Terminating',
                                                         'Invalid argument', 'Null check operator', 'StateError',
                                                         'Bad state', 'LateInitializationError', 'MissingPlugin',
                                                         'PlatformException', 'dyld', 'crash')
                                      if word in text})
    say(f'  {tag}: alive at end {result["alive_at_end"]}, first seen dead {first_dead}, '
        f'launcher exit {result["launcher_exit"]}, flags {result["console_flags"]}')
    return result


def scenario(name: str, kind: dict, runtime: dict, app: pathlib.Path, out_root: pathlib.Path,
             locale: str | None) -> dict:
    out = out_root / name
    out.mkdir(parents=True, exist_ok=True)
    bundle, executable = app_of(app)
    summary = {'name': name, 'device': kind['name'], 'runtime': runtime['name'],
               'runtime_build': runtime.get('buildversion'), 'bundle': bundle, 'locale_set': locale}
    since = time.time() - 2
    sim = None
    stream = None
    try:
        sim = Simulator(f'probe-{name}', kind, runtime, out)
        summary['udid'] = sim.udid
        if locale:
            language = locale.replace('_', '-')
            for key, value in (('AppleLanguages', ['-array', language]), ('AppleLocale', ['-string', locale])):
                wrote = sim.spawn('defaults', 'write', 'Apple Global Domain', key, *value)
                say(f'  defaults write {key}: {wrote.returncode} {wrote.stderr.strip()[:200]}')
            sim.shutdown()
            sim.boot()
        for key in ('AppleLanguages', 'AppleLocale'):
            read = sim.spawn('defaults', 'read', 'Apple Global Domain', key)
            summary[key] = (read.stdout.strip() or read.stderr.strip())[:200]
        say(f'  locale: {summary.get("AppleLocale")} {summary.get("AppleLanguages")!r}')
        handle = open(out / 'system.log', 'w', encoding='utf-8')
        predicate = (f'process == "{executable}" OR eventMessage CONTAINS "{bundle}" '
                     f'OR process == "ReportCrash" OR (process == "SpringBoard" AND eventMessage CONTAINS[c] "crash")')
        stream = subprocess.Popen(['xcrun', 'simctl', 'spawn', sim.udid, 'log', 'stream', '--style', 'compact',
                                   '--level', 'debug', '--predicate', predicate],
                                  stdout=handle, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL)
        time.sleep(3)
        installed = run(['xcrun', 'simctl', 'install', sim.udid, str(app)], timeout=600)
        summary['install'] = f'{installed.returncode} {installed.stderr.strip()[:300]}'
        say(f'  install: {summary["install"]}')
        summary['first'] = one_launch(sim, bundle, executable, out, 'launch1')
        time.sleep(5)
        summary['second'] = one_launch(sim, bundle, executable, out, 'launch2')
        container = run(['xcrun', 'simctl', 'get_app_container', sim.udid, bundle, 'data'], timeout=60)
        data = container.stdout.strip()
        if data and pathlib.Path(data).is_dir():
            listing = []
            for path in sorted(pathlib.Path(data).rglob('*')):
                if path.is_file():
                    listing.append(f'{path.stat().st_size:>12} {path.relative_to(data)}')
            (out / 'data-container.txt').write_text('\n'.join(listing) + '\n', encoding='utf-8')
    except Exception as error:  # the summary says what failed, the other cases still run
        summary['error'] = repr(error)
        say(f'  error: {error!r}')
    finally:
        if stream is not None:
            stream.send_signal(signal.SIGINT)
            try:
                stream.wait(timeout=30)
            except subprocess.TimeoutExpired:
                stream.kill()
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
        reports = diagnostic_reports(since)
        summary['diagnostic_reports'] = [path.name for path in reports]
        for path in reports:
            shutil.copy2(path, out / path.name)
        say(f'  crash reports written during the case: {summary["diagnostic_reports"]}')
    (out / 'summary.json').write_text(json.dumps(summary, indent=2), encoding='utf-8')
    return summary


def command_sims(args) -> int:
    out = pathlib.Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    app = pathlib.Path(args.app)
    (out / 'simctl-runtimes.txt').write_text(run(['xcrun', 'simctl', 'list', 'runtimes']).stdout, encoding='utf-8')
    (out / 'simctl-devices.txt').write_text(run(['xcrun', 'simctl', 'list', 'devices']).stdout, encoding='utf-8')
    (out / 'simctl-devicetypes.txt').write_text(run(['xcrun', 'simctl', 'list', 'devicetypes']).stdout,
                                                encoding='utf-8')
    runtimes = ios_runtimes()
    for runtime in runtimes:
        say(f'runtime {runtime["name"]} {runtime.get("buildversion", "")} {runtime["identifier"]}')
    iphone = [r for r in runtimes if device_type(r, 'iPhone')]
    ipad = [r for r in runtimes if device_type(r, 'iPad')]
    cases = []
    if iphone:
        newest = iphone[-1]
        cases.append(('iphone-newest', device_type(newest, 'iPhone'), newest, None))
    if ipad:
        newest_pad = ipad[-1]
        cases.append(('ipad-newest', device_type(newest_pad, 'iPad'), newest_pad, None))
    if iphone:
        cases.append(('iphone-newest-en_US', device_type(iphone[-1], 'iPhone'), iphone[-1], 'en_US'))
        older = [r for r in iphone if version_key(r['version'])[:2] < version_key(iphone[-1]['version'])[:2]]
        if older:
            cases.append(('iphone-older', device_type(older[-1], 'iPhone'), older[-1], None))
        else:
            say('no older iOS runtime with an iPhone on this image')
    summaries = []
    for name, kind, runtime, locale in cases:
        summaries.append(scenario(name, kind, runtime, app, out, locale))
    (out / 'summary.json').write_text(json.dumps(summaries, indent=2), encoding='utf-8')
    for item in summaries:
        first, second = item.get('first', {}), item.get('second', {})
        say(f'{item["name"]}: first alive {first.get("alive_at_end")}, second alive {second.get("alive_at_end")}, '
            f'reports {item.get("diagnostic_reports")}, error {item.get("error")}')
    return 0


# ---------------------------------------------------------------- bundle


def macho_files(app: pathlib.Path) -> list:
    files = []
    for path in sorted(app.rglob('*')):
        if path.is_file() and not path.is_symlink():
            with open(path, 'rb') as handle:
                magic = handle.read(4)
            if magic in (b'\xcf\xfa\xed\xfe', b'\xce\xfa\xed\xfe', b'\xca\xfe\xba\xbe', b'\xbe\xba\xfe\xca'):
                files.append(path)
    return files


def load_commands(path: pathlib.Path) -> dict:
    text = run(['otool', '-l', str(path)]).stdout
    result = {'dylibs': [], 'rpaths': [], 'minos': None, 'sdk': None, 'id': None}
    command = None
    for line in text.splitlines():
        line = line.strip()
        if line.startswith('cmd '):
            command = line.split()[1]
        elif line.startswith('name ') and command in ('LC_LOAD_DYLIB', 'LC_LOAD_WEAK_DYLIB', 'LC_REEXPORT_DYLIB',
                                                      'LC_LAZY_LOAD_DYLIB', 'LC_LOAD_UPWARD_DYLIB'):
            result['dylibs'].append({'name': line.split()[1], 'kind': command})
        elif line.startswith('name ') and command == 'LC_ID_DYLIB':
            result['id'] = line.split()[1]
        elif line.startswith('path ') and command == 'LC_RPATH':
            result['rpaths'].append(line.split()[1])
        elif line.startswith('minos ') and command == 'LC_BUILD_VERSION':
            result['minos'] = line.split()[1]
        elif line.startswith('sdk ') and command == 'LC_BUILD_VERSION':
            result['sdk'] = line.split()[1]
        elif line.startswith('version ') and command == 'LC_VERSION_MIN_IPHONEOS':
            result['minos'] = line.split()[1]
    return result


def resolve(name: str, binary: pathlib.Path, main: pathlib.Path, rpaths: list) -> str | None:
    def expand(text: str) -> pathlib.Path:
        return pathlib.Path(text.replace('@executable_path', str(main.parent))
                            .replace('@loader_path', str(binary.parent)))
    if name.startswith('@rpath/'):
        for rpath in rpaths:
            candidate = expand(rpath) / name[len('@rpath/'):]
            if candidate.exists():
                return str(candidate)
        return None
    if name.startswith('@'):
        candidate = expand(name)
        return str(candidate) if candidate.exists() else None
    return 'system'


def command_bundle(args) -> int:
    app = pathlib.Path(args.app)
    out = pathlib.Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    with open(app / 'Info.plist', 'rb') as handle:
        info = plistlib.load(handle)
    (out / 'Info.plist.json').write_text(json.dumps(info, indent=2, default=str, sort_keys=True), encoding='utf-8')
    app_min = info.get('MinimumOSVersion')
    main = app / info['CFBundleExecutable']
    problems = []
    report = {'app': app.name, 'MinimumOSVersion': app_min, 'binaries': {}, 'frameworks': {}, 'system_libraries': {},
              'privacy_manifests': [], 'appex': {}}
    for path in macho_files(app):
        rel = str(path.relative_to(app))
        commands = load_commands(path)
        archs = run(['lipo', '-archs', str(path)]).stdout.strip()
        # An extension's executable resolves @executable_path against its own folder
        own_main = main
        for parent in path.parents:
            if parent.suffix == '.appex':
                with open(parent / 'Info.plist', 'rb') as handle:
                    own_main = parent / plistlib.load(handle)['CFBundleExecutable']
                break
        linked = []
        for dylib in commands['dylibs']:
            where = resolve(dylib['name'], path, own_main, commands['rpaths'])
            if where == 'system':
                report['system_libraries'].setdefault(dylib['name'], []).append(rel)
            elif where is None and dylib['kind'] != 'LC_LOAD_WEAK_DYLIB':
                problems.append(f'{rel}: links {dylib["name"]} ({dylib["kind"]}), not in the bundle')
            linked.append({**dylib, 'resolved': where if where in (None, 'system') else
                           str(pathlib.Path(where).relative_to(app)) if str(where).startswith(str(app)) else where})
        if commands['minos'] and app_min and version_key(commands['minos']) > version_key(app_min):
            problems.append(f'{rel}: minos {commands["minos"]} above the app MinimumOSVersion {app_min}')
        report['binaries'][rel] = {'archs': archs, 'minos': commands['minos'], 'sdk': commands['sdk'],
                                   'id': commands['id'], 'rpaths': commands['rpaths'], 'linked': linked}
    for framework in sorted(app.rglob('*.framework')):
        rel = str(framework.relative_to(app))
        plist = framework / 'Info.plist'
        entry = {'info_plist': plist.exists()}
        if plist.exists():
            with open(plist, 'rb') as handle:
                fw = plistlib.load(handle)
            entry.update({key: fw.get(key) for key in ('CFBundleExecutable', 'CFBundleIdentifier', 'MinimumOSVersion',
                                                       'CFBundleShortVersionString', 'CFBundleSupportedPlatforms')})
            executable = fw.get('CFBundleExecutable')
            entry['binary'] = bool(executable) and (framework / executable).is_file()
            if not entry['binary']:
                problems.append(f'{rel}: no binary {executable}')
            if fw.get('MinimumOSVersion') and app_min and version_key(fw['MinimumOSVersion']) > version_key(app_min):
                problems.append(f'{rel}: MinimumOSVersion {fw["MinimumOSVersion"]} above the app {app_min}')
        else:
            problems.append(f'{rel}: no Info.plist')
        report['frameworks'][rel] = entry
    for appex in sorted(app.rglob('*.appex')):
        with open(appex / 'Info.plist', 'rb') as handle:
            ex = plistlib.load(handle)
        report['appex'][str(appex.relative_to(app))] = {key: ex.get(key) for key in (
            'CFBundleIdentifier', 'MinimumOSVersion', 'CFBundleExecutable', 'CFBundleVersion',
            'CFBundleShortVersionString', 'NSExtension')}
    report['privacy_manifests'] = [str(p.relative_to(app)) for p in sorted(app.rglob('PrivacyInfo.xcprivacy'))]
    report['problems'] = problems
    (out / 'bundle.json').write_text(json.dumps(report, indent=2, default=str, sort_keys=True), encoding='utf-8')
    lines = [f'app {app.name} MinimumOSVersion {app_min}']
    for rel, item in report['binaries'].items():
        lines.append(f'BIN {rel} archs={item["archs"]} minos={item["minos"]} sdk={item["sdk"]} rpaths={item["rpaths"]}')
        for dylib in item['linked']:
            lines.append(f'    {dylib["kind"]} {dylib["name"]} -> {dylib["resolved"]}')
    for rel, item in report['frameworks'].items():
        lines.append(f'FW {rel} {json.dumps(item, sort_keys=True, default=str)}')
    for rel, item in report['appex'].items():
        lines.append(f'APPEX {rel} {json.dumps(item, sort_keys=True, default=str)}')
    for name in report['privacy_manifests']:
        lines.append(f'PRIVACY {name}')
    for problem in problems:
        lines.append(f'PROBLEM {problem}')
    (out / 'bundle.txt').write_text('\n'.join(lines) + '\n', encoding='utf-8')
    files = sorted(str(p.relative_to(app)) for p in app.rglob('*') if p.is_file() and 'flutter_assets' not in p.parts)
    (out / 'files.txt').write_text('\n'.join(files) + '\n', encoding='utf-8')
    say(f'{len(report["binaries"])} Mach-O files, {len(report["frameworks"])} frameworks, {len(problems)} problems')
    for problem in problems:
        say(f'PROBLEM {problem}')
    return 0


def main(argv=None) -> int:
    parser = argparse.ArgumentParser()
    commands = parser.add_subparsers(dest='command', required=True)
    sims = commands.add_parser('sims')
    sims.add_argument('--app', required=True)
    sims.add_argument('--out', required=True)
    bundle = commands.add_parser('bundle')
    bundle.add_argument('--app', required=True)
    bundle.add_argument('--out', required=True)
    args = parser.parse_args(argv)
    return command_sims(args) if args.command == 'sims' else command_bundle(args)


if __name__ == '__main__':
    sys.exit(main())
