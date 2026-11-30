#!/usr/bin/env python3
"""Attaches the files of an Immuch360 Desktop build to its GitHub release, with SHA256SUMS.txt.

A desktop release has the tag desktop-v<version>-<n>, for desktop build n (desktop-v3.3.0-rc.0-4 is desktop
build 4). Two ways lead to it, and both run this script, so that they give the same release:
  - the workflow immuch360-desktop-release.yml, on the push of such a tag: the Windows ZIP and installer, the Linux
    .deb, .rpm and AppImage (the AppImage from desktop build 32; named without "linux", with its .zsync and the
    corresponding source of the libraries it brings, from desktop build 38), the macOS ZIP and DMG that immuch360-desktop.yml
    built from the tag, and the archive of the corresponding source of libsmb2 (LGPL), which every package carries as
    an asset of the app and which .github/desktop/libsmb2/pack_sources.py makes for every build, with the token of the
    run;
  - the owner, from a computer, with a token of their own: the release notes, or a file built elsewhere.

  desktop_release.py --repo OWNER/NAME --tag TAG [--commit SHA] [--name NAME] [--notes FILE] [FILE ...]
  desktop_release.py --dry-run [--label LABEL] [--sums FILE] FILE ...

The release is created when the tag has none (on the commit given, or the tag's own), as a full release that never
becomes the Latest (prerelease false, make_latest "false", from release 52: the Latest of the repository stays the
release of the phones, which the app reads, and winget refuses pre-releases). Its name and
notes are set only when they are given, so that the workflow never replaces notes written by hand. A file replaces
the asset of the same name. SHA256SUMS.txt is then written again for every asset of the release, whichever way it
came: from the digest GitHub keeps for each asset, from the file itself, or by reading the asset. With the .zsync of the
AppImage among the files, the release appimage-update (a pre-release, never the Latest, made when missing) then holds
that .zsync alone, its URL the address of the AppImage of the build, which is what the update information in the
AppImage points at; a .zsync of a newer build already there is kept.

The token comes from GH_TOKEN or GITHUB_TOKEN, or from --token-file, and is never printed. --api points at another
server (the tests use a fake one). --dry-run reads the files only: with --label it checks that the ten files of a
build are all there and nothing else, and it prints SHA256SUMS.txt (or writes it with --sums), without the network.
Exit codes: 0 done, 1 a check failed or GitHub refused, 2 bad arguments, files or token.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import pathlib
import re
import sys
import urllib.error
import urllib.parse
import urllib.request

API = 'https://api.github.com'
DESKTOP_TAG = re.compile(r'^desktop-v(\d+\.\d+\.\d+(?:-[0-9A-Za-z.]+)?)-(\d+)$')
REPO = re.compile(r'^[\w.-]+/[\w.-]+$')
SUMS = 'SHA256SUMS.txt'
# The release whose .zsync AppImageUpdate reads (the update information of the AppImage, desktop_installers.py): the
# .zsync of the newest desktop build, its URL the full address of that build's AppImage. Not the Latest release of the
# repository, which is the one of the phones; a pre-release, never the Latest, whose tag names no family of the site
UPDATE_TAG = 'appimage-update'
ZSYNC_BUILD = re.compile(r'-desktop\.(\d+)-x86_64\.AppImage\.zsync$')
CONTENT_TYPES = {
    '.zip': 'application/zip',
    '.exe': 'application/vnd.microsoft.portable-executable',
    '.deb': 'application/vnd.debian.binary-package',
    '.rpm': 'application/x-rpm',
    '.appimage': 'application/vnd.appimage',
    '.zsync': 'application/x-zsync',
    '.tar': 'application/x-tar',
    '.dmg': 'application/x-apple-diskimage',
    '.gz': 'application/gzip',
    '.txt': 'text/plain',
}


class Failure(Exception):
    pass


def build_files(label: str) -> list:
    """The files of a build of immuch360-desktop.yml for a label of desktop_version.py"""
    stem = f'Immuch360-Desktop-{label}'
    return [f'{stem}-windows-x64.zip', f'{stem}-windows-x64-setup.exe', f'{stem}-linux-amd64.deb',
            f'{stem}-linux-x86_64.rpm', f'{stem}-x86_64.AppImage', f'{stem}-x86_64.AppImage.zsync',
            f'{stem}-appimage-sources.tar', f'{stem}-macos.zip', f'{stem}-macos.dmg', f'{stem}-libsmb2-sources.tar.gz']


def sha256(path: pathlib.Path) -> str:
    digest = hashlib.sha256()
    with open(path, 'rb') as stream:
        for block in iter(lambda: stream.read(1 << 20), b''):
            digest.update(block)
    return digest.hexdigest()


def sums_text(sums: dict) -> str:
    """The lines of SHA256SUMS.txt, as sha256sum writes them and sha256sum -c reads them"""
    return ''.join(f'{sums[name]}  {name}\n' for name in sorted(sums))


def default_name(tag: str) -> str:
    version, build = DESKTOP_TAG.match(tag).groups()
    return f'Immuch360 Desktop {version}, desktop build {build}'


def default_notes(tag: str) -> str:
    _, build = DESKTOP_TAG.match(tag).groups()
    return (f'Immuch360 Desktop, desktop build {build}: the Windows installer and ZIP, the Linux .deb, .rpm and '
            f'AppImage and the macOS app are below, with the sources of libsmb2 (LGPL) and {SUMS} to check them. The '
            f'release notes follow.\n')


class GitHub:
    def __init__(self, base: str, token: str):
        self.base = base.rstrip('/')
        self.token = token

    def call(self, method: str, url: str, body=None, data: bytes | None = None, content_type='application/json'):
        if not url.startswith('http'):
            url = self.base + url
        headers = {'Authorization': f'Bearer {self.token}', 'Accept': 'application/vnd.github+json',
                   'X-GitHub-Api-Version': '2022-11-28', 'User-Agent': 'immuch360-desktop-release'}
        if body is not None:
            data = json.dumps(body).encode('utf-8')
        if data is not None:
            headers['Content-Type'] = content_type
        request = urllib.request.Request(url, data=data, method=method, headers=headers)
        try:
            with urllib.request.urlopen(request, timeout=900) as response:
                raw = response.read()
        except urllib.error.HTTPError as error:
            if error.code == 404 and method == 'GET':
                return None
            detail = error.read().decode('utf-8', 'replace')[:300]
            raise Failure(f'{method} {urllib.parse.urlsplit(url).path}: HTTP {error.code} {detail}') from None
        return json.loads(raw) if raw else None


def read_asset(url: str) -> str:
    """The SHA-256 of an asset that has no digest on GitHub, read through its public download address"""
    digest = hashlib.sha256()
    request = urllib.request.Request(url, headers={'User-Agent': 'immuch360-desktop-release'})
    with urllib.request.urlopen(request, timeout=900) as response:
        for block in iter(lambda: response.read(1 << 20), b''):
            digest.update(block)
    return digest.hexdigest()


def publish(args, files: list, token: str) -> int:
    github = GitHub(args.api, token)
    tag = urllib.parse.quote(args.tag, safe='')
    notes = args.notes.read_text(encoding='utf-8') if args.notes else None
    release = github.call('GET', f'/repos/{args.repo}/releases/tags/{tag}')
    if release is None:
        body = {'tag_name': args.tag, 'name': args.name or default_name(args.tag),
                'body': notes if notes is not None else default_notes(args.tag), 'prerelease': False,
                'make_latest': 'false', 'draft': False}
        if args.commit:
            body['target_commitish'] = args.commit
        release = github.call('POST', f'/repos/{args.repo}/releases', body)
        print(f'release created: {release["html_url"]}')
    else:
        changes = {key: value for key, value in (('name', args.name), ('body', notes)) if value is not None}
        if changes:
            release = github.call('PATCH', release['url'], changes)
        print(f'release found: {release["html_url"]}' + (f' ({", ".join(sorted(changes))} updated)' if changes else ''))

    upload = release['upload_url'].split('{', 1)[0]
    existing = {asset['name']: asset for asset in release.get('assets', [])}
    local = {}
    for path in files:
        if path.name in existing:
            github.call('DELETE', existing[path.name]['url'])
            print(f'replaced: {path.name}')
        content_type = CONTENT_TYPES.get(path.suffix.lower(), 'application/octet-stream')
        asset = github.call('POST', f'{upload}?{urllib.parse.urlencode({"name": path.name})}', data=path.read_bytes(),
                            content_type=content_type)
        local[path.name] = sha256(path)
        print(f'uploaded: {path.name} ({asset["size"]} bytes)')

    release = github.call('GET', release['url'])
    sums = {}
    for asset in release.get('assets', []):
        if asset['name'] == SUMS:
            continue
        digest = asset.get('digest') or ''
        if asset['name'] in local:
            sums[asset['name']] = local[asset['name']]
            if digest.startswith('sha256:') and digest[7:] != local[asset['name']]:
                raise Failure(f'{asset["name"]}: GitHub holds {digest}, the file is sha256:{local[asset["name"]]}')
        elif digest.startswith('sha256:'):
            sums[asset['name']] = digest[7:]
        else:
            sums[asset['name']] = read_asset(asset['browser_download_url'])
    text = sums_text(sums)
    for asset in release.get('assets', []):
        if asset['name'] == SUMS:
            github.call('DELETE', asset['url'])
    github.call('POST', f'{upload}?{urllib.parse.urlencode({"name": SUMS})}', data=text.encode('utf-8'),
                content_type='text/plain')
    print(f'{SUMS}: {len(sums)} files')
    print(text, end='')
    for path in files:
        if path.name.endswith('.AppImage.zsync'):
            update_information(github, args, path, release)
    return 0


def absolute_zsync(data: bytes, url: str) -> bytes:
    """The .zsync with the full address of its AppImage in place of the name next to it (its header only)"""
    header, gap, rest = data.partition(b'\n\n')
    lines = header.split(b'\n')
    urls = [index for index, line in enumerate(lines) if line.startswith(b'URL: ')]
    if not gap or len(urls) != 1:
        raise Failure('the .zsync has no header with one URL line')
    lines[urls[0]] = b'URL: ' + url.encode('ascii')
    return b'\n'.join(lines) + gap + rest


def update_information(github, args, zsync: pathlib.Path, release: dict) -> None:
    """The release appimage-update holds the .zsync of this build, unless it holds that of a newer one"""
    appimage = zsync.name[:-len('.zsync')]
    assets = {asset['name']: asset for asset in release.get('assets', [])}
    if appimage not in assets:
        raise Failure(f'{zsync.name} without {appimage} in the release')
    build = ZSYNC_BUILD.search(zsync.name)
    holder = github.call('GET', f'/repos/{args.repo}/releases/tags/{UPDATE_TAG}')
    notes = (f'The update information of the Immuch360 Desktop AppImage, which AppImageUpdate and the tools like it '
             f'read: the .zsync of the newest desktop build, now {args.tag}. Nothing to download here: the AppImage '
             f'and the other files of each build are in the release of its build.')
    if holder is None:
        body = {'tag_name': UPDATE_TAG, 'name': 'Immuch360 Desktop AppImage, update information', 'body': notes,
                'prerelease': True, 'make_latest': 'false', 'draft': False}
        if args.commit:
            body['target_commitish'] = args.commit
        holder = github.call('POST', f'/repos/{args.repo}/releases', body)
        print(f'release created: {holder["html_url"]}')
    held = [asset for asset in holder.get('assets', []) if asset['name'].endswith('.AppImage.zsync')]
    for asset in held:
        newer = ZSYNC_BUILD.search(asset['name'])
        if build and newer and int(newer.group(1)) > int(build.group(1)):
            print(f'{UPDATE_TAG}: kept {asset["name"]}, of a newer build than {args.tag}')
            return
    data = absolute_zsync(zsync.read_bytes(), assets[appimage]['browser_download_url'])
    for asset in held:
        github.call('DELETE', asset['url'])
    upload = holder['upload_url'].split('{', 1)[0]
    github.call('POST', f'{upload}?{urllib.parse.urlencode({"name": zsync.name})}', data=data,
                content_type=CONTENT_TYPES['.zsync'])
    github.call('PATCH', holder['url'], {'body': notes})
    print(f'{UPDATE_TAG}: {zsync.name}, for {assets[appimage]["browser_download_url"]}')


def dry_run(args, files: list) -> int:
    names = [path.name for path in files]
    problems = []
    if args.label:
        wanted = build_files(args.label)
        problems += [f'missing: {name}' for name in wanted if name not in names]
        problems += [f'not a file of the build: {name}' for name in names if name not in wanted]
    sums = {path.name: sha256(path) for path in files}
    text = sums_text(sums)
    if args.sums:
        args.sums.write_text(text, encoding='utf-8', newline='\n')
    for path in files:
        print(f'{path.name}: {path.stat().st_size / 1e6:.1f} MB')
    print(text, end='')
    for line in problems:
        print(line)
    return 1 if problems else 0


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument('files', nargs='*', type=pathlib.Path, metavar='FILE')
    parser.add_argument('--repo', help='OWNER/NAME of the repository')
    parser.add_argument('--tag', help='desktop-v<version>-<n>')
    parser.add_argument('--commit', help='the commit of a release made here; the tag\'s own commit otherwise')
    parser.add_argument('--name', help='the name of the release (kept as it is when not given)')
    parser.add_argument('--notes', type=pathlib.Path, help='a Markdown file, the notes of the release')
    parser.add_argument('--token-file', type=pathlib.Path, help='a file holding the token')
    parser.add_argument('--api', default=API, help=argparse.SUPPRESS)
    parser.add_argument('--dry-run', action='store_true', help='check and sum the files, no network')
    parser.add_argument('--label', help='with --dry-run: the label of the build, whose ten files must be there')
    parser.add_argument('--sums', type=pathlib.Path, help=f'with --dry-run: write {SUMS} there')
    args = parser.parse_args(argv)

    missing = [str(path) for path in args.files if not path.is_file()]
    if missing:
        print('no such file: ' + ', '.join(missing))
        return 2
    files = [path for path in args.files if path.name != SUMS]
    if len({path.name for path in files}) != len(files):
        print('two files with the same name')
        return 2
    if args.dry_run:
        return dry_run(args, files)
    if not args.repo or not REPO.match(args.repo):
        print('--repo OWNER/NAME is needed')
        return 2
    if not args.tag or not DESKTOP_TAG.match(args.tag):
        print(f'--tag {args.tag!r} is not a desktop release tag (desktop-v<version>-<n>)')
        return 2
    if args.notes and not args.notes.is_file():
        print(f'no notes file at {args.notes}')
        return 2
    token = os.environ.get('GH_TOKEN') or os.environ.get('GITHUB_TOKEN')
    if args.token_file:
        token = args.token_file.read_text(encoding='utf-8').strip()
    if not token:
        print('no token: set GH_TOKEN or GITHUB_TOKEN, or give --token-file')
        return 2
    try:
        return publish(args, files, token)
    except (Failure, urllib.error.URLError, OSError) as error:
        print(f'desktop_release: {error}'.replace(token, '***'))
        return 1


if __name__ == '__main__':
    sys.exit(main())
