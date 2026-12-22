"""The server of the 360° player tests in the iOS simulator (issue 28): serves the files of a folder the way an Immich
server serves an original (GET /api/assets/<id>/original, express res.sendFile): byte ranges, Content-Type video/mp4 for
.insv (mime-types.ts), Content-Disposition inline with the file name, Cache-Control private, ETag and Last-Modified.
Without the session cookie (immich_access_token) it answers 401, as the server does. Every request is logged with its
Range and whether the cookie came. Four test modes:
  octet-NAME           the file NAME given as application/octet-stream, an original AVFoundation cannot open
  stall-NAME           the file NAME, its headers at once, then one byte every two seconds: a load that never ends
  late-NAME            the file NAME, its boxes at once but the media of its mdat box held until LATE_MEDIA_S seconds
                       after the first request for it: the item is built and given to the player, which then waits
                       for its first frame (a server or a network slow to send the media). A read that starts in the
                       mdat box and goes past its end is the read of the moov box after it (AVFoundation reads the end
                       of the file in blocks of 64 KiB): it is not held
  /control/hold/N      (no cookie needed) every /api request that comes in the next N seconds waits until they end
The link (lot IOS-INSV-STALL, from the probe of 22 Dec 2026): conditions before a double dash, joined by "_", as in
r1.6_q--two640.insv:
  r<N>      one link of N Mbit/s shared by every connection of that name (a token bucket over chunks of 16 KiB): a
            Wi-Fi or an upload link slower than the file
  dead<N>   N seconds after the first request of that name the source dies: the bodies being sent stop for good and
            new requests get no answer at all (a server or a link gone)
Any other part only names the link. Twice a second the bytes sent so far on each named link are logged ("meter"), so
that what the player really drew from the link can be read against its rate.

Usage: serve.py FOLDER PORT TOKEN LOG
"""

import email.utils
import os
import re
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import quote, unquote, urlparse

FOLDER, PORT, TOKEN, LOG = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4]
lock = threading.Lock()
# /control/hold: the /api requests wait until this time
hold_until = 0.0
# late-NAME: the media of NAME is held until this long after its first request; AVFoundation gives a held read up
# after about 18 s
LATE_MEDIA_S = 12.0
late_release = {}


def media_payload(path):
    """Where the media of the MP4 file at [path] lies: (start, end) of the payload of its first mdat box, None when
    the top level boxes hold none"""
    size = os.path.getsize(path)
    pos = 0
    with open(path, 'rb') as source:
        while pos + 8 <= size:
            source.seek(pos)
            header = source.read(16)
            box_size = int.from_bytes(header[0:4], 'big')
            header_size = 8
            if box_size == 1:
                box_size = int.from_bytes(header[8:16], 'big')
                header_size = 16
            elif box_size == 0:
                box_size = size - pos
            if header[4:8] == b'mdat':
                return pos + header_size, pos + box_size
            if box_size < header_size:
                return None
            pos += box_size
    return None


T0 = time.time()


def log(line):
    with lock, open(LOG, 'a') as out:
        out.write(f'{time.time() - T0:9.3f} {line}\n')


class Budget:
    """One link of [mbit] Mbit/s shared by every connection that uses it"""

    def __init__(self, mbit):
        self.rate = mbit * 1_000_000 / 8
        self.next_free = time.time()
        self.lock = threading.Lock()

    def take(self, size):
        with self.lock:
            now = time.time()
            start = max(now, self.next_free)
            self.next_free = start + size / self.rate
            wait = start - now
        if wait > 0:
            time.sleep(wait)


budgets = {}
# The bytes sent on each named link, and when the first request of a name came (dead<N>)
sent_on = {}
first_request = {}


def parse_conditions(name):
    """NAME or CONDITIONS--NAME: the file name and a dict of the conditions (key: the whole conditions part)"""
    if '--' not in name:
        return name, {}
    head, name = name.split('--', 1)
    conditions = {'key': head}
    for part in head.split('_'):
        m = re.fullmatch(r'(r|dead)(\d+(?:\.\d+)?)', part)
        if m:
            conditions[m.group(1)] = float(m.group(2))
    return name, conditions


def is_dead(conditions):
    after = conditions.get('dead')
    if after is None:
        return False
    with lock:
        since = first_request.get(conditions['key'])
    return since is not None and time.time() - since >= after


def meter():
    last = {}
    while True:
        time.sleep(0.5)
        with lock:
            now = dict(sent_on)
        for key, total in now.items():
            if last.get(key) != total:
                log(f'meter {key} sent {total}')
        last = now


threading.Thread(target=meter, daemon=True).start()


class Handler(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'

    def log_message(self, *args):
        pass

    def handle_one(self, body):
        global hold_until
        path = unquote(urlparse(self.path).path)
        control = re.fullmatch(r'/control/hold/(\d+(?:\.\d+)?)', path)
        if control:
            with lock:
                hold_until = time.time() + float(control.group(1))
            log(f'{self.command} {path}: the /api requests of the next {control.group(1)} s wait')
            self.send_response(200)
            self.send_header('Content-Length', '0')
            self.end_headers()
            return
        waited = 0.0
        while time.time() < hold_until:
            time.sleep(0.2)
            waited += 0.2
        if waited:
            log(f'{self.command} {path} held {waited:.1f} s')
        match = re.fullmatch(r'/api/assets/([^/]+)/original', path)
        cookie = self.headers.get('Cookie', '')
        authorised = f'immich_access_token={TOKEN}' in cookie
        rng = self.headers.get('Range')
        name = match.group(1) if match else None
        # octet-NAME: the file NAME given as application/octet-stream, an original AVFoundation cannot open
        content_type = 'video/mp4'
        stall = False
        late = False
        if name and name.startswith('octet-'):
            name = name[len('octet-'):]
            content_type = 'application/octet-stream'
        elif name and name.startswith('stall-'):
            name = name[len('stall-'):]
            stall = True
        elif name and name.startswith('late-'):
            name = name[len('late-'):]
            late = True
        conditions = {}
        if name:
            name, conditions = parse_conditions(name)
        if conditions.get('key'):
            with lock:
                first_request.setdefault(conditions['key'], time.time())
                sent_on.setdefault(conditions['key'], 0)
        if is_dead(conditions):
            # No answer at all: the client gives up when it wants to
            log(f'{self.command} {path} range={rng}: no answer, the source is dead')
            time.sleep(3600)
            return
        file = os.path.join(FOLDER, name) if name else None
        if not authorised:
            status = 401
        elif not file or not os.path.isfile(file):
            status = 404
        else:
            status = 200
        size = os.path.getsize(file) if status == 200 else 0
        start, end = 0, size - 1
        if status == 200 and rng:
            m = re.fullmatch(r'bytes=(\d*)-(\d*)', rng.strip())
            if m and (m.group(1) or m.group(2)):
                if m.group(1):
                    start = int(m.group(1))
                    end = int(m.group(2)) if m.group(2) else size - 1
                else:
                    start = max(0, size - int(m.group(2)))
                end = min(end, size - 1)
                status = 206 if start <= end else 416
        log(f'{self.command} {path} range={rng} cookie={"yes" if authorised else "no:" + cookie[:40]} '
            f'ua={self.headers.get("User-Agent", "")[:60]} -> {status} {content_type}'
            + (f' bytes {start}-{end}' if status in (200, 206) else ''))
        if status in (401, 404, 416):
            self.send_response(status)
            if status == 416:
                self.send_header('Content-Range', f'bytes */{size}')
            self.send_header('Content-Length', '0')
            self.end_headers()
            return
        stat = os.stat(file)
        self.send_response(status)
        self.send_header('Content-Type', content_type)
        self.send_header('Accept-Ranges', 'bytes')
        self.send_header('Cache-Control', 'private, max-age=86400, no-transform, stale-while-revalidate=2592000, '
                         'stale-if-error=2592000')
        self.send_header('Content-Disposition', f"inline; filename*=UTF-8''{quote(name)}")
        self.send_header('ETag', f'W/"{stat.st_size:x}-{int(stat.st_mtime * 1000):x}"')
        self.send_header('Last-Modified', email.utils.formatdate(stat.st_mtime, usegmt=True))
        if status == 206:
            self.send_header('Content-Range', f'bytes {start}-{end}/{size}')
        length = end - start + 1
        self.send_header('Content-Length', str(length))
        self.end_headers()
        if not body:
            return
        # late-NAME: the boxes go at once, the media waits for its release time
        payload = media_payload(file) if late else None
        if payload and start >= payload[0] and end >= payload[1]:
            # The end of the media and the moov box after it
            payload = None
        release = 0.0
        if payload:
            with lock:
                release = late_release.setdefault(name, time.time() + LATE_MEDIA_S)
        budget = None
        if conditions.get('r'):
            with lock:
                budget = budgets.setdefault(conditions['key'], Budget(conditions['r']))
        left = length
        pos = start
        held = False
        try:
            with open(file, 'rb') as source:
                source.seek(start)
                while left > 0:
                    if stall:
                        self.wfile.write(source.read(1))
                        self.wfile.flush()
                        left -= 1
                        time.sleep(2)
                        continue
                    if is_dead(conditions):
                        log(f'  {name}: the source died after {length - left} of {length} bytes of this answer')
                        self.wfile.flush()
                        time.sleep(3600)
                        break
                    size = min(16 << 10 if budget else 1 << 20, left)
                    if payload and time.time() < release:
                        if payload[0] <= pos < payload[1]:
                            if not held:
                                held = True
                                log(f'  media of {name} held at byte {pos} for {release - time.time():.1f} s')
                            self.wfile.flush()
                            time.sleep(max(0.0, release - time.time()))
                            continue
                        if pos < payload[0]:
                            size = min(size, payload[0] - pos)
                    chunk = source.read(size)
                    if not chunk:
                        break
                    if budget:
                        budget.take(len(chunk))
                    self.wfile.write(chunk)
                    left -= len(chunk)
                    pos += len(chunk)
                    if conditions.get('key'):
                        with lock:
                            sent_on[conditions['key']] += len(chunk)
        except (BrokenPipeError, ConnectionResetError):
            log(f'  closed by the client after {length - left} of {length} bytes' + (' (stalled)' if stall else ''))

    def do_GET(self):
        self.handle_one(True)

    def do_HEAD(self):
        self.handle_one(False)


class Server(ThreadingHTTPServer):
    daemon_threads = True
    request_queue_size = 64


Server(('127.0.0.1', PORT), Handler).serve_forever()
