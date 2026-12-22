"""E3 probe of 22 Dec 2026 (temporary branch probe-insv-remote-ios): an original served the way an Immich server
serves it, for the iOS simulator. GET or HEAD /api/assets/<name>/original (and /api/assets/<name>/video/playback, the
same file: the server answers the original there when it made no copy, asset-media.service.ts playbackVideo) like
Express res.sendFile: byte ranges (one range, 206, Content-Range), Accept-Ranges, Content-Length, Content-Type
video/mp4 for .insv and .mp4 (mime-types.ts), Content-Disposition inline for the original, Cache-Control private,
ETag, Last-Modified. Without the session cookie immich_access_token it answers 401.

<name> is a file of FOLDER, with optional conditions before a double dash, joined by "_":
  r<N>      the link: every byte of every connection of that name goes through one shared budget of N Mbit/s (one
            Wi-Fi or one upload link shared by all the requests the player makes)
  tail<N>   the server is slow at the end of the file: a request whose range starts in the last MiB of the media data
            or after it (the moov of a camera file, and its trailer) waits N seconds before its headers (a disk that
            wakes up, a proxy that fetches the range)
  octet     Content-Type application/octet-stream
Any other part only names the link: one budget per distinct set of conditions (r20_d1 and r20_d3 are two links).
Example: r20_tail30--big8k.insv

Every request is logged when it starts and when it ends: method, path, range, status, bytes asked, bytes sent, time
from the request to the headers and to the end, and whether the client closed the connection early.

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
T0 = time.time()
counter = [0]


class Budget:
    """One link of `mbit` Mbit/s shared by every connection that uses it"""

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


def budget_of(key, mbit):
    with lock:
        if key not in budgets:
            budgets[key] = Budget(mbit)
        return budgets[key]


mdat_ends = {}


def mdat_end(path):
    """Where the top level mdat box of [path] ends (0 when there is none)"""
    if path in mdat_ends:
        return mdat_ends[path]
    size = os.path.getsize(path)
    end = 0
    with open(path, 'rb') as f:
        pos = 0
        while pos + 8 <= size:
            f.seek(pos)
            head = f.read(16)
            box_size = int.from_bytes(head[:4], 'big')
            kind = head[4:8]
            if box_size == 1:
                box_size = int.from_bytes(head[8:16], 'big')
            elif box_size == 0:
                box_size = size - pos
            if box_size < 8:
                break
            if kind == b'mdat':
                end = pos + box_size
                break
            pos += box_size
    mdat_ends[path] = end
    return end


def log(line):
    with lock, open(LOG, 'a') as out:
        out.write(f'{time.time() - T0:9.3f} {line}\n')


def parse_name(name):
    conditions = {}
    if '--' in name:
        head, name = name.split('--', 1)
        conditions['key'] = head
        for part in head.split('_'):
            m = re.fullmatch(r'(r|tail)(\d+(?:\.\d+)?)', part)
            if m:
                conditions[m.group(1)] = float(m.group(2))
            elif part == 'octet':
                conditions['octet'] = True
    return name, conditions


class Handler(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'

    def log_message(self, *args):
        pass

    def handle_one(self, body):
        started = time.time()
        with lock:
            counter[0] += 1
            number = counter[0]
        path = unquote(urlparse(self.path).path)
        match = re.fullmatch(r'/api/assets/([^/]+)/(original|video/playback)', path)
        cookie = self.headers.get('Cookie', '')
        authorised = f'immich_access_token={TOKEN}' in cookie
        rng = self.headers.get('Range')
        name, conditions = parse_name(match.group(1)) if match else (None, {})
        endpoint = match.group(2) if match else None
        content_type = 'application/octet-stream' if conditions.get('octet') else 'video/mp4'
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
        length = end - start + 1 if status in (200, 206) else 0
        ua = self.headers.get('User-Agent', '')[:50]
        log(f'#{number} start {self.command} {path} range={rng} cookie={"yes" if authorised else "no"} ua={ua} '
            f'-> {status} {content_type} size {size}' + (f' bytes {start}-{end} ({length})' if length else ''))
        tail = conditions.get('tail')
        # AVFoundation asks for the moov from a 64 KiB boundary a little before the end of the mdat: a range that starts
        # in the last MiB of the mdat or after it counts as the end of the file
        if tail and status == 206 and size and mdat_end(file) and start >= mdat_end(file) - (1 << 20):
            log(f'#{number} held {tail:.0f} s before its headers (a range at the end of the media data or after it)')
            time.sleep(tail)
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
        if endpoint == 'original':
            self.send_header('Content-Disposition', f"inline; filename*=UTF-8''{quote(name)}")
        self.send_header('ETag', f'W/"{stat.st_size:x}-{int(stat.st_mtime * 1000):x}"')
        self.send_header('Last-Modified', email.utils.formatdate(stat.st_mtime, usegmt=True))
        if status == 206:
            self.send_header('Content-Range', f'bytes {start}-{end}/{size}')
        self.send_header('Content-Length', str(length))
        self.end_headers()
        headers_at = time.time() - started
        if not body:
            log(f'#{number} end HEAD headers after {headers_at:.2f} s')
            return
        rate = conditions.get('r')
        budget = budget_of(conditions['key'], rate) if rate else None
        sent = 0
        closed = False
        chunk_size = 64 << 10 if budget else 1 << 20
        try:
            with open(file, 'rb') as source:
                source.seek(start)
                while sent < length:
                    chunk = source.read(min(chunk_size, length - sent))
                    if not chunk:
                        break
                    if budget:
                        budget.take(len(chunk))
                    self.wfile.write(chunk)
                    sent += len(chunk)
        except (BrokenPipeError, ConnectionResetError, TimeoutError):
            closed = True
        log(f'#{number} end sent {sent} of {length} bytes, headers after {headers_at:.2f} s, '
            f'end after {time.time() - started:.2f} s' + (', closed by the client' if closed else ''))

    def do_GET(self):
        self.handle_one(True)

    def do_HEAD(self):
        self.handle_one(False)


class Server(ThreadingHTTPServer):
    daemon_threads = True
    request_queue_size = 64


Server(('127.0.0.1', PORT), Handler).serve_forever()
