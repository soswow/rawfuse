#!/usr/bin/env python3
"""Measure how far a rawfuse ACES image is from a photographed colour chart.

    tools/colorchecker.py chart.exr --corners 812,640 830,2210 1890,2190 1870,655

--corners takes the centres of the four corner patches as ROW,COL, in the order top
left, top right, bottom right, bottom left of the chart as printed. --overlay writes
a picture with the measured boxes, to check that they sit on the patches.

--chart names the chart: they look alike, but their colours and order differ. The
X-Rite/Calibrite ColorChecker Classic has the greys along its long bottom edge. Hold
the Datacolor SpyderCheckr 24 upright, with its logo top right and white top left.

The reference is what each patch looks like under the photographed light, adapted to
the ACES white. One exposure factor is fitted on the grey patches, so the numbers
compare colour and not exposure. Needs numpy and OpenImageIO.
"""

import argparse
import csv
import json
import math
import os
from pathlib import Path

import numpy as np

BOX = 40  # Percent of the distance between patches: well away from the edges

# Published D50, 2 degree Lab values of the ColorChecker Classic, November 2014 and newer
# (M0), by printed row.
CLASSIC = (
    ("dark skin", 37.54, 14.37, 14.92), ("light skin", 64.66, 19.27, 17.50), ("blue sky", 49.32, -3.82, -22.54),
    ("foliage", 43.46, -12.74, 22.72), ("blue flower", 54.94, 9.61, -24.79), ("bluish green", 70.48, -32.26, -0.37),
    ("orange", 62.73, 35.83, 56.50), ("purplish blue", 39.43, 10.75, -45.17), ("moderate red", 50.57, 48.64, 16.67),
    ("purple", 30.10, 22.54, -20.87), ("yellow green", 71.77, -24.13, 58.19), ("orange yellow", 71.51, 18.24, 67.37),
    ("blue", 28.37, 15.42, -49.80), ("green", 54.38, -39.72, 32.27), ("red", 42.43, 51.05, 28.62),
    ("yellow", 81.80, 2.67, 80.41), ("magenta", 50.63, 51.28, -14.12), ("cyan", 49.57, -29.71, -28.32),
    ("white", 95.19, -1.03, 2.93), ("neutral 8", 81.29, -0.57, 0.44), ("neutral 6.5", 66.89, -0.75, -0.06),
    ("neutral 5", 50.76, -0.13, 0.14), ("neutral 3.5", 35.63, -0.46, -0.48), ("black", 20.64, 0.07, -0.46))

# D50, 2 degree Lab values of a SpyderCheckr 24 measured with an X-Rite ColorMunki, each the mean of 6
# to 26 readings, by row of the upright card. charts/spydercheckr24-measured.csv has the spectra. They fit
# photographs better than Datacolor's data sheet, whose greys are slightly pink and yellow.
SPYDER24 = (
    ("card white", 95.30, 0.30, 0.62), ("primary cyan", 49.39, -29.62, -26.50), ("primary orange", 60.80, 37.28, 57.50),
    ("aqua", 70.17, -33.09, 1.50), ("20% grey", 79.75, 0.21, 0.32), ("primary magenta", 50.11, 48.29, -15.05),
    ("blueprint", 39.33, 8.17, -42.45), ("lavender", 54.98, 8.27, -25.75), ("40% grey", 65.21, 0.05, 0.49),
    ("primary yellow", 82.30, 4.49, 82.12), ("pink", 50.51, 47.69, 14.74), ("evergreen", 41.77, -14.07, 20.79),
    ("60% grey", 49.94, 0.02, 0.21), ("primary red", 41.18, 54.67, 25.89), ("violet", 31.52, 21.51, -23.08),
    ("steel blue", 49.33, -5.04, -23.14), ("80% grey", 34.56, -0.04, 0.45), ("primary green", 53.96, -37.65, 30.87),
    ("apple green", 71.44, -22.10, 57.03), ("classic light skin", 64.70, 17.30, 17.55), ("card black", 22.06, -0.36, -0.94),
    ("primary blue", 28.70, 14.46, -47.73), ("sunflower", 70.56, 22.79, 67.69), ("classic dark skin", 36.26, 14.42, 13.53))

# Charts with built-in colours: name, patches, and rows and columns.
CHARTS = {"classic": ("ColorChecker Classic", CLASSIC, (4, 6)), "spydercheckr24": ("SpyderCheckr 24", SPYDER24, (6, 4))}

# CIE daylight components S0, S1, S2, 380 to 780 nm in steps of 10.
DAYLIGHT = np.array((
    (63.4, 38.5, 3.0), (65.8, 35.0, 1.2), (94.8, 43.4, -1.1), (104.8, 46.3, -0.5), (105.9, 43.9, -0.7),
    (96.8, 37.1, -1.2), (113.9, 36.7, -2.6), (125.6, 35.9, -2.9), (125.5, 32.6, -2.8), (121.3, 27.9, -2.6),
    (121.3, 24.3, -2.6), (113.5, 20.1, -1.8), (113.1, 16.2, -1.5), (110.8, 13.2, -1.3), (106.5, 8.6, -1.2),
    (108.8, 6.1, -1.0), (105.3, 4.2, -0.5), (104.4, 1.9, -0.3), (100.0, 0.0, 0.0), (96.0, -1.6, 0.2),
    (95.1, -3.5, 0.5), (89.1, -3.5, 2.1), (90.5, -5.8, 3.2), (90.3, -7.2, 4.1), (88.4, -8.6, 4.7),
    (84.0, -9.5, 5.1), (85.1, -10.9, 6.7), (81.9, -10.7, 7.3), (82.6, -12.0, 8.6), (84.9, -14.0, 9.8),
    (81.3, -13.6, 10.2), (71.9, -12.0, 8.3), (74.3, -13.3, 9.6), (76.4, -12.9, 8.5), (63.3, -10.6, 7.0),
    (71.7, -11.6, 7.6), (77.0, -12.2, 8.0), (65.2, -10.2, 6.7), (47.7, -7.8, 5.2), (68.6, -11.2, 7.4),
    (65.0, -10.4, 6.8)))

BRADFORD = np.array(((0.8951, 0.2664, -0.1614), (-0.7502, 1.7135, 0.0367), (0.0389, -0.0685, 1.0296)))
CAT02 = np.array(((0.7328, 0.4296, -0.1624), (-0.7036, 1.6975, 0.0061), (0.0030, 0.0136, 0.9834)))
AP0_TO_XYZ = np.linalg.inv(np.array(((1.0498110175, 0, -0.0000974845), (-0.4959030231, 1.3733130458, 0.0982400361),
                                     (0, 0, 0.9912520182))))
ACES_WHITE = AP0_TO_XYZ.sum(1)
D50 = np.array((0.96422, 1, 0.82521))
WAVELENGTHS = np.arange(380.0, 781.0)


def adaptation(source, target, cone):
    return np.linalg.solve(cone, np.diag((cone @ target) / (cone @ source)) @ cone)


def lab(xyz, white):
    t = np.asarray(xyz) / white
    f = np.where(t > 216 / 24389, np.cbrt(t), (24389 / 27 * t + 16) / 116)
    return np.stack((116 * f[..., 1] - 16, 500 * (f[..., 0] - f[..., 1]), 200 * (f[..., 1] - f[..., 2])), -1)


def lab_to_xyz(values, white):
    fy = (values[..., 0] + 16) / 116
    f = np.stack((fy + values[..., 1] / 500, fy, fy - values[..., 2] / 200), -1)
    return np.where(f > 6 / 29, f ** 3, (116 * f - 16) * 27 / 24389) * white


def delta_e_2000(first, second):
    l1, a1, b1 = np.moveaxis(np.asarray(first, float), -1, 0)
    l2, a2, b2 = np.moveaxis(np.asarray(second, float), -1, 0)
    c7 = ((np.hypot(a1, b1) + np.hypot(a2, b2)) / 2) ** 7
    g = 1.5 - 0.5 * np.sqrt(c7 / (c7 + 25.0 ** 7))
    c1, c2 = np.hypot(a1 * g, b1), np.hypot(a2 * g, b2)
    h1, h2 = (np.degrees(np.arctan2(b, a * g)) % 360 for a, b in ((a1, b1), (a2, b2)))
    grey = c1 * c2 == 0
    dh = np.where(grey, 0, (h2 - h1 + 180) % 360 - 180)
    dh = np.where((dh == -180) & (h2 > h1), 180, dh)
    hue = 2 * np.sqrt(c1 * c2) * np.sin(np.radians(dh / 2))
    lm, cm, total = (l1 + l2) / 2, (c1 + c2) / 2, h1 + h2
    hm = np.where(grey, total, np.where(np.abs(h1 - h2) <= 180, total / 2,
                                        np.where(total < 360, total / 2 + 180, total / 2 - 180)))
    t = (1 - 0.17 * np.cos(np.radians(hm - 30)) + 0.24 * np.cos(np.radians(2 * hm)) +
         0.32 * np.cos(np.radians(3 * hm + 6)) - 0.20 * np.cos(np.radians(4 * hm - 63)))
    sl = 1 + 0.015 * (lm - 50) ** 2 / np.sqrt(20 + (lm - 50) ** 2)
    sc, sh = 1 + 0.045 * cm, 1 + 0.015 * cm * t
    rotation = (-2 * np.sqrt(cm ** 7 / (cm ** 7 + 25.0 ** 7)) *
                np.sin(np.radians(60 * np.exp(-((hm - 275) / 25) ** 2))))
    lightness, chroma, hue = (l2 - l1) / sl, (c2 - c1) / sc, hue / sh
    return np.sqrt(lightness ** 2 + chroma ** 2 + hue ** 2 + rotation * chroma * hue)


def spectra(path):
    """Rows of a CSV whose numeric column names are wavelengths in nm."""
    with open(path, newline="", encoding="utf-8-sig") as file:
        rows = list(csv.DictReader(file))
    columns = []
    for name in rows[0] if rows else ():
        try:
            value = float(name)
        except (TypeError, ValueError):
            continue
        if 300 <= value <= 1100:
            columns.append((value, name))
    if len(columns) < 10:
        raise SystemExit(f"{path}: needs a header with wavelengths in nm and at least one row")
    columns.sort()
    try:
        values = np.array([[float(r[c[1]]) for c in columns] for r in rows])
    except (TypeError, ValueError):
        raise SystemExit(f"{path}: every wavelength needs a number in every row")
    if not np.isfinite(values).all():
        raise SystemExit(f"{path}: spectral values must be finite")
    return rows, [c[0] for c in columns], values


def daylight(kelvin):
    t = 1000 / kelvin
    x = (0.244063 + t * (0.09911 + t * (2.9678 - 4.6070 * t)) if kelvin <= 7000 else
         0.237040 + t * (0.24748 + t * (1.9018 - 2.0064 * t)))
    y = -3 * x * x + 2.87 * x - 0.275
    m = 0.0241 + 0.2562 * x - 0.7341 * y
    weights = (1, (-1.3515 - 1.7703 * x + 5.9114 * y) / m, (0.0300 - 31.4424 * x + 30.0717 * y) / m)
    return np.interp(WAVELENGTHS, np.arange(380, 781, 10), DAYLIGHT @ weights)


def light_spectrum(name, row):
    if Path(name).is_file():
        rows, nm, values = spectra(name)
        if not 1 <= row <= len(rows):
            raise SystemExit(f"{name}: --light-row must be 1 to {len(rows)}")
        return np.interp(WAVELENGTHS, nm, values[row - 1])
    key = name.lower()
    try:
        if key.startswith("d"):
            kelvin = float(key[1:])
            kelvin *= 100 * 1.4387752 / 1.438 if kelvin <= 250 else 1
            if 4000 <= kelvin <= 25100:
                return daylight(kelvin)
        elif key.endswith("k") and 1000 <= float(key[:-1]) <= 25000:
            metres = WAVELENGTHS * 1e-9
            return (560e-9 / metres) ** 5 / np.expm1(1.4387752e-2 / (metres * float(key[:-1])))
    except ValueError:
        pass
    raise SystemExit(f"--light {name}: not a file, a daylight such as D55, or a blackbody such as 3200K")


def observer(folder):
    """CIE 1931 colour matching functions from the rawtoaces database."""
    folders = [folder] if folder else (os.environ.get("RAWTOACES_DATA_PATH") or os.environ.get("AMPAS_DATA_PATH") or
                                       "/usr/local/share/rawtoaces/data:/opt/homebrew/share/rawtoaces/data").split(":")
    for f in folders:
        path = Path(f) / "cmf" / "cmf_1931.json"
        if path.is_file():
            table = json.loads(path.read_text())["spectral_data"]["data"]["main"]
            pairs = sorted((float(k), v) for k, v in table.items())
            nm, values = [p[0] for p in pairs], np.array([p[1] for p in pairs])
            return np.stack([np.interp(WAVELENGTHS, nm, values[:, k]) for k in range(3)], 1)
    raise SystemExit("spectral references need cmf/cmf_1931.json from the rawtoaces database; pass --database")


def built_in(chart):
    """XYZ of a built-in chart under the ACES white. Its colours are those under D50, so
    a different light is approximated by adapting them."""
    return lab_to_xyz(np.array([p[1:] for p in CHARTS[chart][1]]), D50) @ adaptation(D50, ACES_WHITE, BRADFORD).T


def references(args, illuminant):
    """Patch names, their grid (rows, columns) in reading order, and XYZ under the
    ACES white, relative to a perfect white diffuser."""
    if args.chart in CHARTS:
        name, patches, grid = CHARTS[args.chart]
        return [p[0] for p in patches], grid, built_in(args.chart), f"D50 colours of the {name}"
    rows, nm, values = spectra(args.chart)
    try:
        cells = [(int(r["chart_row"]), int(r["chart_col"])) for r in rows]
    except (KeyError, TypeError, ValueError):
        raise SystemExit(f"{args.chart}: needs integer chart_row and chart_col columns, counted from 0")
    grid = tuple(max(c[k] for c in cells) + 1 for k in (0, 1))
    # Check the dimensions before building a grid from user-supplied indices.
    if (min(grid) < 2 or grid[0] * grid[1] != len(cells) or len(set(cells)) != len(cells)
            or any(r < 0 or c < 0 for r, c in cells)):
        raise SystemExit(f"{args.chart}: chart_row and chart_col must fill a grid once")
    order = sorted(range(len(rows)), key=lambda i: cells[i])
    if values.max() > 2:  # Percent
        values = values / 100
    light = args.light or illuminant or "D50"
    # The spectrometer's range limits both the patch and the white.
    inside = (WAVELENGTHS >= nm[0]) & (WAVELENGTHS <= nm[-1])
    weight = (observer(args.database) * light_spectrum(light, args.light_row)[:, None])[inside]
    white = weight.sum(0)
    if not np.isfinite(white).all() or white[1] <= 0:
        raise SystemExit("the chart and light spectra need visible light in their common wavelength range")
    patches = np.stack([np.interp(WAVELENGTHS[inside], nm, values[i]) for i in order])
    xyz = patches @ weight / white[1]
    names = [rows[i].get("patch_name") or f"{cells[i][0]},{cells[i][1]}" for i in order]
    return names, grid, xyz @ adaptation(white / white[1], ACES_WHITE, CAT02).T, f"measured spectra under {light}"


def patch_outlines(corners, grid, bend=(0, 0), box=BOX):
    """The four corners of the box in every patch, by the perspective transform through the four corner
    patches, so that a box is turned and distorted like its patch. A fisheye lens
    also bows the chart: bend is how far its middle lies from where perspective puts it, in rows and
    columns. That falls to nothing at the corners with the square of the distance from the middle,
    the first term of the distortion of any lens, wherever its centre is in the image. The sides of a
    box are the given percentage of the distance between patches."""
    rows, cols = grid
    ideal = ((0, 0), (0, cols - 1), (rows - 1, cols - 1), (rows - 1, 0))
    a, b = [], []
    for (r, c), (y, x) in zip(ideal, corners):
        a += [[r, c, 1, 0, 0, 0, -y * r, -y * c], [0, 0, 0, r, c, 1, -x * r, -x * c]]
        b += [y, x]
    try:
        h = np.append(np.linalg.solve(np.array(a, float), np.array(b, float)), 1).reshape(3, 3)
    except np.linalg.LinAlgError:
        raise SystemExit("--corners must be four different points that form a quadrilateral")

    # The perspective denominator is linear and starts at 1. If it crosses zero
    # anywhere in the grid, even finite boxes can land on the wrong side of the chart.
    d = box / 200
    minimum = 1 + sum(min(-d * k, (n - 1 + d) * k) for k, n in zip(h[2, :2], grid))
    if not minimum > 1e-9:
        raise SystemExit("--corners must go around the chart in order; check the corners and box size")

    def flat(r, c):
        p = h @ (r, c, 1)
        return p[:2] / p[2]
    middle = (rows - 1) / 2, (cols - 1) / 2
    height = np.sum((flat(rows - 1, middle[1]) - flat(0, middle[1])) ** 2)
    width = np.sum((flat(middle[0], cols - 1) - flat(middle[0], 0)) ** 2)

    def at(r, c):
        away = (height * (r / middle[0] - 1) ** 2 + width * (c / middle[1] - 1) ** 2) / (height + width)
        return flat(r, c) + (1 - away) * np.array(bend)
    return [np.array([at(r + dr, c + dc) for dr, dc in ((-d, -d), (-d, d), (d, d), (d, -d))])
            for r in range(rows) for c in range(cols)]


def check_bounds(points, shape):
    """Coordinates count from pixel centres, half a pixel inside the image edges."""
    if not np.all(np.isfinite(points)):
        raise SystemExit("--corners must be four different points that form a quadrilateral")
    if np.min(points) < -0.5 - 1e-9 or np.any(np.max(points, axis=0) > np.array(shape[:2]) - 0.5 + 1e-9):
        raise SystemExit("--corners put a patch outside the image")


def covered(outline, shape):
    """The rows and columns around a box, and which of their pixels are in it."""
    check_bounds(outline, shape)
    top, left = np.ceil(outline.min(0)).astype(int)
    bottom, right = np.floor(outline.max(0)).astype(int) + 1
    y, x = np.mgrid[top:bottom, left:right]
    sides = np.array([(q[1] - p[1]) * (y - p[0]) - (q[0] - p[0]) * (x - p[1])
                      for p, q in zip(outline, np.roll(outline, -1, 0))])
    return (slice(top, bottom), slice(left, right)), np.all(sides >= 0, 0) | np.all(sides <= 0, 0)


def measure(image, grid, corners, bend=(0, 0), box=BOX):
    """Mean AP0 of every patch, its relative spread, its outline and the pixels in it."""
    check_bounds(corners, image.shape)
    result = []
    for outline in patch_outlines(corners, grid, bend, box):
        where, mask = covered(outline, image.shape)
        # The area over the longest side is how wide the box is at least.
        if mask.sum() < 3 * max(np.linalg.norm(outline - np.roll(outline, -1, 0), axis=1).max(), 3):
            raise SystemExit("the boxes are only a few pixels wide; make them larger or photograph the chart larger")
        pixels = image[where][mask][:, :3]
        result.append((pixels.mean(0), pixels[:, 1].std() / max(abs(pixels[:, 1].mean()), 1e-12), outline, (where, mask)))
    return result


def line(reference, measured):
    """Slope and offset of measured = slope * reference + offset, with relative errors."""
    return np.linalg.lstsq(np.stack((reference, np.ones(len(reference))), 1) / reference[:, None],
                           measured / reference, rcond=None)[0]


def evaluate(measured, reference, black_shows_glare=True):
    """Compares measured AP0 (N x 3) with reference XYZ under the ACES white."""
    if not np.isfinite(measured).all() or not np.isfinite(reference).all():
        raise SystemExit("non-finite chart colours; check the image and reference")
    xyz = measured @ AP0_TO_XYZ.T
    target = lab(reference, ACES_WHITE)
    # Near-neutral patches between black and paper white set the exposure and the cast.
    neutral = (np.hypot(target[:, 1], target[:, 2]) < 5) & (target[:, 0] > 30)
    if not neutral.any():
        raise SystemExit("the chart has no grey patches to set the exposure with")
    if np.any(measured[neutral] <= 0):
        raise SystemExit("a grey patch measures zero or negative; check --corners and masks")
    # Weighted by 1 / reference², so every grey counts by its relative error.
    gain = 1 / np.mean(xyz[neutral, 1] / reference[neutral, 1])
    if not (math.isfinite(gain) and gain > 0):
        raise SystemExit("the grey patches measure zero or negative; check --corners")
    scaled = lab(xyz * gain, ACES_WHITE)
    # What is left when the greys are made neutral: the matrix and lens, not the white balance.
    cast = (reference[neutral] @ np.linalg.inv(AP0_TO_XYZ).T / measured[neutral]).mean(0)
    balanced = lab(measured * cast @ AP0_TO_XYZ.T, ACES_WHITE)
    # Light mirrored by the chart's surface adds the same amount to every patch, which shows most on
    # the dark ones: fit the greys, now with the black one, as gain * reference + offset.
    # The relative-error fit divides by each patch's reference, including black.
    wanted = reference @ np.linalg.inv(AP0_TO_XYZ).T
    greys = (np.hypot(target[:, 1], target[:, 2]) < 5) & (wanted > 0).all(1)
    # Patches have some sheen, so how dark black looks depends on the angles of light and camera. A
    # spectrometer has angles of its own, and its black can differ from the photographed one by as much as
    # the glare: leave black out if another dark grey can take its place.
    if not black_shows_glare and neutral.sum() >= 3 and reference[neutral, 1].min() < 0.1:
        greys = neutral
    glare, clean, lit = None, np.full(len(measured), np.nan), None
    if greys.sum() >= 3 and reference[greys, 1].min() < 0.1:
        fit = np.array([line(wanted[greys, k], measured[greys, k]) for k in range(3)])
        if np.all(fit[:, 0] > 0):
            lit = greys
            glare = fit[:, 1] / fit[:, 0]
            clean = delta_e_2000(target, lab((measured - fit[:, 1]) / fit[:, 0] @ AP0_TO_XYZ.T, ACES_WHITE))
    return {"gain": gain, "neutral": neutral, "target": target, "lab": scaled, "delta": delta_e_2000(target, scaled),
            "balanced_delta": delta_e_2000(target, balanced), "cast": cast / cast[1],
            "glare": glare, "clean_delta": clean, "glare_greys": lit}


def check_outputs(args, reports):
    """Do not overwrite the image, its measurements or the other output."""
    protected = [args.image, *reports]
    if args.chart not in CHARTS:
        protected.append(Path(args.chart))
        if args.light and Path(args.light).is_file():
            protected.append(Path(args.light))
    for output in (args.json, args.overlay):
        if output is None:
            continue
        for path in protected:
            if output.resolve() == path.resolve() or (output.exists() and path.exists() and output.samefile(path)):
                raise SystemExit(f"{output}: choose a separate output file from {path}")
        protected.append(output)


def read_report(chosen, image, candidates):
    """What rawfuse wrote about the image: in a file of its own, or as the result of a project."""
    for path in [chosen] if chosen else candidates:
        if not path.is_file():
            continue
        try:
            report = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, ValueError) as error:
            raise SystemExit(f"cannot read report {path}: {error}") from error
        if not isinstance(report, dict):
            continue
        if "inputs" in report:
            return report
        result = report.get("result")
        if isinstance(result, dict) and "inputs" in result and (chosen or Path(result.get("file", "")).name == image.name):
            return result
    if chosen:
        raise SystemExit(f"--report {chosen}: no rawfuse report or project result found")
    return {}


def white_balance(report, measured, reference, neutral):
    """Camera multipliers that make the greys neutral, from the ones the image was fused with."""
    try:
        matrix = np.array(report["matrix"]["values"], float).reshape(3, 3)
        used = np.array(report["white_balance"]["multipliers"], float).reshape(3)
        inverse = np.linalg.inv(matrix).T
        camera = measured[neutral] @ inverse / used
        wanted = reference[neutral] @ np.linalg.inv(AP0_TO_XYZ).T @ inverse  # The greys are not exactly neutral
    except (KeyError, TypeError, ValueError, np.linalg.LinAlgError):
        return None
    result = (wanted / camera).mean(0)
    return result / result[1] if np.all(np.isfinite(result)) and np.all(result > 0) else None


def brightness(report, measured, reference, neutral, glare_greys):
    """The --normalize custom: number that gives a surface its reflectance as the value: 1 for one that
    reflects all light. Glare on the chart is left out if the greys show it."""
    try:
        # The camera's green does not depend on the white balance, so the number fits any.
        green = np.linalg.inv(np.array(report["matrix"]["values"], float).reshape(3, 3))[1]
        scale, f_number = float(report["exposure_reference"]), float(report["reference_f_number"])
    except (KeyError, TypeError, ValueError, np.linalg.LinAlgError):
        return None
    camera, wanted = measured @ green, reference @ np.linalg.inv(AP0_TO_XYZ).T @ green
    if glare_greys is None:
        slope = np.mean(camera[neutral] / wanted[neutral])
    else:
        slope = line(wanted[glare_greys], camera[glare_greys])[0]
    result = scale / slope / f_number ** 2 if slope > 0 and f_number > 0 else 0
    return float(result) if math.isfinite(result) and result > 0 else None


def better_match(image, corners, bend, box, chart, mean):
    """A built-in chart, or another order of the corners, that fits the image far better than
    what was asked for: its key, the corners and a description. None if there is none."""
    best = None
    for key, (name, _, grid) in CHARTS.items():
        reference = built_in(key)
        for clockwise in (True, False):
            for first in range(4):
                order = [corners[(first + (k if clockwise else -k)) % 4] for k in range(4)]
                if (key, clockwise, first) == (chart, True, 0):
                    continue
                try:
                    found = evaluate(np.array([p[0] for p in measure(image, grid, order, bend, box)]), reference)
                except SystemExit:
                    continue
                error = float(found["balanced_delta"].mean())
                if best is None or error < best[0]:
                    best = error, key, name, order
    if best is None or not best[0] < 0.5 * mean:
        return None
    _, key, name, order = best
    return (key, order, f"this looks like a {name}" + ("" if order == list(corners) else " with its corners marked in another order") +
            f": try --chart {key} --corners " + " ".join(f"{y:g},{x:g}" for y, x in order))


def to_srgb(xyz):
    """Display colours of XYZ under the ACES white, clipped to the sRGB gamut."""
    rec709 = (np.array(((3.2404542, -1.5371385, -0.4985314), (-0.9692660, 1.8760108, 0.0415560),
                        (0.0556434, -0.2040259, 1.0572252))) @
              adaptation(ACES_WHITE, np.array((0.95047, 1, 1.08883)), BRADFORD))
    linear = np.clip(np.nan_to_num(xyz) @ rec709.T, 0, 1)
    return np.where(linear <= 0.0031308, 12.92 * linear, 1.055 * linear ** (1 / 2.4) - 0.055)


def overlay(path, image, outlines, gain):
    import OpenImageIO as oiio
    picture = to_srgb(image[:, :, :3] @ AP0_TO_XYZ.T * gain)
    line = max(1, round(max(image.shape) / 1500))
    for outline in outlines:
        for p, q in zip(outline, np.roll(outline, -1, 0)):
            steps = np.linspace(0, 1, int(np.abs(q - p).max()) + 2)[:, None]
            edge = np.round(p + steps * (q - p)).astype(int)
            for y, x in np.clip(edge, 0, np.array(picture.shape[:2]) - 1):
                picture[y:y + line, x:x + line] = (1, 0, 1)
    out = oiio.ImageOutput.create(str(path))
    if not out or not out.open(str(path), oiio.ImageSpec(picture.shape[1], picture.shape[0], 3, "uint8")):
        raise SystemExit(f"cannot write {path}")
    written = out.write_image((picture * 255 + 0.5).astype(np.uint8))
    if not out.close() or not written:
        raise SystemExit(f"cannot write {path}: {out.geterror()}")


def point(text):
    row, col = (float(v) for v in text.split(","))
    if not (math.isfinite(row) and math.isfinite(col)):
        raise argparse.ArgumentTypeError("expected finite ROW,COL")
    return row, col


def percentage(text):
    value = float(text)
    if not 0 < value <= 100:
        raise argparse.ArgumentTypeError("expected a percentage above 0 and up to 100")
    return value


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("image", type=Path, help="ACES EXR written by rawfuse")
    parser.add_argument("--corners", type=point, nargs=4, required=True, metavar="ROW,COL")
    parser.add_argument("--bend", type=point, default=(0, 0), metavar="ROWS,COLS",
                        help="how far a fisheye lens moved the middle of the chart from where straight lines between "
                             "the corners put it, as --bend=ROWS,COLS (default: 0,0)")
    parser.add_argument("--box", type=percentage, default=BOX, metavar="PERCENT",
                        help=f"width of the measured boxes in percent of the distance between patches (default: {BOX})")
    parser.add_argument("--chart", default="classic", metavar="classic|spydercheckr24|CSV",
                        help="built-in ColorChecker Classic or SpyderCheckr 24 colours, or a CSV of measured patch reflectances with "
                             "chart_row, chart_col and wavelength columns (default: classic)")
    parser.add_argument("--light", metavar="D55|3200K|CSV",
                        help="the light on the chart, for measured spectra (default: the image's illuminant, or D50)")
    parser.add_argument("--light-row", type=int, default=1, help="data row to use from a --light CSV (default: 1)")
    parser.add_argument("--lux", type=float, help="measured illuminance at the chart; prints --luminance-constant")
    parser.add_argument("--report", type=Path, help="rawfuse report or project of the Mac app (default: the one the image names)")
    parser.add_argument("--database", help="rawtoaces data folder with the CIE observer")
    parser.add_argument("--json", type=Path, help="also write the results as JSON")
    parser.add_argument("--overlay", type=Path, help="write a PNG or JPEG with the measured boxes")
    args = parser.parse_args()

    import OpenImageIO as oiio
    source = oiio.ImageInput.open(str(args.image))
    if not source:
        raise SystemExit(oiio.geterror())
    try:
        spec = source.spec()
        space = spec.getattribute("rawfuse:space")
        if space and space != "aces-ap0":
            raise SystemExit("the image is in camera colours; fuse it with --space aces")
        named = spec.getattribute("rawfuse:report")
        reports = [args.image.with_suffix(".project.json"), args.image.with_suffix(".json")]
        if isinstance(named, str) and named and Path(named).name == named:
            reports.insert(0, args.image.with_name(named))
        check_outputs(args, [args.report, *reports] if args.report else reports)
        channels = spec.channelnames
        if tuple(channels[:3]) != ("R", "G", "B"):
            raise SystemExit("expected a rawfuse image with R, G and B channels")
        image = source.read_image(0, 0, 0, 3, "float")
        flags = None
        if "flags" in channels:
            k = channels.index("flags")
            flags = source.read_image(0, 0, k, k + 1, "uint")
        if image is None or ("flags" in channels and flags is None):
            raise SystemExit(f"cannot read {args.image}: {source.geterror()}")
        if flags is not None:
            flags = flags[:, :, 0]
    finally:
        source.close()
    report = read_report(args.report, args.image, reports)
    if report.get("space", "aces-ap0") != "aces-ap0":
        raise SystemExit("the image is in camera colours; fuse it with --space aces")

    names, grid, reference, basis = references(args, report.get("matrix", {}).get("illuminant"))
    patches = measure(image, grid, args.corners, args.bend, args.box)
    result = evaluate(np.array([p[0] for p in patches]), reference, args.chart == "classic")

    print(f"reference: {basis}\n\n{'patch':18}{'reference L a b':>24}{'measured L a b':>24}{'dE00':>7}{'greys balanced':>16}  note")
    rows = []
    shown = to_srgb(reference), to_srgb(np.array([p[0] for p in patches]) @ AP0_TO_XYZ.T * result["gain"])
    for i, (name, (_, spread, _, (where, mask))) in enumerate(zip(names, patches)):
        notes = []
        if spread > 0.05:
            notes.append(f"uneven ({100 * spread:.0f}%)")
        if flags is not None and np.any(flags[where][mask] & 1):
            notes.append("clipped")
        rows.append({"patch": name, "reference_lab": result["target"][i].tolist(), "measured_lab": result["lab"][i].tolist(),
                     "reference_srgb": shown[0][i].tolist(), "measured_srgb": shown[1][i].tolist(),
                     "delta_e_2000": float(result["delta"][i]), "delta_e_2000_greys_balanced": float(result["balanced_delta"][i]),
                     "relative_spread": float(spread), "notes": notes})
        numbers = ["".join(f"{v:8.2f}" for v in result[k][i]) for k in ("target", "lab")]
        print(f"{name:18}{numbers[0]}{numbers[1]}{result['delta'][i]:7.2f}{result['balanced_delta'][i]:16.2f}  {', '.join(notes)}")
    summary = {}
    print()
    for key, label in (("delta", "as rendered"), ("balanced_delta", "with greys made neutral"),
                       ("clean_delta", "and glare removed")):
        d = result[key]
        if np.isnan(d).any():
            continue
        summary[label.replace(" ", "_")] = {"mean": float(d.mean()), "median": float(np.median(d)), "max": float(d.max())}
        print(f"dE00 {label:24} mean {d.mean():.2f}  median {np.median(d):.2f}  max {d.max():.2f} ({names[int(d.argmax())]})")
    print("remaining cast on greys: R x {:.4f}, B x {:.4f} would make them neutral".format(*result["cast"][[0, 2]]))
    multipliers = white_balance(report, np.array([p[0] for p in patches]), reference, result["neutral"])
    if multipliers is not None:
        print("for this light, fuse with --wb custom:" + ",".join(f"{v:.4f}" for v in multipliers))
    level = brightness(report, np.array([p[0] for p in patches]), reference, result["neutral"], result["glare_greys"])
    if level is not None:
        print(f"and with --normalize custom:{level:.4g}, which gives a surface that reflects all light the value 1")
    if result["glare"] is not None:
        share = 100 * float(result["glare"][1])
        print(f"glare on the chart: {share:.1f}% of a white surface" +
              (" (much: the chart mirrors a bright surface, so trust only the last dE00 line)" if share > 2 else ""))

    # Built-in colours only: a chart measured by its owner is known to be the right one.
    hint = args.chart in CHARTS and better_match(image, args.corners, args.bend, args.box, args.chart, result["balanced_delta"].mean()) or None
    if hint:
        print(f"\nwarning: {hint[2]}")

    constant = None
    if args.lux is not None:
        scale, f_number = report.get("exposure_reference"), report.get("reference_f_number")
        # Earlier reports only distinguished the f/1 fallback in their warnings.
        known = report.get("reference_f_number_known")
        if known is None and f_number == 1:
            known = not any("no f-number; assuming the reference aperture" in w for w in report.get("warnings", []))
        if known is False:
            raise SystemExit("--lux needs a known aperture; fuse the chart again with --f-number N")
        if not (math.isfinite(args.lux) and args.lux > 0 and scale and f_number):
            raise SystemExit("--lux needs a positive value and a rawfuse report that records the f-number")
        # A perfect diffuser under E lux has a luminance of E / pi. In this image it would have the
        # value 1 / gain, which is scale times its rate, and luminance = constant * N² * rate.
        constant = args.lux / math.pi * scale * result["gain"] / f_number ** 2
        print(f"\nluminance: pass --luminance-constant {constant:.4f} for this camera and lens (nominal 1.2)")
    if args.json:
        args.json.write_text(json.dumps({"reference": basis, "patches": rows, "summary": summary, "warning": hint and hint[2],
                                         "suggestion": hint and {"chart": hint[0], "corners": hint[1]},
                                         "grey_cast": result["cast"].tolist(),
                                         "white_balance": None if multipliers is None else multipliers.tolist(), "brightness": level,
                                         "glare": None if result["glare"] is None else result["glare"].tolist(), "luminance_constant": constant}, indent=2) + "\n")
    if args.overlay:
        overlay(args.overlay, image, [p[2] for p in patches], result["gain"])


if __name__ == "__main__":
    main()
