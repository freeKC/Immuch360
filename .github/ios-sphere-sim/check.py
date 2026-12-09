"""The assertions of the 360° player tests in the iOS simulator (issue 28), read from what the cases of run.sh left in
OUT_DIR (the app's standard output, its system log and the screenshots). Exit 1 when one fails. Needs Pillow.

  b-vc-x5small-http, d2-vc-x5small-file  the stitched X5 copy (1024 x 1024) in the app's player: within 6 s of the
                                          presentation the compositor has given frames, no "no stitched frame" failure
                                          at any time, and the screenshot 6 s after the launch is not over 95 % white
  a-vc-x5-http                           the full X5 file: the compositor has given frames during the case (the
                                          audit's remark: a sphere that is not white no longer proves a drawing); the
                                          white share at 10 s and the message are reported only (below the table): the
                                          simulator's software decoder falls behind on two 3840 x 3840 streams
  c-vc-equirect-http                     regression, an equirectangular video: not over 95 % white at 6 s
  r-vc-equirect-fallback                 an original that cannot open and its fallback stream: the player switched to
                                          the fallback, and the screenshot at 10 s is not over 95 % white
  s-vc-sbs-switch                        a stitched side by side copy draws, then its item fails while the server holds
                                          every new request for 15 s: the player moves to its transcoded stream once;
                                          meanwhile the sphere is not white (a snapshot of the scene one second after,
                                          the screenshots at 10 and 16 s), and the next source then draws
  h-vc-x5small-stall                     a load that never ends: the first build is given at least STITCH_BUILD_LIMIT
                                          seconds and no more than 15 s beyond, then the composition, then the error
                                          message in its box, and the last screenshot is not over 95 % white

White share: the pixels whose three channels are above 235, between 12 % and 88 % of the height (the top bar and the
play button left out).

Usage: check.py OUT_DIR
"""

import os
import re
import sys

from PIL import Image

OUT = sys.argv[1]
WHITE_LIMIT = 0.95
# SphericalVideoViewController.stitchBuildTimeout
STITCH_BUILD_LIMIT = 60
results = []
# Facts written under the table, not asserted
INFO = []


def white_share(path):
    image = Image.open(path).convert('RGB')
    width, height = image.size
    top, bottom = int(height * 0.12), int(height * 0.88)
    band = image.crop((0, top, width, bottom)).resize((width // 4, (bottom - top) // 4))
    pixels = list(band.getdata())
    white = sum(1 for r, g, b in pixels if r > 235 and g > 235 and b > 235)
    return white / len(pixels)


def harness_lines(case):
    path = os.path.join(OUT, f'{case}.out')
    if not os.path.exists(path):
        return None
    with open(path, errors='replace') as source:
        return source.read().splitlines()


def ticks(lines):
    """The timed lines of the harness: (t, text)"""
    out = []
    for line in lines:
        match = re.match(r'HARNESS t=([\d.]+) (.*)', line)
        if match:
            out.append((float(match.group(1)), match.group(2)))
    return out


def presented_at(timed):
    return next((t for t, text in timed if text.startswith('player presented')), None)


def frames_of(text):
    match = re.search(r'compositor frames (\d+)', text)
    return int(match.group(1)) if match else None


def attempts_of(text):
    """The number of sources the player has tried, from the stitchAttemptsTried part of a tick"""
    match = re.search(r'stitchAttemptsTried \[([^\]]*)\]', text)
    if not match:
        return None
    return len(re.findall(r'original\(|transcoded', match.group(1)))


def check(case, name, ok, detail):
    results.append((case, name, ok, detail))


def screenshot_check(case, at):
    path = os.path.join(OUT, f'{case}-{at:02d}s.png')
    if not os.path.exists(path):
        check(case, f'screenshot at {at} s not white', False, 'no screenshot')
        return
    share = white_share(path)
    check(case, f'screenshot at {at} s under {WHITE_LIMIT:.0%} white', share < WHITE_LIMIT, f'{share:.1%} white')


def cannot_play(lines):
    return [line for line in lines if line.startswith('Cannot play the 360° video')]


def stitched_case(case):
    lines = harness_lines(case)
    if lines is None:
        check(case, 'ran', False, 'no output')
        return
    timed = ticks(lines)
    presented = presented_at(timed)
    frames_within = 0
    frames_max = 0
    for t, text in timed:
        count = frames_of(text)
        if count is None:
            continue
        frames_max = max(frames_max, count)
        if presented is not None and t <= presented + 6:
            frames_within = max(frames_within, count)
    check(case, 'compositor frames > 0 within 6 s of the presentation', frames_within > 0,
          f'{frames_within} within 6 s, {frames_max} at most over the case')
    failures = [line for line in lines if re.search(r'RawStitch: .* failed: no stitched frame', line)]
    check(case, 'no "failed: no stitched frame"', not failures, '; '.join(failures[:3]) or 'none')
    cannot = cannot_play(lines)
    check(case, 'no "Cannot play the 360° video"', not cannot, '; '.join(cannot[:2]) or 'none')
    screenshot_check(case, 6)


def full_x5_case(case):
    """The audit's remark on round 1: since the sphere is black until the player has an item, a screenshot that is
    not white no longer proves that the stitched picture was drawn: the compositor must have given frames"""
    lines = harness_lines(case) or []
    counts = [count for _, text in ticks(lines) if (count := frames_of(text)) is not None]
    check(case, 'compositor frames > 0 during the case', max(counts, default=0) > 0,
          f'{max(counts, default=0)} at most over the case')
    # Reported, not asserted: after its first frames the simulator's software decoder falls behind on two 3840 x 3840
    # streams, the player moves to the composition, which may give no frame (the sphere of a player whose item gives
    # no frame is drawn white) until the watchdog shows the message, so the share at 10 s depends on that timing
    # (93.6 % on iOS 18.6 in run 48320337164, with the message in its box over a white sphere)
    path = os.path.join(OUT, f'{case}-10s.png')
    shown = [text for _, text in ticks(lines) if 'errorLabel shown' in text]
    INFO.append(f'{case}: screenshot at 10 s {white_share(path):.1%} white' if os.path.exists(path) else
                f'{case}: no screenshot at 10 s')
    INFO.append(f'{case}: ' + ('the error message shown during the case (the simulator\'s decoder)' if shown else
                               'no error message during the case'))


def switch_case(case):
    lines = harness_lines(case)
    if lines is None:
        check(case, 'ran', False, 'no output')
        return
    timed = ticks(lines)
    posted = next(((t, text) for t, text in timed if text.startswith('switch: failure posted')), None)
    if posted is None:
        check(case, 'the item failed once the stitched copy drew', False,
              next((text for _, text in timed if text.startswith('switch:')), 'no switch line'))
        return
    before = int(re.search(r'frames before it (\d+)', posted[1]).group(1))
    check(case, 'the stitched video drew before its item failed', before > 0, f'{before} compositor frames before')
    switched = [line for line in lines if line.startswith('RawStitch: switching to ')]
    check(case, 'the player moved to its next source once', len(switched) == 1, '; '.join(switched) or 'no switch line')
    gap = next((text for t, text in timed if text.startswith('switch gap:')), None)
    if gap is None:
        check(case, 'the sphere between the two sources is not white', False, 'no "switch gap" line')
    else:
        share = re.search(r'sphere snapshot white ([\d.]+)%', gap)
        item_none = 'item none' in gap
        white = float(share.group(1)) / 100 if share else None
        check(case, 'the sphere between the two sources is not white (snapshot of the scene)',
              item_none and white is not None and white < WHITE_LIMIT,
              gap[len('switch gap: '):] + ('' if item_none else ' (the next item was in already: no gap seen)'))
    screenshot_check(case, 10)
    screenshot_check(case, 16)
    after = [frames_of(text) or 0 for t, text in timed
             if t > posted[0] and 'preparingStitch false' in text and (attempts_of(text) or 0) >= 2]
    check(case, 'the next source draws after the switch', max(after, default=0) > 0,
          f'{max(after, default=0)} compositor frames at most after the switch')
    cannot = cannot_play(lines)
    check(case, 'no "Cannot play the 360° video"', not cannot, '; '.join(cannot[:2]) or 'none')


def stall_case(case):
    lines = harness_lines(case)
    if lines is None:
        check(case, 'ran', False, 'no output')
        return
    timed = ticks(lines)
    presented = presented_at(timed)
    last = timed[-1] if timed else (0.0, '')
    state = (f'at the last tick (t={last[0]:.0f} s): preparingStitch '
             f'{"true" if "preparingStitch true" in last[1] else "false"}, '
             f'spinner {"turning" if "spinner turning" in last[1] else "stopped"}, '
             f'{"error shown" if "errorLabel shown" in last[1] else "no error shown"}')
    moved = next((t for t, text in timed if (attempts_of(text) or 0) >= 2), None)
    if presented is None or moved is None:
        check(case, f'the first build stopped after its {STITCH_BUILD_LIMIT} s', False, 'never: ' + state)
    else:
        waited = moved - presented
        check(case, f'the first build stopped after its {STITCH_BUILD_LIMIT} s, not before',
              STITCH_BUILD_LIMIT - 1 <= waited <= STITCH_BUILD_LIMIT + 15,
              f'the next source tried {waited:.1f} s after the presentation')
    limit = [line for line in lines if re.search(r'RawStitch: .* failed: .*did not load within', line)]
    check(case, 'the failure says the video did not load in time', bool(limit), '; '.join(limit[:2]) or 'none')
    cannot = cannot_play(lines)
    shown = next((text for _, text in timed if 'errorLabel shown' in text), None)
    check(case, 'the error message shows at the end', bool(cannot) and shown is not None,
          (cannot[0] if cannot else 'no "Cannot play" line') + ('' if shown else '; ' + state))
    screenshot_check(case, 140)


def pixel_buffer_errors(case):
    path = os.path.join(OUT, f'{case}.syslog')
    if not os.path.exists(path):
        return 'no syslog'
    with open(path, errors='replace') as source:
        return str(sum(1 for line in source if 'Could not get pixel buffer' in line))


def main():
    cases = sorted({name[:-4] for name in os.listdir(OUT) if name.endswith('.out')})
    for case in ('b-vc-x5small-http', 'd2-vc-x5small-file'):
        if case in cases:
            stitched_case(case)
    if 'a-vc-x5-http' in cases:
        full_x5_case('a-vc-x5-http')
    if 'c-vc-equirect-http' in cases:
        screenshot_check('c-vc-equirect-http', 6)
    if 'r-vc-equirect-fallback' in cases:
        lines = harness_lines('r-vc-equirect-fallback') or []
        switched = [line for line in lines if 'switches to the transcoded stream' in line]
        check('r-vc-equirect-fallback', 'the player switched to the fallback stream', bool(switched),
              switched[0] if switched else 'no switch line')
        cannot = cannot_play(lines)
        check('r-vc-equirect-fallback', 'no "Cannot play the 360° video"', not cannot, '; '.join(cannot[:2]) or 'none')
        screenshot_check('r-vc-equirect-fallback', 10)
    if 's-vc-sbs-switch' in cases:
        switch_case('s-vc-sbs-switch')
    if 'h-vc-x5small-stall' in cases:
        stall_case('h-vc-x5small-stall')

    report = ['| Case | Check | Result | Detail |', '| --- | --- | --- | --- |']
    for case, name, ok, detail in results:
        report.append(f'| {case} | {name} | {"pass" if ok else "FAIL"} | {detail} |')
    report.append('')
    report += [f'- {line}' for line in INFO]
    report.append('')
    report.append('SceneKit "Could not get pixel buffer" lines per case: '
                  + ', '.join(f'{case} {pixel_buffer_errors(case)}' for case in cases))
    text = '\n'.join(report)
    print(text)
    with open(os.path.join(OUT, 'checks.md'), 'w') as out:
        out.write(text + '\n')
    summary = os.environ.get('GITHUB_STEP_SUMMARY')
    if summary:
        with open(summary, 'a') as out:
            out.write(f'## 360° player checks, iOS {os.environ.get("RUNTIME", "?")}\n\n{text}\n')
    failed = [r for r in results if not r[2]]
    if not results or failed:
        print(f'{len(failed)} check(s) failed')
        sys.exit(1)


main()
