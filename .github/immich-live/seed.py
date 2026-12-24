#!/usr/bin/env python3
"""Seed a throwaway Immich server for the live test of the app (mobile/test/infrastructure/immich_server_live_test.dart,
lots IMMICH-4-READY and SYNC-FAIL-TRUTH): an admin (the app's user), a second user who is a partner both ways and
uploads one photo, the media of --media uploaded with the fields the app sends, an album with the second user as
editor, a shared link, a person, a tag, a memory and a comment.

The passwords are made here and written only to --env-file (chmod 600); never printed. On a GitHub runner they are
masked in the log too. Standard library only.
"""

import argparse
import hashlib
import json
import mimetypes
import os
import secrets
import string
import sys
import time
import urllib.error
import urllib.request
import uuid
from pathlib import Path

ADMIN = 'probe-admin@immuch.test'
ON_GITHUB = os.environ.get('GITHUB_ACTIONS') == 'true'
PARTNER = 'probe-partner@immuch.test'
ALBUM_NAME = 'Compat album'
ALBUM_FILES = ('pano_lilienstein.jpg', 'flat_the_sky_is_on_fire.jpg')
PARTNER_FILE = 'flat_partner.jpg'


class ApiError(RuntimeError):
    def __init__(self, method, path, status, body):
        super().__init__(f'{method} {path} -> HTTP {status}: {body[:300]}')
        self.status = status


def request(base, method, path, token=None, body=None, raw=None, ctype=None, timeout=120):
    headers = {'Accept': 'application/json'}
    if token:
        headers['Authorization'] = f'Bearer {token}'
    data = None
    if raw is not None:
        data = raw
        headers['Content-Type'] = ctype
    elif body is not None:
        data = json.dumps(body).encode()
        headers['Content-Type'] = 'application/json'
    req = urllib.request.Request(base + path, data=data, method=method, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            payload = resp.read()
            if 'json' in resp.headers.get('Content-Type', '') and payload:
                return resp.status, json.loads(payload)
            return resp.status, payload
    except urllib.error.HTTPError as err:
        raise ApiError(method, path, err.code, err.read().decode(errors='replace')) from None


def mask(secret):
    # A command of the GitHub runner, which hides the value in the log; nothing is printed elsewhere
    if ON_GITHUB:
        print(f'::add-mask::{secret}', flush=True)


def password():
    alphabet = string.ascii_letters + string.digits
    while True:
        value = ''.join(secrets.choice(alphabet) for _ in range(24))
        if any(c.islower() for c in value) and any(c.isupper() for c in value) and any(c.isdigit() for c in value):
            return value


def multipart(fields, path):
    boundary = '----immuchprobe' + uuid.uuid4().hex
    parts = [f'--{boundary}\r\nContent-Disposition: form-data; name="{k}"\r\n\r\n{v}\r\n'.encode() for k, v in fields.items()]
    mime = mimetypes.guess_type(path.name)[0] or 'application/octet-stream'
    parts.append(f'--{boundary}\r\nContent-Disposition: form-data; name="assetData"; filename="{path.name}"\r\n'
                 f'Content-Type: {mime}\r\n\r\n'.encode())
    parts.append(path.read_bytes())
    parts.append(f'\r\n--{boundary}--\r\n'.encode())
    return b''.join(parts), f'multipart/form-data; boundary={boundary}'


def app_fields(path, device):
    # The fields of the app's uploads (background_upload.service.dart buildUploadTask), deviceAssetId and deviceId kept
    stamp = time.strftime('%Y-%m-%dT%H:%M:%S.000Z', time.gmtime(path.stat().st_mtime))
    return {
        'filename': path.name,
        'deviceAssetId': f'probe-{path.name}',
        'deviceId': device,
        'fileCreatedAt': stamp,
        'fileModifiedAt': stamp,
        'isFavorite': 'false',
        'duration': '0',
    }


def upload(base, token, path, device):
    body, ctype = multipart(app_fields(path, device), path)
    status, result = request(base, 'POST', '/api/assets', token, raw=body, ctype=ctype, timeout=600)
    print(f'uploaded {path.name}: http {status}, {result.get("status")}', flush=True)
    return result['id']


def wait_assets(base, token, ids, timeout):
    deadline = time.time() + timeout
    retry_at = time.time() + 90
    pending = dict(ids)
    while pending:
        if retry_at and time.time() > retry_at:
            # A thumbnail job that failed (4.0.0 once answered "Output stream closed" from ffmpeg for the video) is
            # asked once more, and said so in the log
            print(f'thumbnails still missing after 90 s for {sorted(pending)}: regenerate-thumbnail asked once', flush=True)
            request(base, 'POST', '/api/assets/jobs', token, body={'assetIds': list(pending.values()), 'name': 'regenerate-thumbnail'})
            retry_at = None
        for name, asset_id in list(pending.items()):
            _, asset = request(base, 'GET', f'/api/assets/{asset_id}', token)
            exif = asset.get('exifInfo') or {}
            done = bool(asset.get('thumbhash'))
            if name.startswith('pano_'):
                done = done and exif.get('projectionType') == 'EQUIRECTANGULAR'
            if done:
                try:
                    status, _ = request(base, 'GET', f'/api/assets/{asset_id}/thumbnail?size=preview', token)
                    done = status == 200
                except ApiError:
                    done = False
            if done:
                del pending[name]
        if not pending:
            return
        if time.time() > deadline:
            raise SystemExit(f'jobs not finished within {timeout:.0f} s for: {", ".join(sorted(pending))}')
        time.sleep(3)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--base-url', default='http://127.0.0.1:2283')
    parser.add_argument('--env-file', type=Path, required=True)
    parser.add_argument('--media', type=Path, required=True)
    parser.add_argument('--timeout', type=float, default=600)
    args = parser.parse_args()
    base = args.base_url.rstrip('/')

    deadline = time.time() + args.timeout
    while True:
        try:
            if request(base, 'GET', '/api/server/ping', timeout=5)[1].get('res') == 'pong':
                break
        except Exception:  # noqa: BLE001 the server is still starting
            pass
        if time.time() > deadline:
            raise SystemExit('the server did not answer /api/server/ping')
        time.sleep(3)
    _, version = request(base, 'GET', '/api/server/version')
    print(f'server version {version}', flush=True)

    admin_password, partner_password = password(), password()
    mask(admin_password)
    mask(partner_password)
    values = {
        'IMMUCH_COMPAT_URL_WSL': base,
        'IMMUCH_COMPAT_EMAIL': ADMIN,
        'IMMUCH_COMPAT_PASSWORD': admin_password,
        'PROBE_PARTNER_EMAIL': PARTNER,
        'PROBE_PARTNER_PASSWORD': partner_password,
    }
    fd = os.open(args.env_file, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, 'w') as handle:
        handle.write(''.join(f'{k}={v}\n' for k, v in values.items()))

    request(base, 'POST', '/api/auth/admin-sign-up', body={'email': ADMIN, 'password': admin_password, 'name': 'Probe Admin'})
    _, login = request(base, 'POST', '/api/auth/login', body={'email': ADMIN, 'password': admin_password})
    token = login['accessToken']
    mask(token)
    _, me = request(base, 'GET', '/api/users/me', token)
    _, partner = request(base, 'POST', '/api/admin/users', token, body={
        'email': PARTNER, 'password': partner_password, 'name': 'Probe Partner', 'shouldChangePassword': False})
    _, login2 = request(base, 'POST', '/api/auth/login', body={'email': PARTNER, 'password': partner_password})
    token2 = login2['accessToken']
    mask(token2)
    # Partners both ways: the partner shares with the admin (the one getPartners(sharedWith) finds), and back
    request(base, 'POST', '/api/partners', token2, body={'sharedWithId': me['id']})
    request(base, 'POST', '/api/partners', token, body={'sharedWithId': partner['id']})

    files = sorted(p for p in args.media.iterdir() if p.is_file())
    ids = {}
    partner_ids = {}
    for path in files:
        if path.name == PARTNER_FILE:
            partner_ids[path.name] = upload(base, token2, path, 'probe-partner')
        else:
            ids[path.name] = upload(base, token, path, 'probe')
    wait_assets(base, token, ids, args.timeout)
    wait_assets(base, token2, partner_ids, args.timeout)

    _, album = request(base, 'POST', '/api/albums', token, body={
        'albumName': ALBUM_NAME, 'assetIds': [ids[n] for n in ALBUM_FILES if n in ids]})
    request(base, 'PUT', f'/api/albums/{album["id"]}/users', token, body={
        'albumUsers': [{'userId': partner['id'], 'role': 'editor'}]})
    request(base, 'POST', '/api/shared-links', token, body={
        'type': 'ALBUM', 'albumId': album['id'], 'allowDownload': True, 'allowUpload': False, 'showMetadata': True})
    request(base, 'POST', '/api/people', token, body={'name': 'Probe Person'})
    _, tags = request(base, 'PUT', '/api/tags', token, body={'tags': ['probe']})
    request(base, 'PUT', f'/api/tags/{tags[0]["id"]}/assets', token, body={'ids': [ids['flat_the_sky_is_on_fire.jpg']]})
    request(base, 'POST', '/api/memories', token, body={
        'type': 'on_this_day', 'data': {'year': 2024}, 'memoryAt': time.strftime('%Y-%m-%dT00:00:00.000Z', time.gmtime()),
        'assetIds': [ids['flat_the_sky_is_on_fire.jpg']]})
    request(base, 'POST', '/api/activities', token, body={'albumId': album['id'], 'type': 'comment', 'comment': 'probe'})

    summary = {'version': version, 'album': album['id'], 'assets': sorted(ids), 'partnerAssets': sorted(partner_ids)}
    print(json.dumps(summary, indent=2), flush=True)
    return 0


if __name__ == '__main__':
    sys.exit(main())
