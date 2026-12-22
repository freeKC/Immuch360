"""E3 probe of 22 Dec 2026 (temporary branch probe-insv-remote-ios): one table of what each case of run.sh showed,
read from OUT_DIR: the time to the first frame (vc: the first tick where the stitch compositor has given a frame; flat:
the AVPlayerLayer ready for display), the item's status and error, the player's own lines (RawStitch failures,
switches, "Cannot play the 360° video", the error label, the buffering pill), the requests the server saw (number,
bytes, where in the file) and the screenshots (white share as check.py counts it, mean and spread of the luma).
Writes summary.md and adds it to the step summary. Needs Pillow.

Usage: summarize.py OUT_DIR MEDIA_DIR
"""

import os
import re
import statistics
import sys

from PIL import Image

OUT, MEDIA = sys.argv[1], sys.argv[2]


def read(path):
    if not os.path.exists(path):
        return []
    with open(path, errors='replace') as source:
        return source.read().splitlines()


def ticks(lines):
    out = []
    for line in lines:
        m = re.match(r'HARNESS t=([\d.]+) (.*)', line)
        if m:
            out.append((float(m.group(1)), m.group(2)))
    return out


def shot_stats(path):
    image = Image.open(path).convert('RGB')
    w, h = image.size
    band = image.crop((0, int(h * 0.12), w, int(h * 0.88))).resize((w // 8, int(h * 0.76) // 8))
    pixels = list(band.getdata())
    white = sum(1 for r, g, b in pixels if r > 235 and g > 235 and b > 235) / len(pixels)
    luma = [0.299 * r + 0.587 * g + 0.114 * b for r, g, b in pixels]
    return white, statistics.mean(luma), statistics.pstdev(luma)


def server_sections():
    sections = {}
    current = None
    for line in read(os.path.join(OUT, 'server.log')):
        m = re.match(r'== (\S+) (\d\d:\d\d:\d\d)$', line)
        if m:
            current = m.group(1)
            sections[current] = []
            continue
        if line.startswith('== ') and 'terminated' in line:
            current = None
            continue
        if current:
            sections[current].append(line)
    return sections


def describe_requests(lines):
    starts = [l for l in lines if ' start ' in l]
    ends = [l for l in lines if ' end ' in l]
    sent = sum(int(m.group(1)) for l in ends if (m := re.search(r'sent (\d+) of', l)))
    closed = sum(1 for l in ends if 'closed by the client' in l)
    held = sum(1 for l in lines if ' held ' in l)
    places = []
    for l in starts[:40]:
        m = re.search(r'size (\d+) bytes (\d+)-(\d+) \((\d+)\)', l)
        if m:
            size, a, b, n = map(int, m.groups())
            places.append(f'{100 * a / size:.1f}%+{n / 1e6:.2f}MB' if n >= 1e5 else f'{100 * a / size:.1f}%+{n}B')
        elif ' HEAD ' in l:
            places.append('HEAD')
        elif '-> 401' in l or '-> 404' in l:
            places.append(re.search(r'-> (\d+)', l).group(1))
    return (f'{len(starts)} requests, {sent / 1e6:.1f} MB sent, {closed} closed early by the player'
            + (f', {held} held' if held else '') + '; first ranges: ' + ' '.join(places))


def main():
    cases = []
    for line in read(os.path.join(OUT, 'cases.txt')):
        m = re.match(r'== (\S+): (.*)', line)
        if m:
            cases.append((m.group(1), m.group(2)))
    sections = server_sections()
    rows = ['| Case | First frame | Player | Lines of the player | Requests | Screens (white %, mean, spread) |',
            '| --- | --- | --- | --- | --- | --- |']
    details = []
    for name, args in cases:
        lines = read(os.path.join(OUT, f'{name}.out'))
        timed = ticks(lines)
        flat = '-mode flat' in args
        opened = next((t for t, x in timed if x.startswith('player presented') or x.startswith('flat player playing')), None)
        first = None
        if flat:
            first = next((t for t, x in timed if 'layer readyForDisplay true' in x), None)
        else:
            for t, x in timed:
                m = re.search(r'compositor frames (\d+)', x)
                if m and int(m.group(1)) > 0:
                    first = t
                    break
        first_text = 'never' if first is None else f'{first - (opened or 0):.1f} s'
        ready = next((t for t, x in timed if 'item readyToPlay' in x or 'item status readyToPlay' in x), None)
        last = timed[-1][1] if timed else 'no tick'
        state = []
        m = re.search(r'player (\w+) rate ([\d.]+)( waiting for \S+)?', last)
        if m:
            state.append(f'{m.group(1)}{m.group(3) or ""}')
        m = re.search(r'item (\w+)', last)
        if m:
            state.append(f'item {m.group(1)}')
        m = re.search(r'time ([\d.-]+)', last)
        if m:
            state.append(f'time {m.group(1)}')
        m = re.search(r'loaded (\[[^\]]*\])', last)
        if m:
            state.append(f'loaded {m.group(1)}')
        m = re.search(r'access bytes (\d+) stalls (\d+)', last)
        if m:
            state.append(f'{int(m.group(1)) / 1e6:.0f} MB, {m.group(2)} stalls')
        if ready is not None:
            state.append(f'ready at {ready - (opened or 0):.1f} s')
        errors = sorted({e for _, x in timed for e in re.findall(r"itemError domain \S+ code -?\d+ '[^']*'", x)})
        own = [l for l in lines if re.match(r'(RawStitch: .*(failed|switching|direct|composition|tier|may not)|Cannot play|The 360° player|flat: (AVPlayer|item status|failedToPlay|playbackStalled))', l)]
        stamped = []
        for l in own:
            stamped.append(l[:160])
        pills = []
        for t, x in timed:
            m = re.search(r"pill '([^']*)'", x)
            if m and (not pills or pills[-1][1] != m.group(1)):
                pills.append((t - (opened or 0), m.group(1)))
        shown = next((t for t, x in timed if 'errorLabel shown' in x), None)
        own_text = '; '.join(dict.fromkeys(stamped))[:600] or 'none'
        if shown is not None:
            own_text += f'; error label shown at {shown - (opened or 0):.0f} s'
        if pills:
            own_text += f'; pill from {pills[0][0]:.0f} s ({pills[0][1]}) to {pills[-1][0]:.0f} s ({pills[-1][1]})'
        if errors:
            own_text += '; ' + ', '.join(errors)
        shots = []
        for file in sorted(f for f in os.listdir(OUT) if f.startswith(name + '-') and f.endswith('.png')):
            at = re.search(r'-(\d+)s\.png$', file)
            white, mean, spread = shot_stats(os.path.join(OUT, file))
            shots.append(f'{int(at.group(1))}s {white:.0%} {mean:.0f} {spread:.0f}')
        rows.append(f'| {name} | {first_text} | {", ".join(state)} | {own_text} | '
                    f'{describe_requests(sections.get(name, []))} | {"; ".join(shots)} |')
        details.append(f'### {name}\n\n{args}\n\nlast tick: {last[:900]}\n')
    text = '\n'.join(rows) + '\n\n' + '\n'.join(details)
    with open(os.path.join(OUT, 'summary.md'), 'w') as out:
        out.write(text)
    print(text)
    summary = os.environ.get('GITHUB_STEP_SUMMARY')
    if summary:
        with open(summary, 'a') as out:
            out.write(f'## {os.environ.get("LEG", "")}\n\n' + '\n'.join(rows) + '\n')


main()
