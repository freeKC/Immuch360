"""E3 probe of 22 Dec 2026 (temporary branch probe-insv-remote-ios): shapes a synthetic MP4 like an Insta360 .insv.

  trailer.py append FILE SECONDS raw|inst
      Appends an indexed Insta360 trailer (layout of docs/insta360.md of raw360-formats: records, a directory record of
      10 byte entries, the 72 byte tail with the trailer size, version 3 and the ASCII magic) after the last box. Its
      size follows a real X4 file of 10 s (13.1 MB): fixed records of 9.5 MB (id 22 8.3 MB, preview 1.2 MB) and
      0.24 MB per second (IMU 166 KB/s, exposure and white balance 76 KB/s). Payloads are random bytes. "raw": the bytes
      right after the moov, as an X4 writes them; "inst": inside a top level box of type inst, as an X5 writes them.
  trailer.py zero-hvcc FILE
      Zeroes the profile space, tier, profile, compatibility flags, constraint flags and level bytes of every hvcC
      box of the moov, as an X4 writes its hvcC (the SPS inside is left as it is).
  trailer.py layout FILE
      Prints the top level boxes, the video sample entries and the chunk counts.
"""

import os
import struct
import sys

MAGIC = b'8db42d694ccc418790edff439fe026bf'


def top_boxes(path):
    size = os.path.getsize(path)
    boxes = []
    with open(path, 'rb') as f:
        pos = 0
        while pos + 8 <= size:
            f.seek(pos)
            head = f.read(16)
            box_size, kind = struct.unpack('>I4s', head[:8])
            header = 8
            if box_size == 1:
                box_size = struct.unpack('>Q', head[8:16])[0]
                header = 16
            elif box_size == 0:
                box_size = size - pos
            if box_size < 8:
                break
            boxes.append((kind.decode('latin1'), pos, box_size, header))
            pos += box_size
    return boxes, size


def append(path, seconds, style):
    seconds = float(seconds)
    records = [
        (22, 0, 8_306_836),
        (12, 0, int(3_981 * seconds)),
        (11, 0, int(64_036 * seconds)),
        (10, 0, 35),
        (9, 0, int(11_914 * seconds)),
        (4, 0, int(3_981 * seconds)),
        (3, 0, int(165_760 * seconds)),
        (2, 0, 1_228_840),
        (1, 1, 1_896),
    ]
    payload = bytearray()
    directory = bytearray()
    for record_id, record_format, length in records:
        offset = len(payload)
        payload += os.urandom(length)
        payload += struct.pack('<BBI', record_format, record_id, length)
        directory += struct.pack('<BBII', record_id, record_format, length, offset)
        # records padded to 4 KiB, as seen on an X4 file
        payload += bytes((-len(payload)) % 4096)
    directory += bytes(10 * 4)
    payload += directory + struct.pack('<BBI', 0, 0, len(directory))
    total = len(payload) + 72
    tail = bytes(32) + struct.pack('<II', total, 3) + MAGIC
    with open(path, 'ab') as out:
        if style == 'inst':
            out.write(struct.pack('>I4s', total + 8, b'inst'))
        out.write(payload + tail)
    print(f'{path}: {style} trailer of {total} bytes for {seconds:.0f} s appended')


def zero_hvcc(path):
    boxes, _ = top_boxes(path)
    moov = next(b for b in boxes if b[0] == 'moov')
    with open(path, 'r+b') as f:
        f.seek(moov[1])
        data = f.read(moov[2])
        count = 0
        at = data.find(b'hvcC')
        while at >= 0:
            # hvcC payload: version (1), then profile space/tier/profile (1), compatibility (4), constraints (6), level (1)
            f.seek(moov[1] + at + 4 + 1)
            f.write(bytes(12))
            count += 1
            at = data.find(b'hvcC', at + 4)
    print(f'{path}: {count} hvcC box(es) zeroed as an X4 writes them')


def layout(path):
    boxes, size = top_boxes(path)
    print(f'{os.path.basename(path)}: {size} bytes; top level ' +
          ', '.join(f'{kind}@{pos}+{box_size}{" (64 bit size)" if header == 16 else ""}' for kind, pos, box_size, header in boxes))
    moov = next((b for b in boxes if b[0] == 'moov'), None)
    end = max(pos + box_size for _, pos, box_size, _ in boxes)
    if end != size:
        print(f'  {size - end} bytes after the last box that fits ({"trailer" if size > end else "a box runs past the end"})')
    if moov:
        with open(path, 'rb') as f:
            f.seek(moov[1])
            data = f.read(moov[2])
        for name in (b'stco', b'co64'):
            at = data.find(name)
            while at >= 0:
                entries = struct.unpack('>I', data[at + 8:at + 12])[0]
                print(f'  {name.decode()} {entries} chunks')
                at = data.find(name, at + 4)
        for name in (b'hvc1', b'avc1', b'mp4a'):
            print(f'  {name.decode()} sample entries: {data.count(name)}')


if __name__ == '__main__':
    command = sys.argv[1]
    if command == 'append':
        append(sys.argv[2], sys.argv[3], sys.argv[4])
    elif command == 'zero-hvcc':
        zero_hvcc(sys.argv[2])
    elif command == 'layout':
        for file in sys.argv[2:]:
            layout(file)
