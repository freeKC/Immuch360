"""The assertions of the 360° player tests in the iOS simulator (issue 28), read from what the cases of run.sh left in
OUT_DIR (the app's standard output, its system log and the screenshots). Exit 1 when one fails. Needs Pillow.

  b-vc-x5small-http, d2-vc-x5small-file  the stitched X5 copy (1024 x 1024) in the app's player: within 6 s of the
                                          presentation the compositor has given frames, no "no stitched frame" failure
                                          at any time, and the screenshot 6 s after the launch is not over 95 % white
  a-vc-x5-http                           the full X5 file: the compositor has given frames during the case (the
                                          audit's remark: a sphere that is not white no longer proves a drawing), and
                                          the screenshots at 10 and 16 s are under half white: the simulator's
                                          software decoder falls behind on two 3840 x 3840 streams, a source may then
                                          give no frame, and the sphere waiting for it must not be white (the finding
                                          of the release 59 kit on iOS 18.6); the message is reported (below the table)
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
  w-vc-x5small-late-media                the X5 copy whose media the server holds for LATE_MEDIA_S seconds: the item is
                                          in the player and has no frame yet during the hold, the screenshots at 5 and
                                          9 s are under half white, then the compositor gives frames and the picture
                                          shows (the screenshot at 40 s is not over 95 % black)
  a-vc-x5-http, h-vc-x5small-stall       the lines of the player reach the log the app exports: each failure line
                                          ("... failed: ...", "Cannot play the 360° video") as a warning; case h
                                          always has one, case a only when the simulator's decoder falls behind

  n0-vc-two640-fast                      lot IOS-INSV-STALL, a small two track file on a fast link: plays to its end,
                                          no error message, the compositor's frames and the clock rise
  n1-vc-two640-half, n2-vc-two640-quarter  the same file over a link of half and of a quarter of its bit rate: the
                                          player waits while it loads and goes on by itself; it plays to its end with
                                          no error message, frames and clock rising
  n3-vc-two3840-fast                     a file the simulator cannot decode in real time, fast link: while some of
                                          its frames come it plays on, with the notice of a decoder that cannot follow
                                          and the verdict in the log; it may end in the error with those words only
                                          where 3.4.10 ended, after 4.5 s with no new frame
  n4-vc-two640-dead                      the source dies 10 s after its first request: the error message comes, with
                                          the words of a server that stopped sending, within the case
  n0-vc-two640-fast                      also: the direct mode gives both lenses, the player does not move to the
                                          composition (candidate C, the lens tracks enabled before the item is ready)
  n5 to n8                               reported only: the direct mode with the lens tracks left as the item has
                                          them, and the stitched item without the player

  every case                             watch.py watched it (its report PREFIX.watch exists and is armed) and the app
                                          neither went silent for 5 s nor died; when it did, the report names the
                                          samples and run.sh kept the crash report (CASE-*.ips)
  u-churn-sbs-release                    the stitched side by side copy built and released 60 times, each after at
                                          least 3 frames of its compositor: every release done, and the app lives (the
                                          check of every case, below)
  x-vc-hang-selftest                     the catcher's own test: the main thread of the harness sleeps 25 s
                                          (harnessDeliberateHang): watch.py says silent, and both samples show it
  y-vc-crash-selftest                    the catcher's own test: the harness stops (harnessDeliberateCrash): watch.py
                                          says gone, and the crash report run.sh kept names the function

White share: the pixels whose three channels are above 235, between 12 % and 88 % of the height (the top bar and the
play button left out). Black share: the same with the three channels under 16.

Usage: check.py OUT_DIR
"""

import glob
import os
import re
import sys

from PIL import Image

# No __pycache__ next to watch.py: twice a cache of this folder was committed by mistake (4e961f6590, 820060fc84)
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import watch  # noqa: E402

OUT = sys.argv[1]
WHITE_LIMIT = 0.95
# A sphere that waits for a frame: since 3.4.9 the spinner turns on a dark disc and the play button sits on its own
# disc, so a white sphere is about 94.9 % of the band (case w without the cover, iOS 26.2, run 50070939541): such a
# screenshot is held under half white
WAITING_WHITE_LIMIT = 0.5
# SphericalVideoViewController.stitchBuildTimeout
STITCH_BUILD_LIMIT = 60
# serve.py: the media of a late-NAME file is held this long after its first request
LATE_MEDIA_S = 12
results = []
# Facts written under the table, not asserted
INFO = []


def band_pixels(path):
    image = Image.open(path).convert('RGB')
    width, height = image.size
    top, bottom = int(height * 0.12), int(height * 0.88)
    band = image.crop((0, top, width, bottom)).resize((width // 4, (bottom - top) // 4))
    return list(band.getdata())


def white_share(path):
    pixels = band_pixels(path)
    return sum(1 for r, g, b in pixels if r > 235 and g > 235 and b > 235) / len(pixels)


def black_share(path):
    pixels = band_pixels(path)
    return sum(1 for r, g, b in pixels if r < 16 and g < 16 and b < 16) / len(pixels)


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


def screenshot_check(case, at, limit=WHITE_LIMIT):
    path = os.path.join(OUT, f'{case}-{at:02d}s.png')
    if not os.path.exists(path):
        check(case, f'screenshot at {at} s not white', False, 'no screenshot')
        return
    share = white_share(path)
    check(case, f'screenshot at {at} s under {limit:.0%} white', share < limit, f'{share:.1%} white')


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
    # After its first frames the simulator's software decoder falls behind on two 3840 x 3840 streams and the player
    # moves to the composition, which may give no frame until the watchdog shows the message: a sphere drawn white
    # meanwhile, and behind the message, is the finding of the release 59 kit (93.6 % on iOS 18.6 in run 48320337164).
    # Whether a source gives no frame depends on the timing of the decoder: case w holds the same state on purpose
    screenshot_check(case, 10, WAITING_WHITE_LIMIT)
    screenshot_check(case, 16, WAITING_WHITE_LIMIT)
    shown = [text for _, text in ticks(lines) if 'errorLabel shown' in text]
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


def late_media_case(case):
    lines = harness_lines(case)
    if lines is None:
        check(case, 'ran', False, 'no output')
        return
    timed = ticks(lines)
    presented = presented_at(timed)
    if presented is None:
        check(case, 'the player was presented', False, 'no "player presented" line')
        return
    # The state under test: the stitched item in the player, no frame from its compositor yet
    waiting = [(t, text) for t, text in timed
               if presented + 3 <= t <= presented + 10 and ', no item' not in text and frames_of(text) == 0]
    check(case, 'during the hold the player has its item and no frame yet', bool(waiting),
          f'{len(waiting)} ticks between 3 and 10 s after the presentation' if waiting else
          next((text[:160] for t, text in timed if t >= presented + 6), 'no tick'))
    screenshot_check(case, 5, WAITING_WHITE_LIMIT)
    screenshot_check(case, 9, WAITING_WHITE_LIMIT)
    after = [frames_of(text) or 0 for t, text in timed if t > presented + LATE_MEDIA_S]
    check(case, 'the compositor gives frames once the media comes', max(after, default=0) > 0,
          f'{max(after, default=0)} at most after the hold')
    last = timed[-1][1] if timed else ''
    check(case, 'nothing covers the sphere at the end', 'cover shown' not in last,
          'cover shown' if 'cover shown' in last else 'no cover shown')
    path = os.path.join(OUT, f'{case}-40s.png')
    if not os.path.exists(path):
        check(case, 'the picture shows at 40 s', False, 'no screenshot')
    else:
        share = black_share(path)
        check(case, 'the picture shows at 40 s: the screenshot is not over 95% black', share < WHITE_LIMIT,
              f'{share:.1%} black, {white_share(path):.1%} white')
    cannot = cannot_play(lines)
    check(case, 'no "Cannot play the 360° video"', not cannot, '; '.join(cannot[:2]) or 'none')


def log_case(case, failure_expected):
    """The lines of the player reach the log the app exports (the harness prints each line it is given as
    "HARNESS log LEVEL: TEXT"): every failure line, as a warning. [failure_expected]: the case always fails (h); the
    full X5 file (a) fails only when the simulator's decoder falls behind, so it may have no failure line at all"""
    lines = harness_lines(case)
    if lines is None:
        return
    logged = {}
    for line in lines:
        match = re.match(r'HARNESS log (info|warning): (.*)', line)
        if match:
            logged.setdefault(match.group(2), set()).add(match.group(1))
    check(case, 'the lines of the player reach the log the app exports', bool(logged),
          f'{len(logged)} distinct lines' if logged else 'none')
    failures = [line for line in lines if not line.startswith('HARNESS')
                and (re.match(r'RawStitch: .* failed: ', line) or line.startswith('Cannot play the 360° video'))]
    missing = [line for line in failures if 'warning' not in logged.get(line, set())]
    check(case, 'each failure line reaches the log as a warning',
          (bool(failures) or not failure_expected) and not missing,
          ('; '.join(missing[:2]) + ' not logged') if missing else (f'{len(failures)} failure lines' if failures else
                                                                     'no failure line in the case'))


# The words the harness gives the player for a stitched video that cannot go on (Harness.swift, stallLabels)
DECODER_WORDS = 'cannot decode the two streams'
SOURCE_GONE_WORDS = 'stopped sending this video'
# What to do then: check the server, not a faster connection (review 1 of the lot)
SERVER_HINT_WORDS = 'Check that your server can be reached'
# two640.insv lasts 12 s (media.sh)
TWO640_SECONDS = 12


def time_of(text):
    match = re.search(r', time (-?[\d.]+)', text)
    return float(match.group(1)) if match else None


def error_text(timed):
    """The text of the error box at its first showing, None when it never shows"""
    for _, text in timed:
        match = re.search(r'errorLabel shown: (.*?)(?:; [a-zA-Z]+ |$)', text)
        if match:
            return match.group(1)
    return None


def plays_to_end_case(case):
    """Lot IOS-INSV-STALL: the small two track file, on a fast link or a slow one, plays to its end by itself"""
    lines = harness_lines(case)
    if lines is None:
        check(case, 'ran', False, 'no output')
        return
    timed = ticks(lines)
    shown = error_text(timed)
    check(case, 'no error message', shown is None, shown or 'none')
    cannot = cannot_play(lines)
    check(case, 'no "Cannot play the 360° video"', not cannot, '; '.join(cannot[:2]) or 'none')
    ended = next((t for t, text in timed if 'reachedEnd true' in text), None)
    clock = max((time_of(text) or 0 for _, text in timed), default=0)
    check(case, 'plays to its end', ended is not None and clock >= TWO640_SECONDS - 1,
          f'end reached at t={ended:.1f} s' if ended is not None else f'end not reached, clock {clock:.2f} s at most')
    rises = 0
    previous = None
    for _, text in timed:
        count = frames_of(text)
        if count is not None and previous is not None and count > previous:
            rises += 1
        previous = count if count is not None else previous
    check(case, 'the compositor\'s frames rise', rises >= 4, f'{rises} ticks with more frames than the one before')


def ends_in_error_case(case, words, within):
    """Lot IOS-INSV-STALL: a case that must still end in the error message, with each of [words] (one string or a
    tuple) in it, by [within] seconds after the presentation"""
    lines = harness_lines(case)
    if lines is None:
        check(case, 'ran', False, 'no output')
        return
    timed = ticks(lines)
    presented = presented_at(timed) or 0
    shown_at = next((t for t, text in timed if 'errorLabel shown' in text), None)
    check(case, f'the error message shows within {within} s', shown_at is not None and shown_at - presented <= within,
          f'shown {shown_at - presented:.1f} s after the presentation' if shown_at is not None else 'never shown')
    shown = error_text(timed)
    for part in (words,) if isinstance(words, str) else words:
        check(case, f'the error message says "{part}"', shown is not None and part in shown, shown or 'never shown')


# 3.4.10's watchdog: no new frame for 4.5 s. The harness ticks every 0.5 s, not at the player's own ticks
STUCK_SECONDS = 4.5 - 0.6


def stuck_before(lines, index):
    """The seconds of harness ticks of the item before lines[index] whose compositor frames did not change"""
    count = first = last = None
    for line in reversed(lines[:index]):
        if line.startswith('RawStitch: composition,') or line.startswith('RawStitch: direct,'):
            break
        match = re.match(r'HARNESS t=([\d.]+) .*compositor frames (\d+)', line)
        if not match:
            continue
        at, frames = float(match.group(1)), int(match.group(2))
        if count is None:
            count, first, last = frames, at, at
        elif frames == count:
            first = at
        else:
            break
    return 0 if last is None else last - first


def plays_on_with_notice_case(case, words):
    """Follow-up of 23 Dec of the lot IOS-INSV-STALL: decoders that give some of the frames, fewer than the clock asks,
    on a fast link: the video plays on with the notice [words], the log keeps the verdict; a source ends (the next
    one, or the error box with [words]) only after 4.5 s with no new frame, where 3.4.10's watchdog ended"""
    lines = harness_lines(case)
    if lines is None:
        check(case, 'ran', False, 'no output')
        return
    timed = ticks(lines)
    shown_at = next((t for t, text in timed if 'errorLabel shown' in text), None)
    notices = [(t, match.group(1)) for t, text in timed for match in [re.search(r"message '(.*?)'(?:; |$)", text)]
               if match]
    noticed = next(((t, text) for t, text in notices if words in text), None)
    check(case, f'the notice says "{words}" while it plays, before any error message',
          noticed is not None and (shown_at is None or noticed[0] < shown_at),
          (f'at t={noticed[0]:.1f} s: {noticed[1]}' if noticed else '; '.join(sorted({n for _, n in notices})) or 'none')
          + (f'; error message at t={shown_at:.1f} s' if shown_at is not None else '; no error message'))
    ended = [(line, stuck_before(lines, index)) for index, line in enumerate(lines)
             if line.startswith('RawStitch: original') and ' failed: no stitched frame' in line]
    check(case, 'a source ends only after 4.5 s with no new frame (3.4.10\'s watchdog)',
          all(stuck >= STUCK_SECONDS for _, stuck in ended),
          '; '.join(f'{line[:60]} after {stuck:.1f} s with no new frame' for line, stuck in ended) or 'no source ended')
    if shown_at is not None:
        shown = error_text(timed)
        check(case, f'the error message says "{words}"', shown is not None and words in shown, shown or 'never shown')
    logged = [line for line in lines if line.startswith('RawStitch: the decoders do not keep up, playing on: ')]
    check(case, 'the log line keeps the verdict "decoder behind" and the share of the frames',
          any('verdict decoder behind' in line and '% of the frames' in line for line in logged),
          logged[0] if logged else 'none')
    rises = 0
    previous = None
    for _, text in timed:
        count = frames_of(text)
        if count is not None and previous is not None and count > previous:
            rises += 1
        previous = count if count is not None else previous
    check(case, 'the compositor\'s frames rise', rises >= 4, f'{rises} ticks with more frames than the one before')


def direct_lenses(case):
    """Candidate C, reported: the most compositor frames of a direct item, and the missing streak then"""
    lines = harness_lines(case)
    if lines is None:
        return
    best = None
    for _, text in ticks(lines):
        if 'compositor frames' not in text:
            continue
        frames = frames_of(text)
        streak = re.search(r'missing streak (\d+)', text)
        if frames and streak:
            best = (frames, int(streak.group(1)))
            if 'stitchAttempt Optional' in text and 'composition: true)); stitchAttemptsTried' in text:
                break
    switched = [line for line in lines if line.startswith('RawStitch: switching to ')]
    INFO.append(f'{case} (candidate C): ' + (f'last direct tick {best[0]} frames, missing streak {best[1]}'
                                             if best else 'no compositor frames')
                + (f'; {switched[0]}' if switched else '; no switch'))


HANG_SELFTEST = 'x-vc-hang-selftest'
CRASH_SELFTEST = 'y-vc-crash-selftest'


def text_of(path):
    with open(path, errors='replace') as source:
        return source.read()


def crash_reports(case):
    """The crash reports of the app run.sh kept for [case]"""
    return sorted(glob.glob(os.path.join(OUT, f'{case}-*.ips')))


def churn_case(case, releases=60):
    """The stitched item released while it draws (follow-up of 23 Dec of the lot IOS-INSV-STALL): every release came
    after frames of its compositor, and the harness got to the end"""
    lines = harness_lines(case)
    if lines is None:
        check(case, 'ran', False, 'no output')
        return
    released = [int(match.group(1)) for line in lines
                for match in [re.search(r'churn \d+/\d+: the stitched item released after (\d+) frames', line)] if match]
    drawn = [frames for frames in released if frames >= 3]
    done = any('churn done' in line for line in lines)
    check(case, f'the stitched item released {releases} times, each after frames of its compositor',
          done and len(drawn) == releases,
          f'{len(released)} releases, {len(drawn)} after 3 frames or more' + ('' if done else ', not done'))


def watched_case(case):
    """The catcher (follow-up of 23 Dec of the lot IOS-INSV-STALL): watch.py watched the case, and the app never went
    silent for 5 s nor died. What it kept is named in the detail"""
    report = watch.read_report(os.path.join(OUT, case))
    if report is None or not report.armed:
        check(case, 'watch.py watched the app', False, 'no watch report' if report is None else 'not armed')
        return
    kept = [os.path.basename(path) for path in report.samples + crash_reports(case)]
    check(case, 'the app wrote a line at least every 5 s and did not die (watch.py)', not report.events,
          '; '.join(text for _, text in report.events) + (f'; kept {", ".join(kept)}' if kept else '')
          if report.events else 'a line at least every 5 s to the end')


def hang_selftest(case):
    report = watch.read_report(os.path.join(OUT, case))
    kinds = [kind for kind, _ in report.events] if report else []
    check(case, 'watch.py says the app went silent', 'silent' in kinds, '; '.join(t for _, t in report.events)
          if report and report.events else 'no event' if report else 'no watch report')
    samples = report.samples if report else []
    showing = [path for path in samples if 'harnessDeliberateHang' in text_of(path)]
    check(case, 'two samples, both with the main thread in harnessDeliberateHang', len(showing) == 2,
          f'{len(samples)} samples, {len(showing)} with harnessDeliberateHang'
          + (f' ({", ".join(os.path.basename(p) for p in samples)})' if samples else ''))


def crash_selftest(case):
    report = watch.read_report(os.path.join(OUT, case))
    kinds = [kind for kind, _ in report.events] if report else []
    check(case, 'watch.py says the app is gone', 'gone' in kinds, '; '.join(t for _, t in report.events)
          if report and report.events else 'no event' if report else 'no watch report')
    reports = crash_reports(case)
    naming = [path for path in reports if 'harnessDeliberateCrash' in text_of(path)]
    check(case, 'run.sh kept the crash report, which names harnessDeliberateCrash', bool(naming),
          ', '.join(os.path.basename(p) for p in reports) or 'no crash report')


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
    if 'w-vc-x5small-late-media' in cases:
        late_media_case('w-vc-x5small-late-media')
    for case in ('n0-vc-two640-fast', 'n1-vc-two640-half', 'n2-vc-two640-quarter'):
        if case in cases:
            plays_to_end_case(case)
    if 'n0-vc-two640-fast' in cases:
        lines = harness_lines('n0-vc-two640-fast') or []
        switched = [line for line in lines if line.startswith('RawStitch: switching to ')]
        check('n0-vc-two640-fast', 'the direct mode gives both lenses: no other source tried', not switched,
              '; '.join(switched[:1]) or 'no switch')
    if 'n3-vc-two3840-fast' in cases:
        plays_on_with_notice_case('n3-vc-two3840-fast', DECODER_WORDS)
    if 'u-churn-sbs-release' in cases:
        churn_case('u-churn-sbs-release')
    if 'n4-vc-two640-dead' in cases:
        ends_in_error_case('n4-vc-two640-dead', (SOURCE_GONE_WORDS, SERVER_HINT_WORDS), 200)
    for case in ('n5-vc-two640-noenable', 'n6-probe-two640-fast', 'n0-vc-two640-fast', 'n7-vc-two3840-noenable',
                 'n8-vc-two640-quarter-noenable'):
        if case in cases:
            direct_lenses(case)
    for case, failure_expected in (('a-vc-x5-http', False), ('h-vc-x5small-stall', True)):
        if case in cases:
            log_case(case, failure_expected)
    for case in cases:
        if case == HANG_SELFTEST:
            hang_selftest(case)
        elif case == CRASH_SELFTEST:
            crash_selftest(case)
        else:
            watched_case(case)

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
