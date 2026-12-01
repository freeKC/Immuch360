#!/usr/bin/env python3
"""Checks the screenshots of integration_test/desktop_spherical_linux_test.dart: the 360° player route of the app on
Linux draws a sphere (renderer C of media_kit_360, patch 19; issue 26).

The clip's colour is its own direction (red the longitude, green the latitude, test/fixtures/video/sphere-directions.sh).
For each screenshot of record.json, every pixel of the video shows the direction the recorded view looks at there, for a
pinhole camera at the centre of the sphere (the pass's own formula, common/renderer/projection_shaders.h of
media_kit_360): mean error under 1.5 degrees, 95th percentile under 3. The best flat model (the longitude a linear
function of the column, the latitude of the row) is at least three times worse: the rows of a view are curves of the
frame. Writes report.json next to the record, prints one line per screenshot, exits 1 when a check fails.

Usage: sphere_route_check.py <folder of the test's output>
"""

import json
import math
import sys
from pathlib import Path

import numpy as np
from PIL import Image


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


def check(folder, shot):
    image = np.asarray(Image.open(folder / shot["file"]).convert("RGB")).astype(np.float64)
    left, top, width, height = shot["rect"]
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
        "rect": shot["rect"],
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


def main():
    folder = Path(sys.argv[1])
    record = json.loads((folder / "record.json").read_text())
    shots = [shot for shot in record.get("shots", []) if shot.get("file")]
    results = []
    ok = len(shots) >= 5 and not record.get("failures")
    for failure in record.get("failures", []):
        print("FAIL (test)", failure)
    for shot in shots:
        result = check(folder, shot)
        results.append(result)
        ok = ok and result["ok"]
        print(("ok  " if result["ok"] else "FAIL"), json.dumps(result))
    (folder / "report.json").write_text(json.dumps({"ok": ok, "shots": results}, indent=2))
    print("all checks passed" if ok else "checks failed")
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
