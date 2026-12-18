#!/usr/bin/env python3
"""The jar of the OpenAPI generator for the code generation of the app, from the Actions cache or from Maven Central.

  openapi_generator_jar.py --cache DIR --cli DIR [--config open-api/openapitools.json]

The npm package @openapitools/openapi-generator-cli (mise.toml) downloads the generator's jar, at the version of
open-api/openapitools.json, from Maven Central at its first run, in one attempt: a refusal of Maven Central ("Your ip
has exceeded rate limits", HTTP 429, on the addresses the hosted runners share) failed the code generation and every
job after it (Desktop 50290544280, 50321835927 and 50340710091, Android lab 50332246220, 18 December 2026). The
workflows keep the jar in the Actions cache, keyed by open-api/openapitools.json (which holds the version), in the
folder --cache; this script:

  - takes the jar from that folder when it is there with the SHA-1 kept beside it;
  - otherwise downloads it from Maven Central with the .sha1 Maven Central publishes beside it, in up to
    IMMUCH360_JAR_ATTEMPTS attempts (4), the pause between two starting at IMMUCH360_JAR_PAUSE seconds (20) and
    doubling, or the Retry-After of a refusal when it is longer (120 s at most), each request limited to 120 s; the jar
    is kept in the folder only when its SHA-1 is the published one;
  - puts it where the generator looks for it: versions/<version>.jar in the folder of the package, found under --cli
    (the folder mise installed it to), or the storageDir of the configuration when it names one. The generator then
    finds it and downloads nothing.

IMMUCH360_MAVEN_URL replaces https://repo1.maven.org/maven2, the generator's own default (the tests use a fake server).
"""
import argparse
import hashlib
import json
import os
import pathlib
import sys
import time
import urllib.error
import urllib.request

GROUP, ARTIFACT = 'org/openapitools', 'openapi-generator-cli'
REQUEST_TIMEOUT = 120
LONGEST_PAUSE = 120


class Refused(Exception):
    def __init__(self, reason: str, retry_after: float = 0):
        super().__init__(reason)
        self.retry_after = retry_after


def setting(name: str, default: int) -> int:
    value = os.environ.get(name) or str(default)
    if not value.isdigit():
        sys.exit(f'::error::{name} must be a number, not {value}')
    return int(value)


def fetch(url: str) -> bytes:
    request = urllib.request.Request(url, headers={'User-Agent': 'immuch360-ci'})
    try:
        with urllib.request.urlopen(request, timeout=REQUEST_TIMEOUT) as answer:
            return answer.read()
    except urllib.error.HTTPError as error:
        retry_after = error.headers.get('Retry-After', '') if error.headers else ''
        said = error.read(300).decode('utf-8', 'replace').strip()
        raise Refused(f'HTTP {error.code}{": " + said if said else ""}',
                      float(retry_after) if retry_after.isdigit() else 0) from None
    except (urllib.error.URLError, OSError) as error:
        raise Refused(str(getattr(error, 'reason', error))) from None


def download(version: str) -> tuple:
    """The jar and its SHA-1 from Maven Central, checked; exits after the last attempt"""
    base = (os.environ.get('IMMUCH360_MAVEN_URL') or 'https://repo1.maven.org/maven2').rstrip('/')
    url = f'{base}/{GROUP}/{ARTIFACT}/{version}/{ARTIFACT}-{version}.jar'
    attempts = max(1, setting('IMMUCH360_JAR_ATTEMPTS', 4))
    pause = setting('IMMUCH360_JAR_PAUSE', 20)
    for attempt in range(1, attempts + 1):
        try:
            published = fetch(url + '.sha1').decode('ascii', 'replace').split()[0].strip().lower()
            jar = fetch(url)
            sha1 = hashlib.sha1(jar).hexdigest()
            if sha1 == published:
                print(f'{url}: {len(jar)} bytes at attempt {attempt} of {attempts}, SHA-1 {sha1} as published')
                return jar, sha1
            reason, retry_after = f'SHA-1 {sha1} of {len(jar)} bytes, {published} published', 0
        except Refused as refused:
            reason, retry_after = str(refused), refused.retry_after
        except IndexError:
            reason, retry_after = 'an empty .sha1', 0
        if attempt == attempts:
            sys.exit(f'::error::{url}: attempt {attempt} of {attempts} failed ({reason}): no jar for the code '
                     'generation')
        wait = min(LONGEST_PAUSE, max(pause, retry_after))
        print(f'::warning::{url}: attempt {attempt} of {attempts} failed ({reason}), again in {wait:g} s', flush=True)
        time.sleep(wait)
        pause *= 2
    raise AssertionError('not reached')


def package_folders(cli: pathlib.Path) -> list:
    """The folders of the package @openapitools/openapi-generator-cli under the folder mise installed it to"""
    found = {}
    for folder, children, files in os.walk(cli):
        path = pathlib.Path(folder)
        if path.name == ARTIFACT and path.parent.name == '@openapitools' and 'main.js' in files:
            found[os.path.realpath(path)] = path
            children.clear()
    return sorted(found.values())


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument('--cache', required=True, type=pathlib.Path)
    parser.add_argument('--cli', required=True, type=pathlib.Path)
    parser.add_argument('--config', type=pathlib.Path, default=pathlib.Path('open-api/openapitools.json'))
    args = parser.parse_args()

    config = json.loads(args.config.read_text(encoding='utf-8'))['generator-cli']
    version = config['version']
    if config.get('storageDir'):
        targets = [(args.config.parent / config['storageDir']).resolve()]
    else:
        targets = [folder / 'versions' for folder in package_folders(args.cli)]
        if not targets:
            sys.exit(f'::error::no @openapitools/{ARTIFACT} package under {args.cli}')

    kept, kept_sha1 = args.cache / f'{version}.jar', args.cache / f'{version}.jar.sha1'
    jar = None
    if kept.is_file() and kept_sha1.is_file():
        data = kept.read_bytes()
        sha1 = hashlib.sha1(data).hexdigest()
        if sha1 == kept_sha1.read_text(encoding='ascii').strip():
            print(f'OpenAPI generator {version}: the jar from the Actions cache, {len(data)} bytes, SHA-1 {sha1}')
            jar = data
        else:
            print(f'::warning::the jar of the Actions cache has the SHA-1 {sha1}, not the one kept with it: downloaded')
    if jar is None:
        jar, sha1 = download(version)
        args.cache.mkdir(parents=True, exist_ok=True)
        kept.write_bytes(jar)
        kept_sha1.write_text(sha1 + '\n', encoding='ascii')
    for target in targets:
        target.mkdir(parents=True, exist_ok=True)
        part = target / f'{version}.jar.part'
        part.write_bytes(jar)
        part.replace(target / f'{version}.jar')
        print(f'put in {target / (version + ".jar")}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
