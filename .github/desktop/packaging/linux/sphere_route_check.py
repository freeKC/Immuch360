#!/usr/bin/env python3
"""Checks the screenshots of integration_test/desktop_spherical_linux_test.dart: the 360° player route of the app on
Linux draws a sphere (renderer C of media_kit_360, patch 19; issue 26); and those of desktop_spherical_macos_test.dart on
macOS (renderer C's 360 view in Metal, patch 20; desktop parity lot S1), whose shots name the window's bounds on the
screen (packaging/macos/sphere_shots.py) and what to check: "sphere" (the default), "black" (the back of a VR180 eye:
nine in ten pixels of the video black) or "none" (the probe alone, checked by the test). The macOS pictures are the
app's window alone, so that no window of another process over it is checked (a system dialog of the runner); a picture
of the whole screen, sphere_shots.py's fallback, is still placed by the window's bounds. Each line says which it was.

The clip's colour is its own direction (red the longitude, green the latitude, test/fixtures/video/sphere-directions.sh).
For each screenshot of record.json, every pixel of the video shows the direction the recorded view looks at there, for a
pinhole camera at the centre of the sphere (the pass's own formula, common/renderer/projection_shaders.h of
media_kit_360): mean error under 1.5 degrees, 95th percentile under 3. The best flat model (the longitude a linear
function of the column, the latitude of the row) is at least three times worse: the rows of a view are curves of the
frame. Writes report.json next to the record, prints one line per screenshot, exits 1 when a check fails.

Where numpy and Pillow are missing (the Python of GitHub's macOS runners), the same checks run in plain Python on every
second pixel of every second row, the screenshot turned into sRGB and a BMP by sips (macOS's screencapture writes the
display's colours, which the window's sRGB went through).

Usage: sphere_route_check.py <folder of the test's output>
"""

import json
import math
import struct
import subprocess
import sys
from pathlib import Path

try:
    import numpy as np
    from PIL import Image
except ImportError:  # the plain path below
    np = None
    Image = None

SRGB_PROFILE = "/System/Library/ColorSync/Profiles/sRGB Profile.icc"


def rotation(yaw, pitch):
    """Rows of Ry(yaw) Rx(pitch), projection_view.h's YawPitchRows"""
    y, p = math.radians(yaw), math.radians(max(-90.0, min(90.0, pitch)))
    cy, sy, cp, sp = math.cos(y), math.sin(y), math.cos(p), math.sin(p)
    return np.array([[cy, -sy * sp, sy * cp], [0.0, cp, sp], [-sy, -cy * sp, cy * cp]])


def directions(view, width, height):
    yaw, pitch, fov = view
    half = math.tan(math.radians(fov) / 2)
    aspect = width / height
    tx = (np.arange(width) + 0.5) / width
    ty = (np.arange(height) + 0.5) / height
    rx = -half * aspect + 2 * half * aspect * tx
    ry = half - 2 * half * ty
    ray = np.stack(np.broadcast_arrays(rx[None, :], ry[:, None], np.ones((height, 1))), axis=-1)
    d = ray @ rotation(yaw, pitch).T
    return d / np.linalg.norm(d, axis=-1, keepdims=True)


def wrap(degrees):
    return (degrees + 180.0) % 360.0 - 180.0


def place(folder, shot, image_width, image_height):
    """The video's rectangle in the screenshot, in its pixels. On Linux the test gives it on the screen; on macOS it
    gives it in the Flutter view, which fills the window's content below its title bar, and the window's bounds (in
    points of the display) come from window_bounds. The macOS picture is the window alone ("capture": "window" in its
    bounds, sphere_shots.py), or else the main display"""
    left, top, width, height = shot["rect"]
    window_file = shot.get("window")
    if not window_file:
        return left, top, width, height
    bounds = json.loads((folder / window_file).read_text())
    window, display = bounds["window"], bounds["display"]
    if bounds.get("capture") == "window":
        # The window without its shadow: the picture's size is the window's, in pixels of its screen
        scale = image_width / window["width"]
        if abs(image_height - window["height"] * scale) > 1.5:
            raise ValueError(f"the picture ({image_width} x {image_height}) is not the window ({window})")
        origin_x, origin_y = window["x"], window["y"]
    else:
        scale = image_width / display["width"]
        origin_x, origin_y = display["x"], display["y"]
    ratio = shot.get("devicePixelRatio") or 1.0
    view_width, view_height = shot["viewSize"]
    content_left = window["x"] - origin_x + (window["width"] - view_width / ratio) / 2
    content_top = window["y"] - origin_y + window["height"] - view_height / ratio
    return (
        int(round((content_left + left / ratio) * scale)),
        int(round((content_top + top / ratio) * scale)),
        int(round(width / ratio * scale)),
        int(round(height / ratio * scale)),
    )


def check_black(folder, shot):
    if np is None:
        return check_plain(folder, shot)
    image = np.asarray(Image.open(folder / shot["file"]).convert("RGB")).astype(np.float64)
    left, top, width, height = place(folder, shot, image.shape[1], image.shape[0])
    crop = image[top:top + height, left:left + width]
    rows = crop.shape[0]
    inner = crop[rows // 10:rows - rows // 10]
    black = float((inner.max(axis=-1) <= 16).mean()) if inner.size else 0.0
    result = {"name": shot["name"], "view": shot["view"], "rect": [left, top, width, height], "black_share": round(black, 3)}
    result["ok"] = bool(black > 0.9)
    return result


def check(folder, shot):
    if np is None:
        return check_plain(folder, shot)
    if shot.get("check") == "black":
        return check_black(folder, shot)
    image = np.asarray(Image.open(folder / shot["file"]).convert("RGB")).astype(np.float64)
    left, top, width, height = place(folder, shot, image.shape[1], image.shape[0])
    crop = image[top:top + height, left:left + width]
    height, width = crop.shape[:2]
    seen_lon = (crop[..., 0] / 255.0 - 0.5) * 360.0
    seen_lat = (crop[..., 1] / 255.0 - 0.5) * 180.0
    d = directions(shot["view"], width, height)
    lon = np.degrees(np.arctan2(d[..., 0], d[..., 2]))
    lat = np.degrees(np.arcsin(np.clip(d[..., 1], -1, 1)))
    # Away from the seam behind and the poles; the page's controls and the shade behind them (a tenth of the height at
    # the top and at the bottom) and anything else drawn over the video in other colours than the clip's (blue 128)
    # are left out
    clip_colour = np.abs(crop[..., 2] - 128) < 16
    rows = np.arange(height)[:, None]
    unshaded = (rows >= height // 10) & (rows < height - height // 10)
    mask = (np.abs(lon) < 170) & (np.abs(lat) < 80) & (np.abs(seen_lon) < 170) & clip_colour & unshaded
    error = np.maximum(np.abs(wrap(seen_lon - lon)) * np.cos(np.radians(lat)), np.abs(seen_lat - lat))[mask]
    rows, columns = np.mgrid[0:height, 0:width]
    flat_lon = np.polyval(np.polyfit(columns[mask], seen_lon[mask], 1), columns)
    flat_lat = np.polyval(np.polyfit(rows[mask], seen_lat[mask], 1), rows)
    flat = np.maximum(np.abs(wrap(seen_lon - flat_lon)) * np.cos(np.radians(seen_lat)), np.abs(seen_lat - flat_lat))[mask]
    result = {
        "name": shot["name"],
        "view": shot["view"],
        "rect": [left, top, width, height],
        "pixels": int(mask.sum()),
        "share": round(float(mask.mean()), 3),
        "sphere_mean_deg": round(float(error.mean()), 3),
        "sphere_p95_deg": round(float(np.percentile(error, 95)), 3),
        "flat_mean_deg": round(float(flat.mean()), 3),
    }
    result["ok"] = bool(
        mask.mean() > 0.5
        and result["sphere_mean_deg"] < 1.5
        and result["sphere_p95_deg"] < 3.0
        and result["flat_mean_deg"] > 3 * result["sphere_mean_deg"]
    )
    return result


def load_plain(path):
    """The screenshot as (width, height, pixel(x, y) -> (r, g, b)): through sips, into sRGB, as a BMP"""
    bmp = path.with_name(path.stem + ".srgb.bmp")
    if not bmp.exists():
        command = ["sips"]
        if Path(SRGB_PROFILE).exists():
            command += ["-m", SRGB_PROFILE]
        command += ["-s", "format", "bmp", str(path), "--out", str(bmp)]
        subprocess.run(command, check=True, capture_output=True)
    data = bmp.read_bytes()
    offset = struct.unpack_from("<I", data, 10)[0]
    width, height = struct.unpack_from("<ii", data, 18)
    step = struct.unpack_from("<H", data, 28)[0] // 8
    top_down = height < 0
    height = abs(height)
    stride = (width * step + 3) & ~3

    def pixel(x, y):
        row = y if top_down else height - 1 - y
        at = offset + row * stride + x * step
        return data[at + 2], data[at + 1], data[at]

    return width, height, pixel


def direction_plain(rows, width, height, x, y, half, aspect):
    rx = -half * aspect + 2 * half * aspect * (x + 0.5) / width
    ry = half - 2 * half * (y + 0.5) / height
    d = [rows[i][0] * rx + rows[i][1] * ry + rows[i][2] for i in range(3)]
    n = math.sqrt(d[0] * d[0] + d[1] * d[1] + d[2] * d[2])
    return math.degrees(math.atan2(d[0], d[2])), math.degrees(math.asin(max(-1.0, min(1.0, d[1] / n))))


def check_plain(folder, shot):
    """check() and check_black() without numpy: every second pixel of every second row"""
    image_width, image_height, pixel = load_plain(folder / shot["file"])
    left, top, width, height = place(folder, shot, image_width, image_height)
    inner = range(height // 10, height - height // 10, 2)
    if shot.get("check") == "black":
        values = [max(pixel(left + x, top + y)) for y in inner for x in range(0, width, 2)]
        black = sum(1 for value in values if value <= 16) / max(1, len(values))
        result = {"name": shot["name"], "view": shot["view"], "rect": [left, top, width, height],
                  "black_share": round(black, 3)}
        result["ok"] = bool(black > 0.9)
        return result
    yaw, pitch, fov = shot["view"]
    rows = rotation_plain(yaw, pitch)
    half = math.tan(math.radians(fov) / 2)
    aspect = width / height
    samples = []
    for y in inner:
        for x in range(0, width, 2):
            r, g, b = pixel(left + x, top + y)
            if abs(b - 128) >= 16:
                continue
            seen_lon = (r / 255.0 - 0.5) * 360.0
            seen_lat = (g / 255.0 - 0.5) * 180.0
            lon, lat = direction_plain(rows, width, height, x, y, half, aspect)
            if abs(lon) < 170 and abs(lat) < 80 and abs(seen_lon) < 170:
                samples.append((x, y, seen_lon, seen_lat, lon, lat))
    total = len(range(0, width, 2)) * len(range(0, height, 2))
    if not samples:
        return {"name": shot["name"], "view": shot["view"], "rect": [left, top, width, height], "pixels": 0,
                "ok": False}
    errors = sorted(max(abs(wrap(s[2] - s[4])) * math.cos(math.radians(s[5])), abs(s[3] - s[5])) for s in samples)

    def fit(pairs):
        count = len(pairs)
        sx = sum(p[0] for p in pairs)
        sy = sum(p[1] for p in pairs)
        sxx = sum(p[0] * p[0] for p in pairs)
        sxy = sum(p[0] * p[1] for p in pairs)
        slope = (count * sxy - sx * sy) / max(1e-9, count * sxx - sx * sx)
        return slope, (sy - slope * sx) / count

    lon_slope, lon_base = fit([(s[0], s[2]) for s in samples])
    lat_slope, lat_base = fit([(s[1], s[3]) for s in samples])
    flat = [
        max(abs(wrap(s[2] - (lon_slope * s[0] + lon_base))) * math.cos(math.radians(s[3])),
            abs(s[3] - (lat_slope * s[1] + lat_base)))
        for s in samples
    ]
    result = {
        "name": shot["name"],
        "view": shot["view"],
        "rect": [left, top, width, height],
        "pixels": len(samples),
        "share": round(len(samples) / max(1, total), 3),
        "sphere_mean_deg": round(sum(errors) / len(errors), 3),
        "sphere_p95_deg": round(errors[min(len(errors) - 1, int(0.95 * len(errors)))], 3),
        "flat_mean_deg": round(sum(flat) / len(flat), 3),
        "plain": True,
    }
    result["ok"] = bool(
        result["share"] > 0.5
        and result["sphere_mean_deg"] < 1.5
        and result["sphere_p95_deg"] < 3.0
        and result["flat_mean_deg"] > 3 * result["sphere_mean_deg"]
    )
    return result


def rotation_plain(yaw, pitch):
    y, p = math.radians(yaw), math.radians(max(-90.0, min(90.0, pitch)))
    cy, sy, cp, sp = math.cos(y), math.sin(y), math.cos(p), math.sin(p)
    return [[cy, -sy * sp, sy * cp], [0.0, cp, sp], [-sy, -cy * sp, cy * cp]]


def main():
    folder = Path(sys.argv[1])
    record = json.loads((folder / "record.json").read_text())
    shots = [shot for shot in record.get("shots", []) if shot.get("file") and shot.get("check", "sphere") != "none"]
    results = []
    ok = len(shots) >= 5 and not record.get("failures")
    for failure in record.get("failures", []):
        print("FAIL (test)", failure)
    for shot in shots:
        try:
            result = check(folder, shot)
        except ValueError as error:  # a picture that is not the window it says
            result = {"name": shot["name"], "view": shot.get("view"), "error": str(error), "ok": False}
        window_file = folder / shot["window"] if shot.get("window") else None
        if window_file is not None and window_file.exists():
            result["capture"] = json.loads(window_file.read_text()).get("capture", "screen")
        results.append(result)
        ok = ok and result["ok"]
        print(("ok  " if result["ok"] else "FAIL"), json.dumps(result))
    (folder / "report.json").write_text(json.dumps({"ok": ok, "shots": results}, indent=2))
    print("all checks passed" if ok else "checks failed")
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
