"""Checks tools/colorchecker.py against published ΔE pairs and a chart fused by rawfuse."""

import csv
import json
import math
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

try:
    import numpy as np
    import OpenImageIO
except ImportError:
    print("numpy and OpenImageIO are not installed")
    sys.exit(77)  # CTest's SKIP_RETURN_CODE

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))
import colorchecker as cc  # noqa: E402
from review import EXE, reference_ap0  # noqa: E402  (reads the executable from argv)
from synthetic import dng  # noqa: E402

NEUTRAL = (0.5, 1, 0.625)
PITCH, MARGIN = 24, 16


def tool(*args):
    return subprocess.run([sys.executable, str(ROOT / "tools" / "colorchecker.py"), *map(str, args)],
                          capture_output=True, text=True)


class ColorCheckerTests(unittest.TestCase):
    def setUp(self):
        self.scratch = tempfile.TemporaryDirectory(prefix="rawfuse-chart-")
        self.addCleanup(self.scratch.cleanup)
        self.folder = Path(self.scratch.name)

    def test_delta_e_matches_published_pairs(self):
        # Sharma, Wu and Dalal, "The CIEDE2000 color-difference formula" (2005), table 1.
        for first, second, expected in (
                ((50, 2.6772, -79.7751), (50, 0, -82.7485), 2.0425), ((50, -1, 2), (50, 0, 0), 2.3669),
                ((50, 2.49, -0.001), (50, -2.49, 0.0009), 7.1792), ((50, 2.49, -0.001), (50, -2.49, 0.0011), 7.2195),
                ((50, 2.5, 0), (73, 25, -18), 27.1492), ((50, 2.5, 0), (58, 24, 15), 19.4535),
                ((60.2574, -34.0099, 36.2677), (60.4626, -34.1751, 39.4387), 1.2644),
                ((22.7233, 20.0904, -46.6940), (23.0331, 14.9730, -42.5619), 2.0373),
                ((2.0776, 0.0795, -1.1350), (0.9033, -0.0636, -0.5514), 0.9082)):
            self.assertAlmostEqual(float(cc.delta_e_2000(first, second)), expected, places=4)

    def test_named_lights_have_their_published_whites(self):
        for name, xy in (("D50", (0.34567, 0.35850)), ("D65", (0.31272, 0.32903)), ("2856K", (0.44757, 0.40745))):
            try:
                xyz = cc.observer(None).T @ cc.light_spectrum(name, 1)
            except SystemExit:
                self.skipTest("no rawtoaces database")
            for value, expected in zip(xyz[:2] / xyz.sum(), xy):
                self.assertAlmostEqual(value, expected, places=3)

    def chart(self, reference, grid, *args, cast=(1, 1, 1), bow=0, aperture=(11, 5)):
        """Fuses a synthetic photograph of patches with the given XYZ, its middle bow pixels too low."""
        to_ap0 = np.array([reference_ap0(e, NEUTRAL) for e in np.eye(3)]).T
        raw = (0.6 * reference @ np.linalg.inv(cc.AP0_TO_XYZ).T) @ np.linalg.inv(to_ap0).T * cast
        rows, cols = grid
        frame, output = self.folder / "chart.dng", self.folder / "chart.exr"
        spans = [(n - 1) * PITCH / 2 for n in grid]
        middle = [MARGIN + n * PITCH / 2 for n in grid]

        def straight(y, x):
            row = y
            for _ in range(20 if bow else 0):
                away = ((row - middle[0]) ** 2 + (x - middle[1]) ** 2) / (spans[0] ** 2 + spans[1] ** 2)
                row = y - bow * (1 - away)
            return int(row)
        dng(frame, (1, 1), lambda y, x, c: float(raw[min(max(straight(y, x) - MARGIN, 0) // PITCH, rows - 1) * cols +
                                                     min(max(x - MARGIN, 0) // PITCH, cols - 1)][c]),
            neutral=tuple((round(n * 1000), 1000) for n in NEUTRAL), aperture=aperture,
            width=cols * PITCH + 2 * MARGIN, height=rows * PITCH + 2 * MARGIN)
        done = subprocess.run([EXE, "--threads", "2", "--matrix", "metadata", "-o", str(output), str(frame), *args],
                              capture_output=True, text=True)
        self.assertEqual(done.returncode, 0, done.stderr)
        first, bottom, right = (MARGIN + PITCH // 2, MARGIN + rows * PITCH - PITCH // 2,
                                MARGIN + cols * PITCH - PITCH // 2)
        return output, [f"{first},{first}", f"{first},{right}", f"{bottom},{right}", f"{bottom},{first}"]

    def check(self, *args):
        report = self.folder / "result.json"
        done = tool(*args, "--json", report)
        self.assertEqual(done.returncode, 0, done.stderr)
        return json.loads(report.read_text())

    def test_perfect_chart_measures_zero_and_finds_the_luminance(self):
        reference = cc.lab_to_xyz(np.array([p[1:] for p in cc.CLASSIC]), cc.D50) @ \
            cc.adaptation(cc.D50, cc.ACES_WHITE, cc.BRADFORD).T
        image, corners = self.chart(reference, (4, 6))
        picture = self.folder / "overlay.png"
        result = self.check(image, "--corners", *corners, "--lux", 1000, "--overlay", picture)
        self.assertLess(result["summary"]["as_rendered"]["max"], 0.05)
        self.assertTrue(picture.is_file())
        # The white diffuser was written at a rate of 0.6, at f/2.2 and ISO 100.
        self.assertAlmostEqual(result["luminance_constant"], 1000 / math.pi / 0.6 / 2.2 ** 2, delta=0.05)

        # The Mac app keeps the report in its project instead.
        report = image.with_suffix(".json")
        project = {"groups": [], "result": {**json.loads(report.read_text()), "file": image.name}}
        image.with_suffix(".project.json").write_text(json.dumps(project))
        report.unlink()
        again = self.check(image, "--corners", *corners, "--lux", 1000)
        self.assertEqual(again["luminance_constant"], result["luminance_constant"])

        # Turned by 180 degrees, the same corners name other patches.
        wrong = self.check(image, "--corners", *corners[2:], *corners[:2])
        self.assertGreater(wrong["summary"]["as_rendered"]["mean"], 10)

    def test_lux_requires_a_known_aperture(self):
        reference = cc.built_in("classic")
        image, corners = self.chart(reference, (4, 6), aperture=(0, 1))
        self.assertIsNotNone(self.check(image, "--corners", *corners)["brightness"])
        done = tool(image, "--corners", *corners, "--lux", 1000)
        self.assertNotEqual(done.returncode, 0)
        self.assertIn("--f-number", done.stderr)
        report = image.with_suffix(".json")
        legacy = json.loads(report.read_text())
        self.assertFalse(legacy.pop("reference_f_number_known"))
        report.write_text(json.dumps(legacy))
        self.assertIn("--f-number", tool(image, "--corners", *corners, "--lux", 1000).stderr)
        for aperture, options, expected in (((1, 1), (), 1), ((0, 1), ("--f-number", "4"), 4)):
            image, corners = self.chart(reference, (4, 6), "--force", *options, aperture=aperture)
            result = self.check(image, "--corners", *corners, "--lux", 1000)
            self.assertAlmostEqual(result["luminance_constant"], 1000 / math.pi / 0.6 / expected ** 2, delta=0.2)

    def test_spydercheckr_and_a_mistaken_chart(self):
        image, corners = self.chart(cc.built_in("spydercheckr24"), (6, 4))
        result = self.check(image, "--corners", *corners, "--chart", "spydercheckr24")
        # Flat patches without noise show the rounding to half floats.
        self.assertLess(result["summary"]["as_rendered"]["max"], 0.1)
        self.assertIsNone(result["warning"])
        # Taken for the other chart, or marked from another corner, it is recognized.
        wrong = self.check(image, "--corners", *corners)
        self.assertIn("SpyderCheckr 24", wrong["warning"])
        turned = self.check(image, "--corners", *corners[2:], *corners[:2], "--chart", "spydercheckr24")
        self.assertIn("another order", turned["warning"])
        self.assertEqual(turned["suggestion"]["chart"], "spydercheckr24")
        fixed = [f"{y},{x}" for y, x in turned["suggestion"]["corners"]]
        self.assertLess(self.check(image, "--corners", *fixed, "--chart", "spydercheckr24")["summary"]
                        ["as_rendered"]["max"], 0.1)

    def test_bend_follows_a_bowed_chart(self):
        image, corners = self.chart(cc.built_in("spydercheckr24"), (6, 4), bow=10)
        args = image, "--corners", *corners, "--chart", "spydercheckr24"
        straight = self.check(*args)
        self.assertTrue(any(p["notes"] for p in straight["patches"]))
        bent = self.check(*args, "--bend=10,0")
        self.assertLess(bent["summary"]["as_rendered"]["max"], 0.1)
        self.assertFalse(any(p["notes"] for p in bent["patches"]))
        # Marked from another corner, the suggestion still knows about the bend.
        turned = self.check(image, "--corners", *corners[2:], *corners[:2], "--chart", "spydercheckr24", "--bend=10,0")
        self.assertIn("another order", turned["warning"])
        # The app draws the boxes itself: mac/tests/main.swift expects the same numbers.
        marks = [(60, 80), (50, 500), (340, 520), (300, 60)]
        outlines = np.array(cc.patch_outlines(marks, (4, 6), (24, -10)))
        np.testing.assert_allclose(outlines[9], ((143.370, 287.198), (142.372, 323.051), (178.296, 322.851), (178.781, 286.564)), atol=1e-3)
        np.testing.assert_allclose(outlines[23], ((321.334, 494.789), (319.173, 541.441), (358.939, 546.138), (360.319, 498.808)), atol=1e-3)
        self.assertAlmostEqual(outlines.sum(), 45201.793, delta=1e-2)
        larger = cc.patch_outlines(marks, (4, 6), (24, -10), 65)[9]
        np.testing.assert_allclose(larger, ((132.462, 276.596), (130.588, 334.645), (189.235, 334.548), (189.753, 275.353)), atol=1e-3)
        # The middle moves by the bend, the corners not at all.
        straight, bowed = (np.array(cc.patch_outlines(marks, (3, 3), bend)).mean(1) for bend in ((0, 0), (24, -10)))
        np.testing.assert_allclose((bowed - straight)[4], (24, -10), atol=1.5)
        np.testing.assert_allclose((bowed - straight)[[0, 2, 6, 8]], 0, atol=1.5)

    def test_boxes_are_shaped_like_the_patches(self):
        # A chart turned and seen at an angle: every pixel knows its place on the chart.
        rows, cols, marks = 4, 6, [(60, 200), (190, 520), (330, 400), (240, 60)]
        ideal = np.array(((0, 0), (0, 5), (3, 5), (3, 0)), float)
        a = [line for (r, c), (y, x) in zip(ideal, marks) for line in
             ((y, x, 1, 0, 0, 0, -r * y, -r * x), (0, 0, 0, y, x, 1, -c * y, -c * x))]
        back = np.append(np.linalg.solve(a, ideal.ravel()), 1).reshape(3, 3)
        y, x = np.mgrid[:400, :600]
        place = np.tensordot(back, np.stack((y, x, np.ones_like(y))), 1)
        image = np.stack((place[0] / place[2], place[1] / place[2], np.ones_like(y)), 2)
        patches = cc.measure(image, (rows, cols), marks)
        for i, (_, _, _, (where, mask)) in enumerate(patches):
            away = np.abs(image[where][:, :, :2] - divmod(i, cols)).max(2)
            self.assertTrue(np.all((away <= 0.2 + 1e-9) == mask), f"patch {i}")
            self.assertGreater(mask.sum(), 100)
        for i, (_, _, _, (where, mask)) in enumerate(cc.measure(image, (rows, cols), marks, box=70)):
            away = np.abs(image[where][:, :, :2] - divmod(i, cols)).max(2)
            self.assertTrue(np.all((away <= 0.35 + 1e-9) == mask), f"patch {i}, larger")
        with self.assertRaises(SystemExit):
            cc.measure(image[:, :510], (rows, cols), marks)

    def test_chart_corners_cannot_cross(self):
        # All 24 boxes can land inside the image even when the grid folds over itself.
        crossed = [(1000, 1000), (1000, 1120), (1120, 1000), (1150, 1120)]
        with self.assertRaisesRegex(SystemExit, "corners"):
            cc.patch_outlines(crossed, (4, 6))
        # Either winding is valid. The marks must go around the perimeter.
        for order in ([0, 1, 3, 2], [0, 2, 3, 1]):
            self.assertEqual(len(cc.patch_outlines([crossed[i] for i in order], (4, 6))), 24)

    def test_full_size_boxes_can_reach_image_edges(self):
        image = np.ones((96, 144, 3))
        corners = [(11.5, 11.5), (11.5, 131.5), (83.5, 131.5), (83.5, 11.5)]
        patches = cc.measure(image, (4, 6), corners, box=100)
        self.assertEqual([mask.sum() for _, _, _, (_, mask) in patches], [24 * 24] * 24)
        with self.assertRaisesRegex(SystemExit, "outside"):
            cc.measure(image[:, 1:], (4, 6), corners, box=100)

    def test_box_size(self):
        image, corners = self.chart(cc.built_in("spydercheckr24"), (6, 4), bow=6)
        args = image, "--corners", *corners, "--chart", "spydercheckr24"
        uneven = [any(p["notes"] for p in self.check(*args, "--box", size)["patches"]) for size in (40, 95)]
        self.assertEqual(uneven, [False, True])  # Only the large boxes reach over the bowed edges
        for size, message in ((1, "only a few pixels wide"), (0, "above 0"), (101, "up to 100"), ("nan", "above 0")):
            done = tool(*args, "--box", size)
            self.assertNotEqual(done.returncode, 0)
            self.assertIn(message, done.stderr)

    def test_glare_is_measured_and_removed(self):
        reference = cc.built_in("classic")
        image, corners = self.chart(reference + 0.05 * cc.ACES_WHITE, (4, 6))
        result = self.check(image, "--corners", *corners)
        for value in result["glare"]:
            self.assertAlmostEqual(value, 0.05, delta=0.002)
        self.assertGreater(result["summary"]["with_greys_made_neutral"]["mean"], 2)
        self.assertLess(result["summary"]["and_glare_removed"]["max"], 0.1)

    def test_glare_does_not_depend_on_how_dark_black_looks(self):
        names, reference = [p[0] for p in cc.SPYDER24], cc.built_in("spydercheckr24")
        photographed = reference.copy()
        photographed[names.index("card black")] *= 0.75  # Seen from another angle than the spectrometer's
        image, corners = self.chart(photographed + 0.02 * cc.ACES_WHITE, (6, 4))
        for value in self.check(image, "--corners", *corners, "--chart", "spydercheckr24")["glare"]:
            self.assertAlmostEqual(value, 0.02, delta=0.002)
        # Without another dark grey, black is still better than no estimate.
        few = [names.index(n) for n in ("card white", "40% grey", "60% grey", "card black", "primary red", "aqua")]
        found = cc.evaluate((reference[few] + 0.02 * cc.ACES_WHITE) @ np.linalg.inv(cc.AP0_TO_XYZ).T, reference[few], False)
        for value in found["glare"]:
            self.assertAlmostEqual(value, 0.02, delta=0.001)

    def test_measured_spydercheckr_file_matches_the_built_in_one(self):
        args = type("Args", (), {"chart": str(ROOT / "charts" / "spydercheckr24-measured.csv"), "light": "D50",
                                 "light_row": 1, "database": None})
        try:
            names, grid, reference, _ = cc.references(args, None)
        except SystemExit:
            self.skipTest("no rawtoaces database")
        self.assertEqual((names, grid), ([p[0] for p in cc.SPYDER24], (6, 4)))
        self.assertLess(cc.delta_e_2000(cc.lab(reference, cc.ACES_WHITE),
                                        cc.lab(cc.built_in("spydercheckr24"), cc.ACES_WHITE)).max(), 0.5)

    def test_suggested_white_balance_makes_the_greys_neutral(self):
        reference = cc.built_in("classic")
        image, corners = self.chart(reference, (4, 6), cast=(1.1, 1, 1))
        balance = self.check(image, "--corners", *corners)["white_balance"]
        image, corners = self.chart(reference, (4, 6), "--wb", "custom:" + ",".join(map(str, balance)), "--force",
                                    cast=(1.1, 1, 1))
        result = self.check(image, "--corners", *corners)
        for value in result["grey_cast"]:
            self.assertAlmostEqual(value, 1, delta=0.002)

    def test_brightness_gives_patches_their_reflectance(self):
        # Neither glare nor the white balance of the measured image may change the number.
        reference, numbers = cc.built_in("spydercheckr24"), []
        for glare, args in ((0, ()), (0.04, ()), (0.04, ("--wb", "custom:1,1,1"))):
            image, corners = self.chart(reference + glare * cc.ACES_WHITE, (6, 4), "--force", *args)
            numbers.append(self.check(image, "--corners", *corners, "--chart", "spydercheckr24")["brightness"])
        for number in numbers:
            self.assertAlmostEqual(number / (1 / 0.6 / 2.2 ** 2), 1, delta=0.003)
        image, corners = self.chart(reference, (6, 4), "--force", "--normalize", f"custom:{numbers[1]}")
        grid = [[float(v) for v in c.split(",")] for c in corners]
        values = np.array([p[0] for p in cc.measure(OpenImageIO.ImageBuf(str(image)).get_pixels("float"), (6, 4), grid)])
        grey = [p[0] for p in cc.SPYDER24].index("60% grey")
        self.assertAlmostEqual((values @ cc.AP0_TO_XYZ.T)[grey, 1] / reference[grey, 1], 1, delta=0.004)
        # Without a dark grey the glare is unknown, but the greys still set the number.
        report = json.loads(image.with_suffix(".json").read_text())
        wanted = reference @ np.linalg.inv(cc.AP0_TO_XYZ).T
        neutral = np.arange(len(reference)) == grey
        self.assertAlmostEqual(cc.brightness(report, 2 * wanted, reference, neutral, None), numbers[1] / 2, delta=1e-6)
        self.assertIsNone(cc.brightness({}, wanted, reference, neutral, None))

    def test_cast_is_separated_from_the_matrix(self):
        reference = cc.lab_to_xyz(np.array([p[1:] for p in cc.CLASSIC]), cc.D50) @ \
            cc.adaptation(cc.D50, cc.ACES_WHITE, cc.BRADFORD).T
        image, corners = self.chart(reference, (4, 6), cast=(1.1, 1, 1))
        result = self.check(image, "--corners", *corners)["summary"]
        self.assertGreater(result["as_rendered"]["mean"], 2)
        self.assertLess(result["with_greys_made_neutral"]["mean"], 0.5 * result["as_rendered"]["mean"])

    def test_measured_spectra_and_light(self):
        # Flat greys and two sloped patches in a 3 x 2 chart, in percent.
        nm = [380 + 10 * k for k in range(36)]
        patches = [[level] * 36 for level in (90, 50, 20, 10)] + [[10 + 2 * k for k in range(36)], [80 - 2 * k for k in range(36)]]
        chart = self.folder / "spectra.csv"
        with chart.open("w", newline="") as file:
            writer = csv.writer(file)
            writer.writerow(["patch_name", "chart_row", "chart_col", *nm])
            for i, values in enumerate(patches):
                writer.writerow([f"p{i}", i // 2, i % 2, *values])
        light = self.folder / "light.csv"
        with light.open("w", newline="") as file:
            writer = csv.writer(file)
            writer.writerow(["name", *nm])
            writer.writerow(["other", *[1] * 36])
            writer.writerow(["lamp", *[1 + k / 5 for k in range(36)]])
        try:
            observer = cc.observer(None)[:351]
        except SystemExit:
            self.skipTest("no rawtoaces database")
        lamp = np.interp(np.arange(380, 731), nm, [1 + k / 5 for k in range(36)])
        weight = observer * lamp[:, None]
        xyz = np.array([np.interp(np.arange(380, 731), nm, p) / 100 for p in patches]) @ weight / weight[:, 1].sum()
        white = weight.sum(0) / weight[:, 1].sum()
        reference = xyz @ cc.adaptation(white, cc.ACES_WHITE, cc.CAT02).T
        image, corners = self.chart(reference, (3, 2))
        good = self.check(image, "--corners", *corners, "--chart", chart, "--light", light, "--light-row", 2)
        self.assertLess(good["summary"]["as_rendered"]["max"], 0.05)
        other = self.check(image, "--corners", *corners, "--chart", chart, "--light", light)
        self.assertGreater(other["summary"]["as_rendered"]["max"], 0.2)

    def test_outputs_cannot_replace_inputs_or_each_other(self):
        image, corners = self.chart(cc.built_in("classic"), (4, 6), "--flags")
        report = image.with_suffix(".json")
        linked = self.folder / "linked.json"
        linked.symlink_to(report)
        alternative = self.folder / "alternative.json"
        alternative.write_bytes(report.read_bytes())
        original = image.read_bytes(), report.read_bytes()
        same = self.folder / "same.png"
        for outputs in (("--json", report), ("--json", linked), ("--overlay", image),
                        ("--report", alternative, "--json", report),
                        ("--json", same, "--overlay", same)):
            done = tool(image, "--corners", *corners, *outputs)
            self.assertNotEqual(done.returncode, 0)
            self.assertIn("separate output", done.stderr)
            self.assertEqual((image.read_bytes(), report.read_bytes()), original)
            self.assertFalse(same.exists())

    def test_camera_exr_without_report_is_refused(self):
        image, corners = self.chart(cc.built_in("classic"), (4, 6), "--space", "camera")
        image.with_suffix(".json").unlink()
        done = tool(image, "--corners", *corners)
        self.assertNotEqual(done.returncode, 0)
        self.assertIn("--space aces", done.stderr)

    def test_zero_grey_does_not_produce_nan_results(self):
        reference = cc.built_in("classic")
        measured = reference @ np.linalg.inv(cc.AP0_TO_XYZ).T
        measured[18] = 0
        with self.assertRaisesRegex(SystemExit, "grey patch"):
            cc.evaluate(measured, reference)

    def test_invalid_spectra_are_rejected_before_calibration(self):
        path = self.folder / "bad.csv"
        args = type("Args", (), {"chart": str(path)})
        for value, message in (("nan", "finite"), ("", "needs a number"), ("1", "fill a grid")):
            path.write_text("chart_row,chart_col,400,410,420,430,440,450,460,470,480,490\n"
                            f"99,99,1,1,1,1,1,1,1,1,1,{value}\n")
            with self.assertRaisesRegex(SystemExit, message):
                cc.references(args, None)

    def test_bad_input_is_refused(self):
        image, corners = self.chart(np.tile(cc.ACES_WHITE * 0.5, (24, 1)), (4, 6))
        invalid = self.folder / "invalid.json"
        invalid.write_text("{}")
        for args, message in ((("--corners", *corners[:3], "5000,5000"), "outside the image"),
                              (("--corners", *[corners[0]] * 4), "four different points"),
                              (("--corners", *corners[:3], "nan,1"), "finite ROW,COL"),
                              (("--corners", *corners, "--lux", "inf"), "positive value"),
                              (("--corners", *corners, "--report", self.folder / "missing.json"), "--report"),
                              (("--corners", *corners, "--report", invalid), "--report"),
                              (("--corners", *corners, "--chart", image), "")):
            done = tool(image, *args)
            self.assertNotEqual(done.returncode, 0)
            self.assertIn(message, done.stderr)


if __name__ == "__main__":
    unittest.main()
