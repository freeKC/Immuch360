#!/usr/bin/env python3
"""The raw 360 files stitched by the player route on macOS against the same on Linux (desktop parity lot S2).

integration_test/desktop_raw_stitch_test.dart runs in the macOS job (renderer C's stitches ported to Metal,
media_kit_360 patch 22) and in the Linux job (renderer C itself, on Mesa's llvmpipe) of the desktop workflow, with the
same clips, the same views and the same output (the page laid out in 800 x 450). Each writes record.json: for each
clip and view, the five pixels of the plugin's probe. This script compares them, pixel for pixel. The two systems
decode the same y4m in software and stitch the same frame with the same steps, so they must agree but for the rounding
of their converters to RGB and of two GPUs: a mean difference of at most 3 of 255 over every channel of every probe
pixel, and no channel more than 16 apart. A wrong lens, face, axis or stream moves a probe pixel by tens. A clip that one
system drew from another frame than the other (one lens where a libmpv cannot stack two streams, as the macOS
libmpv-macos-20261113-2, which had no hstack filter; the app takes libmpv-macos-20261206-4 since lot M2, which has
it) is not compared, and is listed with both frames.

  raw_stitch_compare.py MACOS_RECORD LINUX_RECORD [--summary FILE]

Exit 1 when a check failed (a record missing, a clip not drawn on both, fewer than 5 views compared, a threshold
passed).
"""

import argparse
import json
import pathlib
import sys

MEAN_AT_MOST = 3.0
CHANNEL_AT_MOST = 16
VIEWS_AT_LEAST = 5


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument('macos')
    parser.add_argument('linux')
    parser.add_argument('--summary')
    args = parser.parse_args()
    records = {}
    for name, path in (('macOS', args.macos), ('Linux', args.linux)):
        file = pathlib.Path(path)
        if not file.exists():
            print(f'FAILED: no record of {name} at {path}')
            return 1
        records[name] = json.loads(file.read_text(encoding='utf-8'))
    mac, linux = records['macOS'], records['Linux']
    rows = []
    problems = []
    skipped = []
    total = 0
    count = 0
    worst = 0
    views = 0
    for name, record in records.items():
        if record.get('failures'):
            problems.append(f'{name} failed its own checks: {record["failures"]}')
    clips = [key for key, value in mac.items() if isinstance(value, dict) and 'views' in value]
    if not clips:
        problems.append('no clip in the record of macOS')
    for clip in clips:
        mac_views = mac[clip].get('views') or {}
        linux_views = (linux.get(clip) or {}).get('views') or {}
        if not linux_views:
            problems.append(f'{clip}: not drawn on Linux')
            continue
        for view, mac_view in mac_views.items():
            if not isinstance(mac_view, dict):
                continue
            linux_view = linux_views.get(view)
            if not isinstance(linux_view, dict):
                problems.append(f'{clip} {view}: not drawn on Linux')
                continue
            if mac_view['output'] != linux_view['output']:
                problems.append(f'{clip} {view}: outputs {mac_view["output"]} and {linux_view["output"]} differ')
                continue
            if mac_view.get('frame') != linux_view.get('frame'):
                skipped.append(f'{clip} {view}: macOS drew a frame of {mac_view.get("frame")}, Linux of '
                               f'{linux_view.get("frame")} (one lens on macOS: {mac[clip].get("oneLens", "-")})')
                continue
            differences = [abs(a - b) for mac_pixel, linux_pixel in zip(mac_view['probe'], linux_view['probe'])
                           for a, b in zip(mac_pixel, linux_pixel)]
            if len(differences) != 15:
                problems.append(f'{clip} {view}: {len(differences)} channels compared, not 15')
                continue
            views += 1
            total += sum(differences)
            count += len(differences)
            largest = max(differences)
            worst = max(worst, largest)
            rows.append((clip, view, mac_view['output'], sum(differences) / len(differences), largest,
                         mac_view['probe'], linux_view['probe']))
            if largest > CHANNEL_AT_MOST:
                problems.append(f'{clip} {view}: a channel {largest} apart (macOS {mac_view["probe"]}, '
                                f'Linux {linux_view["probe"]})')
    mean = total / count if count else float('inf')
    if views < VIEWS_AT_LEAST:
        problems.append(f'{views} views compared, fewer than {VIEWS_AT_LEAST}')
    if mean > MEAN_AT_MOST:
        problems.append(f'mean difference {mean:.2f}, above {MEAN_AT_MOST}')
    lines = [
        '### Raw 360° files stitched: macOS against Linux',
        '',
        f'macOS: {mac[clips[0]].get("glRenderer") if clips else "-"}; Linux: '
        f'{(linux.get(clips[0]) or {}).get("glRenderer") if clips else "-"}',
        '',
        '| Clip | View | Output | Mean difference | Largest | macOS probe | Linux probe |',
        '|---|---|---|---|---|---|---|',
    ]
    for clip, view, output, view_mean, largest, mac_probe, linux_probe in rows:
        lines.append(f'| {clip} | {view} | {output[0]} x {output[1]} | {view_mean:.2f} | {largest} | {mac_probe} | '
                     f'{linux_probe} |')
    verdict = 'FAILED' if problems else 'passed'
    lines += ['', f'{verdict}: {views} views, mean difference {mean:.2f} of 255 (at most {MEAN_AT_MOST}), largest '
              f'{worst} (at most {CHANNEL_AT_MOST})']
    lines += [f'- {problem}' for problem in problems]
    if skipped:
        lines += ['', 'Not compared (drawn from another frame on each system):']
        lines += [f'- {view}' for view in skipped]
    stacks = {name: (record.get('libmpvStacks') or {}).get('stacks') for name, record in records.items()}
    lines += ['', f'The libmpv stacks two streams (lavfi-complex, hstack): {stacks}']
    text = '\n'.join(lines) + '\n'
    print(text)
    if args.summary:
        with open(args.summary, 'a', encoding='utf-8') as summary:
            summary.write(text)
    return 1 if problems else 0


if __name__ == '__main__':
    sys.exit(main())
