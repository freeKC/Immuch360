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


def log(line):
    with lock, open(LOG, 'a') as out:
        out.write(line + '\n')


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
                    size = min(1 << 20, left)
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
                    self.wfile.write(chunk)
                    left -= len(chunk)
                    pos += len(chunk)
        except (BrokenPipeError, ConnectionResetError):
            log(f'  closed by the client after {length - left} of {length} bytes' + (' (stalled)' if stall else ''))

    def do_GET(self):
        self.handle_one(True)

    def do_HEAD(self):
        self.handle_one(False)


ThreadingHTTPServer(('127.0.0.1', PORT), Handler).serve_forever()
