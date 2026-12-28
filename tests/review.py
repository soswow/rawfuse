"""Regressions found during the full pipeline review; no external Python packages."""

import calendar
import json
import itertools
import math
import os
from pathlib import Path
import random
import struct
import subprocess
import sys
import tempfile
import unittest

from synthetic import BLACK, SIZE, WHITE, close, dng, opcode, read_exr


EXE = str(Path(sys.argv.pop(1)).resolve())


def textured_scene(seed=7):
    """Smooth random texture around 0.1, down to a 12-site wavelength, as lens blur
    leaves it. Finer detail, near the quad grid's limit, biases a measured shift by
    a few hundredths of a site."""
    rng = random.Random(seed)
    waves = [(rng.uniform(0, 2 * math.pi), rng.uniform(12, 48), rng.uniform(0, math.pi), rng.uniform(0.3, 1))
             for _ in range(12)]
    norm = sum(w[3] for w in waves)

    def scene(y, x):
        texture = sum(a * math.sin(2 * math.pi * (x * math.cos(t) + y * math.sin(t)) / l + p)
                      for p, l, t, a in waves) / norm
        return 0.1 * (1 + 0.8 * texture)
    return scene


class ReviewBase(unittest.TestCase):
    def setUp(self):
        self.scratch = tempfile.TemporaryDirectory(prefix="rawfuse-review-")
        self.addCleanup(self.scratch.cleanup)
        self.folder = Path(self.scratch.name)

    def fuse(self, name, *args, error=None):
        output = self.folder / (name + ".exr")
        result = subprocess.run([EXE, "--threads", "3", "--space", "camera",
                                 "--clip-dilate", "0", "-o", str(output), *map(str, args)],
                                capture_output=True, text=True)
        if error:
            self.assertEqual(result.returncode, 2, result.stderr)
            self.assertIn(error, result.stderr)
            self.assertFalse(output.exists())
            self.assertFalse(output.with_suffix(".json").exists())
            return
        self.assertEqual(result.returncode, 0, result.stderr)
        return json.loads(output.with_suffix(".json").read_text()), read_exr(output)[1]


class ReviewTests(ReviewBase):
    def test_odd_active_area_preserves_grid_and_black_levels(self):
        # DNG CFA and black patterns start at ActiveArea, including odd margins.
        for cfa in ((0, 1, 1, 2), (2, 1, 1, 0), (1, 0, 2, 1), (1, 2, 0, 1)):
            with self.subTest(cfa=cfa):
                frame = self.folder / "crop.dng"
                dng(frame, (1, 10), lambda y, x, c: (0.2, 0.4, 0.6)[c],
                    active=(3, 5, 125, 123), cfa=cfa, black_pattern=(4000, 4100, 4200, 4300),
                    black_rows=[y % 3 for y in range(122)], black_cols=[x % 5 for x in range(118)])
                report, rgb = self.fuse("crop", frame, "--force")
                self.assertEqual((report["width"], report["height"]), (118, 122))
                self.assertEqual(report["cfa"], "".join("RGB"[c] for c in cfa))
                self.assertFalse(any("disagrees with LibRaw" in w for w in report["warnings"]))
                for c, expected in zip("RGB", (0.2, 0.4, 0.6)):
                    for i in (0, 1000, 118 * 122 - 1):
                        close(rgb[c][i], expected)

    def test_repaired_group_provenance(self):
        frame = self.folder / "filtered.dng"
        dng(frame, (1, 10), lambda y, x, c: 0.2,
            bad=opcode(5, struct.pack(">5I", 0, 1, 0, 10, 10)))
        manifest = self.folder / "groups.json"
        manifest.write_text(json.dumps({"groups": [{"name": "filter", "frames": [frame.name], "ev": 1}]}))
        matrix = self.folder / "red.txt"
        matrix.write_text("1 0 0\n1 0 0\n1 0 0\n")
        _, rgb = self.fuse("repaired", "--groups", manifest, "--aux", "--space", "aces",
                           "--wb", "custom:1,1,1", "--matrix", "custom:" + str(matrix))
        i = 10 * SIZE + 10
        close(rgb["R"][i], 0.4)
        self.assertEqual(rgb["source"][i], 1)
        self.assertEqual(rgb["flags"][i] & (2 | 8 | 16), 2 | 8 | 16)

        # Donors on opposite sides of a group boundary produce mixed provenance.
        other = self.folder / "other.dng"
        dng(other, (1, 10), lambda y, x, c: 0.4,
            bad=opcode(5, struct.pack(">5I", 0, 1, 0, 10, 10)))
        mask = self.folder / "right.pgm"
        mask.write_bytes(f"P5\n{SIZE} {SIZE}\n255\n".encode() +
                         (bytes(11) + bytes([255]) * (SIZE - 11)) * SIZE)
        groups = json.loads(manifest.read_text())
        groups["groups"].append({"name": "other", "frames": [other.name], "contribution_mask": mask.name})
        manifest.write_text(json.dumps(groups))
        _, rgb = self.fuse("mixed", "--groups", manifest, "--aux", "--space", "aces",
                           "--wb", "custom:1,1,1", "--matrix", "custom:" + str(matrix))
        close(rgb["R"][i], 0.4)
        self.assertEqual(rgb["source"][i], 65535)

    def test_cropped_gain_map_and_defect_coordinates(self):
        frame = self.folder / "crop.dng"
        height, width = 122, 118
        gain = struct.pack(">10I4dI4f", 0, 0, height, width, 0, 1, 1, 1, 2, 2,
                           1 - 1 / height, 1 - 1 / width, 0.5 / height, 0.5 / width, 1, 1, 2, 3, 4)
        dng(frame, (1, 10), lambda y, x, c: 0.4 / (1 + 2 * (y - 3) / (height - 1) +
                                                                 (x - 5) / (width - 1)),
            active=(3, 5, 125, 123), gains=opcode(9, gain),
            bad=opcode(5, struct.pack(">5I", 0, 1, 0, 13, 15)))
        _, rgb = self.fuse("gain", frame, "--aux")
        self.assertEqual(rgb["flags"][10 * width + 10] & (8 | 16), 8 | 16)
        for c in "RGB":
            for i in (0, 10 * width + 10, height * width - 1):
                close(rgb[c][i], 0.4)

    def test_dng_plane_order(self):
        frame = self.folder / "bgr.dng"
        dng(frame, (1, 10), lambda y, x, c: (0.2, 0.4, 0.6)[c], plane_colours=(2, 1, 0),
            noise=(0.003, 0.00003, 0.002, 0.00002, 0.001, 0.00001))
        # Explicit frame WB exercises the metadata-to-RGB mapping independently
        # of rawtoaces' own metadata WB reader.
        report, rgb = self.fuse("bgr", frame, "--wb", "frame:1")
        # CFAPattern holds colour codes, independent of CFAPlaneColor.
        self.assertEqual(report["cfa"], "RGGB")
        for c, expected in zip("RGB", (0.2, 0.4, 0.6)):
            close(rgb[c][1000], expected)
        for actual, expected in zip(report["white_balance"]["multipliers"], (2, 1, 1.6)):
            close(actual, expected)
        for c, expected in zip("RGB", (0.001, 0.002, 0.003)):
            close(report["noise_profile"]["planes"][c]["S"], expected)

        # Encoding the same physical camera with different plane indices must
        # leave AP0, custom transforms and reported RGB WB unchanged.
        matrix = self.folder / "identity.txt"
        matrix.write_text("1 0 0\n0 1 0\n0 0 1\n")
        expected = {}
        for planes in itertools.permutations((0, 1, 2)):
            dng(frame, (1, 10), lambda y, x, c: (0.2, 0.4, 0.6)[c], plane_colours=planes,
                cfa=(1, 2, 0, 1))
            if planes != (0, 1, 2):
                self.fuse("unsupported-adobe", frame, "--space", "aces", "--matrix", "adobe",
                          error="Adobe matrix mode requires RGB DNG plane order")
            for method in ("metadata", "auto", "custom:" + str(matrix)):
                for wb in ("reference", "frame:1", "custom:3,1,2"):
                    with self.subTest(planes=planes, matrix=method, wb=wb):
                        report, rgb = self.fuse("plane-aces", frame, "--space", "aces", "--force",
                                               "--wb", wb, "--matrix", method)
                        self.assertEqual(report["cfa"], "GBRG")
                        values = report["white_balance"]["multipliers"] + [rgb[c][1000] for c in "RGB"]
                        key = method, wb
                        if key not in expected:
                            expected[key] = values
                        for actual, reference in zip(values, expected[key]):
                            close(actual, reference, 2e-5)

    def test_neutral_highlight_provenance(self):
        base, nd = self.folder / "base.dng", self.folder / "nd.dng"
        dng(base, (1, 10), lambda y, x, c: 1 if c == 0 else 0.2)
        dng(nd, (1, 10), lambda y, x, c: 0.4)
        mask = self.folder / "nonred.pgm"
        mask.write_bytes(f"P5\n{SIZE} {SIZE}\n255\n".encode() +
                         bytes(0 if y % 2 == x % 2 == 0 else 255
                               for y in range(SIZE) for x in range(SIZE)))
        manifest = self.folder / "groups.json"
        manifest.write_text(json.dumps({"groups": [
            {"name": "base", "frames": [base.name]},
            {"name": "nd", "frames": [nd.name], "ev": 1, "valid_mask": mask.name,
             "contribution_mask": mask.name}]}))
        matrix = self.folder / "red.txt"
        matrix.write_text("1 0 0\n1 0 0\n1 0 0\n")
        _, rgb = self.fuse("highlight", "--groups", manifest, "--aux", "--space", "aces",
                           "--wb", "custom:1,2,1", "--matrix", "custom:" + str(matrix))
        i = 10 * SIZE + 10
        close(rgb["R"][i], 0.8)  # Custom WB 1,2,1 is applied as 0.5,1,0.5
        self.assertEqual(rgb["source"][i], 65535)
        self.assertEqual(rgb["flags"][i] & (1 | 2), 1 | 2)

    def test_reconstructed_highlights_take_the_rim_colour(self):
        # A disc clips R and G but not B. Its colour comes from the unclipped rim
        # and its level from B, so the bounds do not decide the colour.
        frame = self.folder / "disc.dng"
        colour = (0.6, 0.4, 0.1)
        # A lens-blurred profile: quads straddling a hard step would mix colours.
        dng(frame, (1, 10), lambda y, x, c: colour[c] * (1 + 3 / (1 + (math.hypot(y - 64, x - 64) / 10) ** 2)))
        for demosaic in ("bilinear", "splat"):
            with self.subTest(demosaic=demosaic):
                report, rgb = self.fuse("disc-" + demosaic, frame, "--aux", "--wb", "custom:1,1,1", "--demosaic", demosaic)
                i = 64 * SIZE + 64
                close(rgb["R"][i] / rgb["B"][i], 6, 0.03)
                close(rgb["G"][i] / rgb["B"][i], 4, 0.03)
                self.assertEqual(rgb["flags"][i] & (1 | 512), 1 | 512)
                self.assertGreater(report["merge"]["reconstructed_fraction"], 0)

                # The old neutral mode raises G to the R bound and stays available.
                _, rgb = self.fuse("disc-neutral-" + demosaic, frame, "--aux", "--wb", "custom:1,1,1", "--highlights", "neutral",
                                   "--demosaic", demosaic)
                close(rgb["R"][i], rgb["G"][i])
                self.assertEqual(rgb["flags"][i] & 512, 0)

    def test_steep_edges_keep_their_hue(self):
        # A small bright disc whose brightness falls about tenfold per site at
        # the rim, like the sun. A straight average of the neighbours is
        # dominated by the bright side and gives each site the wrong hue.
        frame = self.folder / "sun.dng"
        colour = (1.0, 0.6, 0.25)
        def level(r):
            return 0.008 * 100 ** (1 / (1 + math.exp((r - 12) / 0.7)))
        # Low noise like a real sensor: log-space estimates need 8 σ everywhere in the window.
        dng(frame, (1, 10), lambda y, x, c: colour[c] * level(math.hypot(y - 64.3, x - 63.6)),
            noise=(1e-5, 6e-9))
        true = (math.log(colour[0] / colour[1]), math.log(colour[2] / colour[1]))

        def hue_errors(rgb, pixels):
            return [max(abs(math.log(rgb["R"][i] / rgb["G"][i]) - true[0]),
                        abs(math.log(rgb["B"][i] / rgb["G"][i]) - true[1])) for i in pixels]

        report, rgb = self.fuse("sun", frame, "--aux", "--wb", "custom:1,1,1")
        steep = [i for i in range(SIZE * SIZE) if rgb["flags"][i] & 1024]
        self.assertGreater(len(steep), 40)
        self.assertEqual(report["edges"]["pixels"], len(steep))
        ratio = hue_errors(rgb, steep)

        linear_report, linear = self.fuse("sun-linear", frame, "--aux", "--wb", "custom:1,1,1", "--edges", "linear")
        self.assertEqual(linear_report["edges"]["pixels"], 0)
        self.assertFalse(any(linear["flags"][i] & 1024 for i in range(SIZE * SIZE)))
        straight = hue_errors(linear, steep)
        # Hue error in log units: about 0.02 median and 0.25 at worst (inside the
        # blend ramp) against about 0.4 and 0.95 for the straight average.
        median = lambda values: sorted(values)[len(values) // 2]
        self.assertLess(median(ratio), 0.05)
        self.assertLess(max(ratio), 0.35)
        self.assertGreater(median(straight), 0.3)
        self.assertGreater(max(straight), 0.8)
        # Away from the rim both modes are the same demosaic.
        for i in (64 * SIZE + 64, 10 * SIZE + 10):
            self.assertEqual(rgb["flags"][i] & 1024, 0)
            for c in "RGB":
                self.assertEqual(rgb[c][i], linear[c][i])

    def seam(self, frame, name, selected, *args):
        # A second group with identical data that replaces only `selected` sites:
        # values stay the same, provenance must follow what each estimate read.
        copy = self.folder / ("copy-" + frame.name)
        copy.write_bytes(frame.read_bytes())
        mask = self.folder / (name + ".pgm")
        mask.write_bytes(f"P5\n{SIZE} {SIZE}\n255\n".encode() +
                         bytes(255 if selected(y, x) else 0 for y in range(SIZE) for x in range(SIZE)))
        manifest = self.folder / (name + "-groups.json")
        manifest.write_text(json.dumps({"groups": [
            {"name": "first", "frames": [frame.name]},
            {"name": "second", "frames": [copy.name], "contribution_mask": mask.name, "match": "none"}]}))
        return self.fuse(name, "--groups", manifest, "--aux", *args)

    def test_edge_estimate_sources_include_every_site_it_read(self):
        frame = self.folder / "sun.dng"
        colour = (1.0, 0.6, 0.25)
        level = lambda r: 0.008 * 100 ** (1 / (1 + math.exp((r - 12) / 0.7)))
        dng(frame, (1, 10), lambda y, x, c: colour[c] * level(math.hypot(y - 64.3, x - 63.6)),
            noise=(1e-5, 6e-9))
        column = 52  # The disc's left rim
        _, rgb = self.seam(frame, "edge-seam", lambda y, x: x == column, "--wb", "custom:1,1,1")
        # Bilinear taps reach one column; the log-space estimate reads two or three.
        beside = [y * SIZE + column + 2 for y in range(SIZE) if rgb["flags"][y * SIZE + column + 2] & 1024]
        self.assertGreater(len(beside), 3)
        for i in beside:
            self.assertEqual(rgb["source"][i], 65535)

    def test_reconstructed_highlight_sources_include_the_rim(self):
        frame = self.folder / "disc.dng"
        colour = (0.6, 0.4, 0.1)
        dng(frame, (1, 10), lambda y, x, c: colour[c] * (1 + 3 / (1 + (math.hypot(y - 64, x - 64) / 10) ** 2)))
        # Only the unclipped rim, which sets the disc's colour, comes from the second group.
        _, rgb = self.seam(frame, "rim-seam", lambda y, x: 20 <= math.hypot(y - 64, x - 64) <= 30,
                           "--wb", "custom:1,1,1")
        i = 64 * SIZE + 64
        self.assertEqual(rgb["flags"][i] & (1 | 512), 1 | 512)
        self.assertEqual(rgb["source"][i], 65535)

    def test_variance_overflow_is_rejected_before_publication(self):
        frame = self.folder / "frame.dng"
        dng(frame, (1, 10), lambda y, x, c: 0.2)
        matrix = self.folder / "large.txt"
        matrix.write_text("1e30 0 0\n0 1e30 0\n0 0 1e30\n")
        self.fuse("overflow", frame, "--aux", "--space", "aces", "--matrix", "custom:" + str(matrix),
                  error="output variance overflows float32")

        gain = struct.pack(">10I4dIf", 0, 0, SIZE, SIZE, 0, 1, 1, 1, 1, 1, 1, 1, 0, 0, 1, 1e30)
        dng(frame, (1, 10), lambda y, x, c: 0.2, gains=opcode(9, gain))
        cfa = self.folder / "overflow-cfa.exr"
        self.fuse("gain-overflow", frame, "--write-cfa", cfa,
                  error="merged CFA signal or variance overflows float32")
        self.assertFalse(cfa.exists())

    def test_later_group_keeps_stronger_lower_bound(self):
        short, long = self.folder / "short.dng", self.folder / "long.dng"
        dng(short, (1, 1000), lambda y, x, c: 1)
        dng(long, (1, 10), lambda y, x, c: 1)
        manifest = self.folder / "groups.json"
        manifest.write_text(json.dumps({"groups": [
            {"name": "short", "frames": [short.name]}, {"name": "long", "frames": [long.name]}]}))
        report, rgb = self.fuse("bounds", "--groups", manifest, "--aux", "--highlights", "bound")
        # Clipping at 1/1000 s bounds the rate at 999 per second (the default
        # 0.001 clip margin); the later 1/10 s bound is weaker and must not replace it.
        i = 10 * SIZE + 10
        close(rgb["R"][i], 0.999)
        self.assertEqual(rgb["source"][i], 1)
        self.assertEqual(rgb["flags"][i] & 1, 1)
        self.assertEqual(report["groups"][0]["lower_bound_sites"], SIZE * SIZE)

    def test_clipped_bound_is_the_clipping_threshold(self):
        # A reading at 95% of range clipped by a 10% margin is known only to be at
        # least 90%, and a reading at the white level likewise.
        for level, demosaic in itertools.product((0.95, 1), ("bilinear", "splat")):
            with self.subTest(level=level, demosaic=demosaic):
                frame = self.folder / "margin.dng"
                dng(frame, (1, 1), lambda y, x, c: level)
                _, rgb = self.fuse("margin", frame, "--force", "--aux", "--highlights", "bound",
                                   "--clip-margin", "0.10", "--demosaic", demosaic)
                i = 10 * SIZE + 10
                close(rgb["G"][i], 0.9)
                self.assertEqual(rgb["flags"][i] & 1, 1)

    def test_sidecars_fail_before_remaining_frames_with_warnings(self):
        good, broken = self.folder / "good.dng", self.folder / "broken.dng"
        dng(good, (1, 10), lambda y, x, c: 0.2, final_opcode=opcode(222, b""))
        broken.write_bytes(b"not a raw file")
        bad = self.folder / "bad.txt"
        bad.write_text(f"{SIZE} 0\n")
        result = subprocess.run([EXE, "-o", str(self.folder / "early.exr"), "--bad-pixels", str(bad),
                                 str(good), str(broken)], capture_output=True, text=True)
        self.assertEqual(result.returncode, 2, result.stderr)
        # The sidecar fails after the first decode, not after the broken second frame.
        self.assertIn("bad-pixel list coordinate is outside", result.stderr)
        self.assertNotIn("broken.dng", result.stderr)
        # Warnings gathered before a failure are still reported.
        self.assertIn("rawfuse: warning: good.dng: ignored DNG opcode", result.stderr)

        for args, error in ((["--noise", "-1,0.1"], "--noise coefficients"),
                            (["--noise", "0.1"], "comma-separated"),
                            (["--matrix", "custom:" + str(self.folder / "absent.txt")],
                             "could not open custom matrix")):
            with self.subTest(args=args):
                result = subprocess.run([EXE, "-o", str(self.folder / "x.exr"), *args, str(broken)],
                                        capture_output=True, text=True)
                self.assertEqual(result.returncode, 2, result.stderr)
                self.assertIn(error, result.stderr)

    def test_undated_frame_applies_dated_bad_pixels(self):
        frame = self.folder / "undated.dng"
        dng(frame, (1, 10), lambda y, x, c: 0.2, date=None)
        bad = self.folder / "bad.txt"
        bad.write_text("10 12 1700000000\n")
        report, rgb = self.fuse("undated", frame, "--bad-pixels", bad, "--aux")
        i = 12 * SIZE + 10
        self.assertEqual(rgb["flags"][i] & (8 | 16), 8 | 16)
        self.assertTrue(any("no capture time" in w for w in report["warnings"]))

    def test_dated_defects_use_the_capture_utc_offset(self):
        # Captured 2026-01-02 03:04:05 camera time; the defect dates from 00:00 UTC that day.
        bad = self.folder / "dated.txt"
        bad.write_text(f"10 12 {calendar.timegm((2026, 1, 2, 0, 0, 0))}\n")
        i = 12 * SIZE + 10

        def run(name, offset, *args, zone="UTC"):
            frame = self.folder / (name + ".dng")
            dng(frame, (1, 10), lambda y, x, c: 0.2, offset=offset)
            output = self.folder / (name + ".exr")
            result = subprocess.run([EXE, "--space", "camera", "--aux", "--bad-pixels", str(bad), *args,
                                     str(frame), "-o", str(output)], capture_output=True, text=True,
                                    env={**os.environ, "TZ": zone})
            self.assertEqual(result.returncode, 0, result.stderr)
            report = json.loads(output.with_suffix(".json").read_text())
            return report, bool(read_exr(output)[1]["flags"][i] & 16)

        # Without an offset the time is unknown wherever rawfuse runs: the entry applies.
        for zone in ("UTC", "Australia/Sydney"):
            report, excluded = run("plain-" + zone.replace("/", "-"), None, zone=zone)
            self.assertTrue(excluded)
            self.assertIsNone(report["inputs"][0]["capture_utc"])
            self.assertTrue(any("no capture time with a known UTC offset" in w for w in report["warnings"]))
        report, excluded = run("utc", None, "--camera-timezone", "+00:00", zone="Australia/Sydney")
        self.assertTrue(excluded)
        self.assertEqual(report["inputs"][0]["capture_time_source"], "camera_timezone")
        self.assertEqual(report["inputs"][0]["capture_utc"], calendar.timegm((2026, 1, 2, 3, 4, 5)))
        # At +10:00 the frame was taken the previous afternoon, before the defect.
        _, excluded = run("sydney", None, "--camera-timezone", "+10:00")
        self.assertFalse(excluded)
        # The file's own offset wins over the option.
        report, excluded = run("exif", b"+10:00\0", "--camera-timezone", "+00:00")
        self.assertFalse(excluded)
        self.assertEqual(report["inputs"][0]["capture_time_source"], "exif_offset")
        self.fuse("bad-zone", self.folder / "exif.dng", "--camera-timezone", "10", error="--camera-timezone expects")

    def test_frames_use_their_own_black_levels(self):
        # LibRaw measures some cameras' black level per frame (Canon CR3 varies by
        # 1 DN). Each frame must be fused against its own level.
        long, short = self.folder / "long.dng", self.folder / "short.dng"
        dng(long, (1, 10), lambda y, x, c: 0.2)
        dng(short, (1, 40), lambda y, x, c: 0.05, black_pattern=(4596,) * 4)
        report, rgb = self.fuse("own-black", long, short, "--no-deghost")
        # Both frames measure 2 per second; the geometric-mean scale is 0.05 s.
        for c in "RGB":
            close(rgb[c][1000], 0.1)
        self.assertTrue(any("levels differ between frames" in w for w in report["warnings"]))
        self.assertEqual([i["black_level"][0] for i in report["inputs"]], [4096, 4596])

    def test_later_group_without_contribution_mask_only_fills(self):
        base, nd = self.folder / "base.dng", self.folder / "nd.dng"
        dng(base, (1, 10), lambda y, x, c: 1 if x < 64 else 0.2)
        dng(nd, (1, 10), lambda y, x, c: 0.3 if x < 64 else 0.05)
        manifest = self.folder / "groups.json"
        manifest.write_text(json.dumps({"groups": [
            {"name": "base", "frames": [base.name]}, {"name": "nd", "frames": [nd.name], "ev": 2}]}))
        report, rgb = self.fuse("fill", "--groups", manifest, "--aux")
        # What the Mac app keeps there changes nothing.
        kept = json.loads(manifest.read_text()) | {"settings": {"white": {"type": "custom", "multipliers": [9, 1, 9]}}, "chart": {"type": "classic"}, "result": {"file": "x.exr"}}
        (self.folder / "app.groups.json").write_text(json.dumps(kept))
        self.assertEqual(self.fuse("kept", "--groups", self.folder / "app.groups.json", "--aux")[1]["R"], rgb["R"])
        row = 40 * SIZE
        close(rgb["G"][row + 20], 1.2)  # The clipped base is filled from the filtered group.
        close(rgb["G"][row + 100], 0.2)  # Clean base sites are kept.
        self.assertEqual([rgb["source"][row + x] for x in (20, 100)], [2, 1])

        # A filtered value below the clipping bound contradicts it; the bound is kept.
        dng(nd, (1, 10), lambda y, x, c: 0.1 if x < 64 else 0.05)
        report, rgb = self.fuse("inconsistent", "--groups", manifest, "--aux", "--highlights", "bound",
                                "--force")
        self.assertEqual(rgb["flags"][row + 20] & (1 | 32), 1 | 32)
        self.assertEqual(rgb["source"][row + 20], 1)
        self.assertGreater(report["merge"]["inconsistent_fraction"], 0.4)

    def test_a_contradicted_clip_keeps_the_readings_beside_it(self):
        # A white cloud clips green only; red and blue beside the clipped sites are
        # readings of the same cloud. By the filtered bracket it has moved on. Green
        # keeps its bound, so red and blue must stay too: mixed, they give a green spot.
        base, nd = self.folder / "base.dng", self.folder / "nd.dng"
        cloud = (0.5, 1, 0.7)
        dng(base, (1, 10), lambda y, x, c: cloud[c] if x < 64 else 0.2)
        manifest = self.folder / "groups.json"
        manifest.write_text(json.dumps({"groups": [
            {"name": "base", "frames": [base.name]},
            {"name": "nd", "frames": [nd.name], "ev": 2, "match": "none"}]}))
        i = 40 * SIZE + 20
        for demosaic in ("bilinear", "splat"):
            with self.subTest(demosaic=demosaic):
                dng(nd, (1, 10), lambda y, x, c: 0.05 * cloud[c])
                _, rgb = self.fuse("moved-" + demosaic, "--groups", manifest, "--aux", "--force", "--wb", "custom:1,1,1",
                                   "--highlights", "bound", "--clip-dilate", "1", "--demosaic", demosaic)
                close(rgb["R"][i], 0.5, 0.01)
                close(rgb["B"][i], 0.7, 0.01)
                self.assertEqual(rgb["source"][i], 1)
                self.assertEqual(rgb["flags"][i] & (2 | 32), 32)

                # Where the filtered bracket confirms the clipping, it supplies all three.
                dng(nd, (1, 10), lambda y, x, c: 0.3 * cloud[c])
                _, rgb = self.fuse("still-" + demosaic, "--groups", manifest, "--aux", "--force", "--wb", "custom:1,1,1",
                                   "--highlights", "bound", "--clip-dilate", "1", "--demosaic", demosaic)
                for c, value in zip("RGB", cloud):
                    close(rgb[c][i], 1.2 * value, 0.01)
                self.assertEqual(rgb["source"][i], 2)

    def test_a_group_that_confirms_one_clipped_colour_supplies_all(self):
        # All colours clip, but the filtered bracket reaches the bound in green only.
        # Keeping red's and blue's bounds beside green's measurement gives a pink spot.
        base, nd = self.folder / "base.dng", self.folder / "nd.dng"
        dng(base, (1, 10), lambda y, x, c: 1 if x < 64 else 0.2)
        light = (0.1, 0.3, 0.12)
        dng(nd, (1, 10), lambda y, x, c: light[c])
        manifest = self.folder / "groups.json"
        manifest.write_text(json.dumps({"groups": [
            {"name": "base", "frames": [base.name]},
            {"name": "nd", "frames": [nd.name], "ev": 2, "match": "none"}]}))
        i = 40 * SIZE + 20
        for demosaic in ("bilinear", "splat"):
            with self.subTest(demosaic=demosaic):
                _, rgb = self.fuse("partly-" + demosaic, "--groups", manifest, "--aux", "--force",
                                   "--wb", "custom:1,1,1", "--demosaic", demosaic)
                for c, value in zip("RGB", light):
                    close(rgb[c][i], 4 * value, 0.01)
                self.assertEqual(rgb["source"][i], 2)
                self.assertEqual(rgb["flags"][i] & (1 | 2 | 32), 2 | 32)  # Contradicts red's and blue's bounds

    def stick_brackets(self):
        # A blocked bracket whose blocker (a stick, columns 56-71) is excluded, and an
        # open bracket that sees the whole scene through a smooth additive glare veil.
        def scene(y, x):
            return 0.1 + 0.08 * (((x // 16) + (y // 16)) % 2)
        def veil(y, x):
            return 0.05 + 0.1 * x / SIZE
        blocked, open_ = self.folder / "blocked.dng", self.folder / "open.dng"
        dng(blocked, (1, 10), lambda y, x, c: 0 if 56 <= x < 72 else scene(y, x))
        dng(open_, (1, 10), lambda y, x, c: scene(y, x) + veil(y, x))
        def mask(name, selected):
            path = self.folder / name
            row = bytes(255 if selected(x) else 0 for x in range(SIZE))
            path.write_bytes(f"P5\n{SIZE} {SIZE}\n255\n".encode() + row * SIZE)
            return path.name
        return scene, veil, blocked, open_, mask

    def test_offset_match_removes_the_open_brackets_glare_veil(self):
        scene, veil, blocked, open_, mask = self.stick_brackets()
        manifest = self.folder / "groups.json"
        def write(match):
            group = {"name": "open", "frames": [open_.name],
                     "contribution_mask": mask("stick.pgm", lambda x: 56 <= x < 72)}
            if match:
                group["match"] = match
            manifest.write_text(json.dumps({"groups": [
                {"name": "blocked", "frames": [blocked.name],
                 "valid_mask": mask("outside.pgm", lambda x: not 56 <= x < 72)}, group]}))
            return manifest
        report, rgb = self.fuse("veil", "--groups", write(None), "--aux")
        match = report["groups"][1]["offset_match"]
        self.assertGreater(match["overlap_samples"], 10000)
        self.assertEqual(match["corrected_sites"], 16 * SIZE)
        close(match["median_offset"]["G"], veil(0, 64), 0.01)
        # Sites away from the texture's edges, where demosaicing reproduces it exactly.
        for y in (24, 40, 104):
            for x in (58, 61, 68):
                i = y * SIZE + x
                self.assertEqual(rgb["source"][i], 2)
                close(rgb["G"][i], scene(y, x), 0.01)
        self.assertEqual(match["status"], "corrected")
        report, rgb = self.fuse("veil-kept", "--groups", write("none"), "--aux")
        self.assertIsNone(report["groups"][1]["offset_match"])
        i = 40 * SIZE + 61
        close(rgb["G"][i], scene(40, 61) + veil(40, 61), 0.005)

    def fuse_replaced(self, name, size, hole, blocked, open_):
        def mask(kind, value):
            path = self.folder / f"{name}-{kind}.pgm"
            row = bytes(255 if (x in hole) == value else 0 for x in range(size))
            path.write_bytes(f"P5\n{size} {size}\n255\n".encode() + row * size)
            return path.name
        dims = dict(width=size, height=size, noise=(2e-5, 1e-8))
        frames = self.folder / f"{name}-blocked.dng", self.folder / f"{name}-open.dng"
        dng(frames[0], (1, 10), lambda y, x, c: 0 if x in hole else blocked(y, x, c), **dims)
        dng(frames[1], (1, 10), open_, **dims)
        manifest = self.folder / f"{name}.json"
        manifest.write_text(json.dumps({"groups": [
            {"name": "blocked", "frames": [frames[0].name], "valid_mask": mask("valid", False)},
            {"name": "open", "frames": [frames[1].name], "contribution_mask": mask("hole", True)}]}))
        return self.fuse(name + "-fused", "--groups", manifest)

    def test_offset_match_keeps_a_brighter_sky_from_darkening_the_ground(self):
        # The sky brightens by 6% between the brackets, by nearly as much as all of the
        # ground's light. The replaced area spans both.
        size, hole = 320, range(130, 190)
        def scene(y, x, c):
            return 0.04 if x < 160 else 0.5
        _, rgb = self.fuse_replaced("sky", size, hole, scene,
                                    lambda y, x, c: scene(y, x, c) * (1 if x < 160 else 1.06))
        for c in "RGB":
            for x in (135, 145, 154):
                close(rgb[c][160 * size + x], 0.04, 0.002)
            close(rgb[c][160 * size + 186], 0.5, 0.01)  # No step at the edge of the area

    def test_offset_match_leaves_no_false_colours_under_strong_glare(self):
        # Grey ground under glare 30 times brighter, whose colour streaks no
        # interpolation can predict inside the replaced area.
        size, hole = 320, range(130, 190)
        def glare(y, x, c):
            return 0.6 * (1 + 0.08 * math.sin(y / 14 + 2 * c) * math.cos(x / 25))
        report, rgb = self.fuse_replaced("streaks", size, hole, lambda y, x, c: 0.02,
                                         lambda y, x, c: 0.02 + glare(y, x, c))
        pixels = [[rgb[c][y * size + x] for c in "RGB"] for y in range(20, 300) for x in range(132, 188)]
        spread = sorted((max(p) - min(p)) / (sum(p) / 3) for p in pixels)
        self.assertLess(spread[len(spread) // 2], 1.4)  # 2 when the glare is only subtracted
        self.assertGreater(min(min(p) for p in pixels), 0)
        self.assertGreater(report["groups"][1]["offset_match"]["uncertain_sites"], 1000)

    def test_offset_match_without_overlap_reports_uncorrected_sites(self):
        _, _, blocked, open_, mask = self.stick_brackets()
        manifest = self.folder / "groups.json"
        manifest.write_text(json.dumps({"groups": [
            {"name": "left", "frames": [blocked.name], "valid_mask": mask("left.pgm", lambda x: x < SIZE // 2)},
            {"name": "right", "frames": [open_.name], "valid_mask": mask("right.pgm", lambda x: x >= SIZE // 2)}]}))
        output = self.folder / "disjoint.exr"
        result = subprocess.run([EXE, "--space", "camera", "--groups", str(manifest), "-o", str(output)],
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        match = json.loads(output.with_suffix(".json").read_text())["groups"][1]["offset_match"]
        self.assertEqual(match["status"], "no_overlap")
        self.assertEqual(match["corrected_sites"], 0)
        self.assertEqual(match["unresolved_sites"], SIZE * SIZE // 2)
        self.assertEqual(match["anchored"], {"R": False, "G": False, "B": False})
        self.assertIn("no precise overlap with earlier groups in R, G, B; 8,192 inserted sites not corrected",
                      result.stderr)

    def test_contribution_mask_group_also_fills_gaps_outside_the_mask(self):
        scene, veil, blocked, open_, mask = self.stick_brackets()
        manifest = self.folder / "groups.json"
        # The blocked bracket is also invalid in columns 100-109, outside the open
        # bracket's contribution mask; the open bracket fills them rather than leaving
        # them missing, and its glare veil is removed there too.
        manifest.write_text(json.dumps({"groups": [
            {"name": "blocked", "frames": [blocked.name],
             "valid_mask": mask("outside.pgm", lambda x: not (56 <= x < 72 or 100 <= x < 110))},
            {"name": "open", "frames": [open_.name], "contribution_mask": mask("stick.pgm", lambda x: 56 <= x < 72)}]}))
        report, rgb = self.fuse("gaps", "--groups", manifest, "--aux")
        i = 40 * SIZE + 104
        self.assertEqual(rgb["source"][i], 2)
        self.assertEqual(rgb["flags"][i] & 16, 0)
        close(rgb["G"][i], scene(40, 104), 0.01)
        self.assertEqual(report["merge"]["missing_fraction"], 0)
        # Clean blocked samples outside the mask are kept.
        self.assertEqual(rgb["source"][64 * SIZE + 20], 1)

    def feathered(self, name, size, groups, *extra):
        """Fuses flat brackets; each group is (value, selected(y, x) or None, settings).
        A mask selects by True and False, or by its value."""
        entries = []
        for k, (value, selected, settings) in enumerate(groups):
            frame = self.folder / f"{name}-{k}.dng"
            dng(frame, (1, 10), value if callable(value) else lambda y, x, c, v=value: v, width=size, height=size)
            entry = {"name": f"g{k}", "frames": [frame.name], "match": "none"} | settings
            if selected:
                path = self.folder / f"{name}-{k}.pgm"
                path.write_bytes(f"P5\n{size} {size}\n255\n".encode() +
                                 bytes(int(v) * (255 if isinstance(v, bool) else 1) for v in (selected(y, x) for y in range(size) for x in range(size))))
                entry[settings.get("_mask", "valid_mask")] = path.name
            entry.pop("_mask", None)
            entries.append(entry)
        manifest = self.folder / f"{name}.json"
        manifest.write_text(json.dumps({"groups": entries}))
        return self.fuse(name + "-fused", "--groups", manifest, "--aux", *extra)

    @staticmethod
    def fade(distance, feather):
        t = min(1, distance / (feather + 1))
        return t * t * (3 - 2 * t)

    def test_feather_blends_over_the_exact_distance_from_the_mask(self):
        size, feather = 128, 12
        # Two excluded areas, so that distances run across rows, columns and corners.
        out = lambda y, x: (y - 60) ** 2 + (x - 50) ** 2 <= 100 or (y < 20 and x >= 100)
        holes = [(y, x) for y in range(size) for x in range(size) if out(y, x)]
        for demosaic in ("bilinear", "splat"):
            report, rgb = self.feathered("disc-" + demosaic, size, [
                (0.2, lambda y, x: not out(y, x), {"feather": feather}), (0.4, None, {})], "--demosaic", demosaic)
            blends = 0
            for y in range(4, size - 4, 3):
                for x in range(4, size - 4, 3):
                    d = min(math.hypot(y - v, x - u) for v, u in holes)
                    weight = self.fade(d, feather)
                    # Demosaicing averages the weights of the pixels beside this one.
                    self.assertAlmostEqual(rgb["G"][y * size + x], 0.4 - 0.2 * weight, delta=0.006)
                    blends += 0 < weight < 1
                    if d > feather + 4 or d == 0 and all(out(y + v, x + u) for v in (-2, 0, 2) for u in (-2, 0, 2)):
                        self.assertEqual(rgb["source"][y * size + x], 2 if d == 0 else 1)
                    elif 3 < d < feather - 3:
                        self.assertEqual(rgb["source"][y * size + x], 65535)
            self.assertGreater(blends, 50)
            self.assertGreater(report["merge"]["blended_sites"], 500)
            self.assertEqual(report["groups"][0]["feather"], feather)
            self.assertEqual(report["merge"]["missing_fraction"], 0)

    def test_feather_of_a_later_group_and_of_two_with_one_edge(self):
        size, feather, at = 128, 20, lambda x: 64 * 128 + x
        # A contribution mask fades in from its own edge.
        _, rgb = self.feathered("replace", size, [
            (0.2, None, {}), (0.4, lambda y, x: x >= 50, {"_mask": "contribution_mask", "feather": feather})])
        for x in (30, 49, 55, 60, 68, 90):
            self.assertAlmostEqual(rgb["G"][at(x)], 0.2 + 0.2 * self.fade(max(0, x - 49), feather), delta=0.003)
        # Two blocked brackets that end at the same edge fade like one.
        selected = lambda y, x: x >= 50
        _, rgb = self.feathered("twice", size, [
            (0.2, selected, {"feather": feather}), (0.2, selected, {"feather": feather}), (0.4, None, {})])
        for x in (30, 55, 60, 68, 90):
            self.assertAlmostEqual(rgb["G"][at(x)], 0.4 - 0.2 * self.fade(max(0, x - 49), feather), delta=0.003)
        # Nothing to blend with: the group keeps its values up to its edge.
        report, rgb = self.feathered("alone", size, [(0.2, selected, {"feather": feather})])
        for x in (52, 60, 90):
            close(rgb["G"][at(x)], 0.2)
        self.assertEqual(report["merge"]["blended_sites"], 0)

    def test_feather_does_not_blend_clipped_values(self):
        # The open bracket clips up to column 60; there is only a bound to blend with.
        size, feather = 128, 20
        _, rgb = self.feathered("clipped", size, [
            (0.3, lambda y, x: x >= 50, {"feather": feather}), (lambda y, x, c: 1 if x < 60 else 0.5, None, {})])
        close(rgb["G"][64 * size + 54], 0.3)
        self.assertAlmostEqual(rgb["G"][64 * size + 66], 0.5 - 0.2 * self.fade(17, feather), delta=0.004)

    def test_feather_keeps_what_fades_out_of_the_glare_measurement(self):
        # The open bracket has haze everywhere, and rays near the edge of the blocker.
        size, feather = 320, 40
        haze, ray = 0.05, lambda x: 0.3 * max(0, 1 - max(0, x - 100) / 40)
        report, rgb = self.feathered("rays", size, [
            (0.2, lambda y, x: x >= 100, {"feather": feather}),
            (lambda y, x, c: 0.2 + haze + ray(x), None, {"match": "offset"})], "--explain", "160,120")
        close(report["groups"][1]["offset_match"]["median_offset"]["G"], haze, 0.02)
        for x in (110, 120, 130, 200):
            expected = 0.2 + ray(x) * (1 - self.fade(x - 99, feather))
            self.assertAlmostEqual(rgb["G"][160 * size + x], expected, delta=0.006)
        shares = [g["share"] for g in report["explain"][0]["groups"]]
        self.assertAlmostEqual(shares[0], self.fade(21, feather), places=4)
        self.assertAlmostEqual(sum(shares), 1, places=6)

    def test_grey_in_a_mask_is_the_strength_of_the_group(self):
        size, at = 128, lambda x: 64 * 128 + x
        grey = lambda y, x: min(255, max(0, 5 * (x - 40)))  # 0 up to column 40, 255 from 91
        for name, groups, expected in (
                ("valid", [(0.2, grey, {}), (0.4, None, {})], lambda w: 0.4 - 0.2 * w),
                ("contribution", [(0.2, None, {}), (0.4, grey, {"_mask": "contribution_mask"})], lambda w: 0.2 + 0.2 * w)):
            report, rgb = self.feathered("grey-" + name, size, groups)
            for x in (20, 45, 60, 75, 88, 110):
                self.assertAlmostEqual(rgb["G"][at(x)], expected(grey(0, x) / 255), delta=0.002)
            self.assertEqual([rgb["source"][at(x)] == 65535 for x in (20, 60, 110)], [False, True, False])
            self.assertGreater(report["merge"]["blended_sites"], 40 * size)
        # Alone it has nothing to mix with, and a feather multiplies.
        _, rgb = self.feathered("grey-alone", size, [(0.2, grey, {})])
        close(rgb["G"][at(50)], 0.2)
        _, rgb = self.feathered("grey-feather", size, [(0.2, grey, {"feather": 30}), (0.4, None, {})])
        self.assertAlmostEqual(rgb["G"][at(60)], 0.4 - 0.2 * self.fade(20, 30) * 100 / 255, delta=0.002)

    def test_a_mask_with_one_value_is_a_plain_selection(self):
        # Some programs write 1 for true.
        for value in (1, 128):
            report, rgb = self.feathered(f"one-{value}", 128, [(0.2, lambda y, x: value * int(x >= 60), {}), (0.4, None, {})])
            close(rgb["G"][64 * 128 + 80], 0.2)
            self.assertEqual(report["merge"]["blended_sites"], 0)

    def test_feather_is_checked(self):
        frame = self.folder / "one.dng"
        dng(frame, (1, 10), lambda y, x, c: 0.2)
        manifest = self.folder / "groups.json"
        for settings, message in (({"feather": 5}, "feather needs a valid_mask"), ({"feather": -1}, "between 0 and 10000")):
            manifest.write_text(json.dumps({"groups": [{"name": "a", "frames": [frame.name]} | settings]}))
            result = subprocess.run([EXE, "--groups", str(manifest), "-o", str(self.folder / "bad.exr")], capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(message, result.stderr)

    def test_alignment_measures_sub_pixel_shifts_within_and_between_groups(self):
        size = 256
        scene = textured_scene()
        def frame(name, exposure, scale, shift):
            path = self.folder / name
            dy, dx = shift
            dng(path, exposure, lambda y, x, c: scale * scene(y - dy, x - dx), width=size, height=size)
            return path.name
        # Group a: the (1, 10) frame is the reference; the long frame moved.
        a = [frame("a1.dng", (1, 40), 0.25, (0, 0)), frame("a2.dng", (1, 10), 1, (0, 0)),
             frame("a3.dng", (1, 3), 10 / 3, (0.3, -0.2))]
        # Group b, a second bracket after the camera was bumped.
        b = [frame("b1.dng", (1, 10), 1, (0.7, -1.3)), frame("b2.dng", (1, 3), 10 / 3, (0.7, -1.3))]
        manifest = self.folder / "groups.json"
        manifest.write_text(json.dumps({"groups": [{"name": "a", "frames": a}, {"name": "b", "frames": b}]}))
        report, _ = self.fuse("aligned", "--groups", manifest, "--no-deghost", "--align", "report")
        frames = {(f["group"], f["input"]): f for f in report["alignment"]["frames"]}
        self.assertTrue(frames[("a", 2)]["reference"])
        expected = {("a", 1): (0, 0), ("a", 3): (0.3, -0.2), ("b", 1): (0.7, -1.3), ("b", 2): (0.7, -1.3)}
        for key, (dy, dx) in expected.items():
            f = frames[key]
            self.assertTrue(f["aligned"], key)
            self.assertIn("aligned_to", f, key)
            close(f["shift"]["rows"], dy, 0.02)
            close(f["shift"]["cols"], dx, 0.02)
            self.assertLess(f["max_shift"] - math.hypot(dy, dx), 0.05, key)
            close(f["gain_ev"], 0, 0.02)
        self.assertFalse(report["alignment"]["applied"])
        self.assertIn("--align apply compensates it", " ".join(report["warnings"]))
        report, _ = self.fuse("unaligned", "--groups", manifest)
        self.assertIsNone(report["alignment"])

    def test_apply_merges_moved_frames_at_their_motion(self):
        size = 256
        scene = textured_scene()
        shifts = [(0, 0), (0.6, -1.1), (-1.4, 0.8), (2.3, 1.7)]
        frames = []
        for k, (dy, dx) in enumerate(shifts):
            path = self.folder / f"m{k}.dng"
            dng(path, (1, 10), lambda y, x, c, dy=dy, dx=dx: scene(y - dy, x - dx), width=size, height=size)
            frames.append(path)
        def fused(name, *args):
            report, rgb = self.fuse(name, *frames, "--reference", "1", *args)
            # Green sites hold the merged value itself, without demosaicing.
            errors = [rgb["G"][y * size + x] - scene(y, x)
                      for y in range(8, size - 8) for x in range(8, size - 8) if (y + x) % 2]
            return report, math.sqrt(sum(e * e for e in errors) / len(errors))
        _, blurred = fused("plain", "--no-deghost")
        report, aligned = fused("applied", "--no-deghost", "--align", "apply")
        self.assertTrue(report["alignment"]["applied"])
        self.assertEqual(sum(f["applied"] for f in report["alignment"]["frames"]), 3)
        self.assertLess(aligned, blurred / 4)
        self.assertLess(aligned, 0.002)
        # Deghosting compares the aligned frames and finds nothing moving.
        report, _ = fused("deghosted", "--align", "apply")
        self.assertEqual(report["merge"]["moving_fraction"], 0)

    def coloured_frames(self, size, shifts, step=1):
        """Frames of an independent texture per colour, each `shifts[k]` sites
        away and `step` times shorter than the last. The noise profile matches
        the noise-free data, so interpolation error, not noise, decides the weights."""
        textures = [textured_scene(seed) for seed in (7, 8, 9)]
        scene = lambda y, x, c: (0.8, 1.2, 0.6)[c] * textures[c](y, x)
        frames = []
        for k, (dy, dx) in enumerate(shifts):
            path = self.folder / f"c{k}.dng"
            dng(path, (1, 10 * step ** k), lambda y, x, c, dy=dy, dx=dx, k=k: scene(y - dy, x - dx, c) / step ** k,
                width=size, height=size, noise=(2e-7, 1e-9))
            frames.append(path)
        return scene, frames

    def test_splat_without_motion_matches_merge_and_demosaic(self):
        size = 64
        _, frames = self.coloured_frames(size, [(0, 0)] * 3, step=4)
        report, splat = self.fuse("splat", *frames, "--demosaic", "splat", "--aux")
        _, mosaic = self.fuse("mosaic", *frames, "--edges", "linear", "--aux")
        self.assertEqual(report["demosaic"], "splat")
        self.assertEqual(report["edges"]["method"], "none")
        self.assertEqual(report["merge"]["missing_fraction"], 0)
        for c in "RGB":
            for i in range(size * size):
                close(splat[c][i], mosaic[c][i], 1e-5 * mosaic[c][i])
                self.assertEqual(splat["frames"][i], 3)

    def test_splat_reads_each_colour_where_a_moved_frame_measured_it(self):
        # Frames one site apart: at every pixel some frame measured each colour.
        # The full-colour merge takes it there; merging the reference's mosaic and
        # demosaicing interpolates two of the three colours.
        size = 192
        scene, frames = self.coloured_frames(size, [(0, 0), (0, 1), (1, 0), (1, 1)])
        def fused(name, *args):
            report, rgb = self.fuse(name, *frames, "--reference", "1", "--no-deghost", "--align", "apply", *args)
            errors = []
            for c, channel in enumerate("RGB"):
                e = [rgb[channel][y * size + x] - scene(y, x, c) for y in range(8, size - 8) for x in range(8, size - 8)]
                errors.append(math.sqrt(sum(v * v for v in e) / len(e)))
            return report, errors
        _, mosaic = fused("mosaic", "--edges", "linear")
        report, splat = fused("splat", "--demosaic", "splat")
        self.assertEqual(sum(f["applied"] for f in report["alignment"]["frames"]), 3)
        for c in range(3):
            self.assertLess(splat[c], mosaic[c] / 2.5, (splat, mosaic))
        self.assertLess(splat[1], 1e-4)

    def test_consistency_drops_readings_the_bracket_contradicts(self):
        # Two discs clip the reference (the longest frame) and the 1/40 s frame.
        # Disc A (true level 16 at the reference exposure) also clips the 1/160 s
        # frame, and the 1/640 s frame caught it 5x too dim, as a PWM-dimmed LED
        # sampled off its pulse: the 1/160 s clipping contradicts that reading.
        # Disc B (level 8) is read by the 1/160 s frame, and the 1/640 s frame
        # caught it 4x too bright, on its pulse.
        # Disc C (level 8) clips the 1/40 s frame; the 1/160 s frame caught it dim
        # and the 1/640 s frame on its pulse. Neither is its mean: the longest
        # frame's bound stays.
        def level(y, x, k):
            if math.hypot(y - 96, x - 64) < 10:
                return (100, 0.5, 8, 8)[k]
            if math.hypot(y - 32, x - 32) < 10:
                return 16 / (5 if k == 0 else 1)
            if math.hypot(y - 32, x - 96) < 10:
                return 8 * (4 if k == 0 else 1)
            return 0.2
        frames = []
        for k, divisor in enumerate((64, 16, 4, 1)):
            path = self.folder / f"flicker{k}.dng"
            dng(path, (1, 10 * divisor), lambda y, x, c, k=k, d=divisor: min(1, level(y, x, k) / d))
            frames.append(path)
        background = 31 * SIZE + 64
        a, b, d = 32 * SIZE + 32, 32 * SIZE + 96, 96 * SIZE + 64
        def fused(name, mode):
            report, rgb = self.fuse(name, *frames, "--reference", "4", "--highlights", "bound", "--aux",
                                    "--consistency", mode)
            # Levels relative to the background (0.2).
            return report, {i: 0.2 * rgb["G"][i] / rgb["G"][background] for i in (a, b, d)}, rgb
        report, off, _ = fused("consistency-off", "auto")
        self.assertFalse(report["consistency"]["applied"])
        close(off[a], 3.2, 0.01)
        self.assertGreater(off[b], 9)
        report, on, rgb = fused("consistency-on", "on")
        self.assertTrue(report["consistency"]["applied"])
        # Disc A keeps the 1/160 s frame's clipping bound; disc B the 1/160 s reading.
        close(on[a], 16 * 0.999, 0.01)
        self.assertEqual(rgb["flags"][a] & (1 | 32), 1 | 32)
        close(on[b], 8, 0.01)
        self.assertEqual(rgb["flags"][b] & 4, 4)
        close(on[d], 4 * 0.999, 0.01)
        self.assertEqual(rgb["flags"][d] & (1 | 32), 1 | 32)
        # Away from clipping the bracket agrees and nothing changes.
        _, plain = self.fuse("consistency-plain", *frames, "--reference", "4", "--highlights", "bound")
        _, checked = self.fuse("consistency-checked", *frames, "--reference", "4", "--highlights", "bound",
                               "--consistency", "on")
        self.assertEqual(plain["G"][background], checked["G"][background])

    def test_nd_gate_counts_distinct_sites(self):
        # Repeated filtered frames of one small patch add observations, not coverage.
        base = self.folder / "base.dng"
        dng(base, (1, 10), lambda y, x, c: 0.2)

        def square(name, side):
            path = self.folder / name
            path.write_bytes(f"P5\n{SIZE} {SIZE}\n255\n".encode() + bytes(
                255 if y < side and x < side else 0 for y in range(SIZE) for x in range(SIZE)))
            return path.name

        def manifest(count, side):
            frames = []
            for k in range(count):
                frame = self.folder / f"nd{k}.dng"
                dng(frame, (1, 10), lambda y, x, c: 0.2 / 8)
                frames.append(frame.name)
            path = self.folder / "groups.json"
            path.write_text(json.dumps({"groups": [
                {"name": "clear", "frames": [base.name]},
                {"name": "nd", "frames": frames, "ev": "auto", "valid_mask": square(f"sq{side}.pgm", side),
                 "match": "none"}]}))
            return path

        self.fuse("one", "--groups", manifest(1, 32), error="256/512/256 distinct usable sites")
        self.fuse("nine", "--groups", manifest(9, 32), error="256/512/256 distinct usable sites")
        report, _ = self.fuse("wide", "--groups", manifest(2, 96))
        calibration = report["groups"][1]["calibration"]
        self.assertEqual(calibration["sites"], {"R": 2304, "G": 4608, "B": 2304})
        self.assertEqual(calibration["samples"], {"R": 4608, "G": 9216, "B": 4608})
        close(report["groups"][1]["ev"]["G"], 3, 0.01)

    def test_status_lines_and_quiet(self):
        frame = self.folder / "status.dng"
        dng(frame, (1, 10), lambda y, x, c: 0.2)
        output = self.folder / "status.exr"
        result = subprocess.run([EXE, str(frame), "-o", str(output)], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        for line in ("rawfuse: read 1 frames in 1 group", "rawfuse: plain: 1 frame",
                     "rawfuse: noise: DNG NoiseProfile", "rawfuse: plain: supplies",
                     "rawfuse: result: 0% of sites missing", "rawfuse: wrote " + str(output)):
            self.assertIn(line, result.stderr)
        self.assertEqual(result.stdout, "")
        # The synthetic camera has no spectral data, so auto falls back to metadata;
        # that is reported, not printed under -q, and -q wins over -v.
        self.assertIn("rawfuse: colour: --matrix auto uses the metadata solver", result.stderr)
        report = json.loads(output.with_suffix(".json").read_text())
        self.assertEqual(report["matrix"]["method"], "auto")
        self.assertEqual(report["matrix"]["resolved"], "metadata")
        self.assertTrue(report["matrix"]["fallback_reason"])
        for extra in ([], ["-v"], ["--matrix", "metadata", "-v"]):
            result = subprocess.run([EXE, "-q", *extra, "--force", str(frame), "-o", str(output)],
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertTrue(all(line.startswith("rawfuse: warning:") for line in result.stderr.splitlines()),
                            result.stderr)

    @unittest.skipUnless(sys.platform == "darwin", "makes a disk image with hdiutil")
    def test_output_on_a_drive_without_hard_links(self):
        image, drive = self.folder / "drive.dmg", self.folder / "drive"
        subprocess.run(["hdiutil", "create", "-quiet", "-size", "16m", "-fs", "ExFAT",
                        "-volname", "RAWFUSE", str(image)], check=True)
        subprocess.run(["hdiutil", "attach", "-quiet", "-nobrowse", "-mountpoint", str(drive), str(image)], check=True)
        self.addCleanup(subprocess.run, ["hdiutil", "detach", "-quiet", "-force", str(drive)])
        with self.assertRaises(OSError):  # Otherwise this tests nothing
            (drive / "a").write_text("a")
            os.link(drive / "a", drive / "b")
        for value, extra in ((0.2, []), (0.4, ["--force"])):
            frame = self.folder / "frame.dng"
            dng(frame, (1, 10), lambda y, x, c: value)
            _, rgb = self.fuse("drive/out", frame, "--write-cfa", drive / "cfa.exr", *extra)
            close(rgb["G"][1000], value)
            refused = subprocess.run([EXE, str(frame), "-o", str(drive / "out.exr")], capture_output=True, text=True)
            self.assertEqual(refused.returncode, 2)
            self.assertIn("output already exists", refused.stderr)
            close(read_exr(drive / "out.exr")[1]["G"][1000], value)
        self.assertEqual(sorted(f.name for f in drive.iterdir() if not f.name.startswith(".")),
                         ["a", "cfa.exr", "out.exr", "out.json"])
        self.assertEqual(list(drive.glob(".rawfuse-*")), [])

    def test_measured_exposure_ratio_replaces_rounded_exif(self):
        # The long frame's real exposure is 0.1 EV longer than its EXIF label.
        long, short = self.folder / "long.dng", self.folder / "short.dng"
        true_ratio = 4 * 2 ** 0.1
        dng(long, (1, 10), lambda y, x, c: 0.05 * true_ratio)
        dng(short, (1, 40), lambda y, x, c: 0.05)
        report, rgb = self.fuse("measured", long, short, "--no-deghost")
        step, = report["groups"][0]["exposure_steps"]
        self.assertTrue(step["applied"])
        close(step["exif_ratio"], 4)
        close(step["measured_ratio"], true_ratio, 1e-3)
        corrections = [i["exposure_correction_ev"] for i in report["inputs"]]
        close(corrections[0], 0.05, 1e-3)
        close(corrections[1], -0.05, 1e-3)
        # Both frames now agree: 0.05 at sqrt(0.025 · 0.1 / ratio) seconds, scaled to the 0.05 s mean.
        expected = 0.05 / math.sqrt(0.0025 / true_ratio) * 0.05
        for c in "RGB":
            close(rgb[c][1000], expected, 1e-3)

        report, _ = self.fuse("exif", long, short, "--no-deghost", "--exposures", "exif")
        self.assertEqual(report["groups"][0]["exposure_steps"], [])
        self.assertEqual(report["inputs"][0]["exposure_correction_ev"], 0)

        # A ratio far from EXIF is not trusted.
        dng(long, (1, 10), lambda y, x, c: 0.05 * 4 * 2 ** 0.5)
        report, _ = self.fuse("far", long, short, "--no-deghost")
        self.assertFalse(report["groups"][0]["exposure_steps"][0]["applied"])
        self.assertTrue(any("differs from EXIF by 0.50 EV" in w for w in report["warnings"]))

    def test_uneven_shutter_is_measured_and_corrected(self):
        # Rows are open for up to 0.3 ms less or 0.4 ms more than their label, as with an electronic
        # first curtain: 0.9 EV at 1/2000 s and nothing at 1/8 s.
        size = 192
        delay = lambda y: 3.5e-4 * (2 * y / (size - 1) - 1) + 5e-5 * (2 * y / (size - 1) - 1) ** 2
        scene = lambda x: 0.05 * 2 ** (15 * x / size)
        frames = []
        for k, label in enumerate((2000, 500, 125, 32, 8)):
            frames.append(self.folder / f"{k}.dng")
            dng(frames[-1], (1, label), lambda y, x, c: min(1, scene(x) * (1 / label + delay(y))),
                width=size, height=size)
        report, rgb = self.fuse("even", *frames, "--normalize", "none")
        shutter = report["groups"][0]["shutter"]
        self.assertTrue(shutter["applied"])
        close(shutter["first_row_seconds"], -3e-4, 0.1)
        close(shutter["last_row_seconds"], 4e-4, 0.1)
        # The brightest columns are measured by the shortest frame alone.
        x = size - 14
        first, last = (rgb["G"][y * size + x] for y in (8, size - 9))
        close(last / first, 1, 0.04)
        _, exif = self.fuse("exif", *frames, "--normalize", "none", "--exposures", "exif")
        self.assertGreater(exif["G"][(size - 9) * size + x] / exif["G"][8 * size + x], 1.8)

    def test_brighter_sky_is_not_taken_for_an_uneven_shutter(self):
        # The top of the scene brightens by 10% between two slow frames.
        size = 192
        frames = []
        for k, label in enumerate((60, 15, 4)):
            frames.append(self.folder / f"{k}.dng")
            dng(frames[-1], (1, label), lambda y, x, c: min(1, 0.4 * 2 ** (5 * x / size) / label *
                                                           (1.1 if k == 1 and y < size / 3 else 1)),
                width=size, height=size)
        report, _ = self.fuse("sky", *frames)
        shutter = report["groups"][0]["shutter"]
        self.assertFalse(shutter and shutter["applied"])

    WIDE = 480  # Enough sites per level to measure a response

    def ramp(self, x):
        return 0.6 * 2 ** (9 * x / self.WIDE)

    def bracket(self, reads, brighter=(1, 1, 1, 1), labels=(400, 100, 25, 6)):
        """Frames of a camera that reads `reads(colour, linear)`. `brighter`: how the bright
        side of the scene changes from frame to frame."""
        frames, size = [], self.WIDE
        for label, change in zip(labels, brighter):
            frames.append(self.folder / f"in-{len(list(self.folder.iterdir()))}.dng")
            row = [[min(1, reads(c, (0.8, 1, 0.7)[c] * self.ramp(x) * (change if x > size / 2 else 1) / label))
                    for x in range(size)] for c in range(3)]
            dng(frames[-1], (1, label), lambda y, x, c: row[c][x], width=size, height=size)
        return frames

    @staticmethod
    def curved(c, v):  # Reads 5, 3 and 6% high at the top
        return v * (1 + (0.05, 0.03, 0.06)[c] * max(0, math.log2(max(v, 1e-9) / 0.2)) / math.log2(5))

    def test_sensor_response_is_measured_and_corrected(self):
        frames = self.bracket(self.curved)
        report, _ = self.fuse("auto", *frames)
        fit = report["response"]["fits"][0]
        self.assertTrue(fit["applied"])
        for k, reading in enumerate(fit["readings"][:-1]):
            for c, name in enumerate("RGB"):
                linear = reading
                for _ in range(20):
                    linear *= reading / self.curved(c, linear)
                self.assertAlmostEqual(fit["excess"][name][k], reading / linear - 1, delta=0.004)
        # The longest frame alone is linear with this bracket's response, and not without.
        low, high = 80, next(x for x in range(self.WIDE) if self.ramp(x) / 6 > 0.75)
        high -= high % 2
        errors = {}
        for name, response in (("one", self.folder / "auto.json"), ("raw", "linear")):
            _, rgb = self.fuse(name, frames[-1], "--normalize", "none", "--response", response)
            errors[name] = [rgb[c][240 * self.WIDE + high] / rgb[c][240 * self.WIDE + low] /
                            (self.ramp(high) / self.ramp(low)) - 1 for c in "RGB"]
        for error in errors["one"]:
            self.assertAlmostEqual(error, 0, delta=0.005)
        self.assertGreater(min(errors["raw"]), 0.015)

    def test_linear_sensor_and_changing_scene_leave_the_response_alone(self):
        for name, brighter in (("linear", (1, 1, 1, 1)), ("changing", (1, 1, 1.04, 1.04))):
            with self.subTest(name):
                report, _ = self.fuse(name, *self.bracket(lambda c, v: v, brighter))
                fit = report["response"]["fits"][0]
                self.assertGreater(fit["points"], 100)
                self.assertFalse(fit["applied"])

    def test_response_report_must_fit(self):
        frame = self.bracket(lambda c, v: v, labels=(25,))[0]
        saved = self.folder / "saved.json"
        saved.write_text(json.dumps({"model": "Another", "response": {"fits": []}}))
        self.fuse("other", frame, "--response", saved, error="from another camera")
        saved.write_text("{}")
        self.fuse("empty", frame, "--response", saved, error="--response")

    LENS = 1024  # 8 x 8 tiles, enough to measure a lens curve

    def fringed(self, name, red, blue, lenses=1, tail=()):
        """A frame whose red and blue images are larger than green's, by `red` and
        `blue` sites half the frame from its centre; with two `lenses` side by side,
        larger in the first and smaller in the second. `tail` smears blue along the
        radius: pairs of sites outward at half the frame, and the share of the light.
        Such a scene has more contrast, because the smear shows beside bright light."""
        half, width = self.LENS / 2, self.LENS * lenses
        waves = lambda v, a, b, phase: (math.sin(v / a), math.sin(v / b + phase))

        def scene(y, x, c, seen_by=1):
            total = 0
            for along, share in (tail if seen_by == 2 and tail else ((0, 1),)):
                lens = int(x // self.LENS) if lenses > 1 else 0
                middle, sign = half + lens * self.LENS, 1 - 2 * lens
                size = 1 + sign * ((red, 0, blue)[seen_by] + along) / half
                a = waves(half + (y - half) / size, 2.6, 4.1, 1)
                b = waves(middle + (x - middle) / size, 2.9, 3.7, 2)
                wave = a[0] * b[0] + a[1] * b[1]
                total += share * (math.exp(1.4 * wave) / 6 if tail else 1 + 0.45 * wave)
            return (0.6, 1, 0.8)[c] * 0.3 * total
        path = self.folder / (name + ".dng")
        dng(path, (1, 1), lambda y, x, c: scene(y, x, c, c), width=width, height=self.LENS, noise=(1e-6, 1e-10))
        return path, scene

    def colour_error(self, name, frame, scene, *args, columns=(31, LENS - 20)):
        """RMS error of red and blue over green in ln, on pixels across the frame."""
        points = [(y, x) for y in range(29, self.LENS - 20, 67) for x in range(*columns, 71)]
        output = self.folder / (name + ".exr")
        explain = [a for p in points for a in ("--explain", "%d,%d" % p)]
        subprocess.run([EXE, "--threads", "3", "--space", "camera", "-o", str(output), *map(str, args), *explain,
                        str(frame)], check=True, capture_output=True)
        report = json.loads(output.with_suffix(".json").read_text())
        squares = [0, 0, 0]
        for (y, x), trace in zip(points, report["explain"]):
            rgb = trace["camera_rgb"]
            for c in (0, 2):
                squares[c] += (math.log(rgb[c] / rgb[1]) - math.log(scene(y, x, c) / scene(y, x, 1))) ** 2
        return report, [math.sqrt(s / len(points)) for s in squares]

    def test_colour_fringes_of_the_lens_are_measured_and_removed(self):
        frame, scene = self.fringed("lens", 0.7, -0.9)
        _, before = self.colour_error("before", frame, scene, "--ca", "off")
        report, after = self.colour_error("after", frame, scene)
        for c, size in (("R", 0.7), ("B", -0.9)):
            lens, = report["chromatic_aberration"]["lenses"]
            curve = lens["colours"][c]
            self.assertTrue(curve["applied"])
            close(curve["edge_sites"], size * curve["reach"] * math.sqrt(2), 0.015)
        # The demosaic has an error of its own, with a perfect lens too.
        clean, scene = self.fringed("clean", 0, 0)
        report_clean, floor = self.colour_error("floor", clean, scene)
        self.assertFalse(report_clean["chromatic_aberration"]["applied"])
        for trace in report_clean["explain"]:
            self.assertEqual(trace["aligned"], trace["repaired"])
        for c in (0, 2):
            added, left = (math.sqrt(max(0, e[c] ** 2 - floor[c] ** 2)) for e in (before, after))
            self.assertLess(left, added / 5, (before, after, floor))

    def test_colour_fringes_as_another_image_measured_them(self):
        frame, scene = self.fringed("lens", 0.7, -0.9)
        report, _ = self.colour_error("after", frame, scene)
        # Another image from this lens can use the measurement, but not another camera's.
        saved = self.folder / "after.json"
        project = self.folder / "lens.project.json"  # The Mac app keeps the report in its project
        project.write_text(json.dumps({"groups": [], "result": json.loads(Path(saved).read_text()) | {"file": "x.exr"}}))
        again, _ = self.colour_error("again", frame, scene, "--ca", project)
        self.assertEqual([t["camera_rgb"] for t in again["explain"]], [t["camera_rgb"] for t in report["explain"]])
        small = self.folder / "small.dng"
        dng(small, (1, 1), lambda y, x, c: 0.3)
        self.fuse("size", small, "--ca", saved, error="another size")
        saved.write_text(json.dumps({**report, "model": "Another"}))
        self.fuse("camera", small, "--ca", saved, error="from another camera")

    def test_each_of_two_lenses_in_one_image_has_its_own_curve(self):
        frame, scene = self.fringed("two-lenses", 0.8, 0.8, lenses=2)
        for lens, sign in ((0, 1), (1, -1)):
            columns = 31 + lens * self.LENS, (lens + 1) * self.LENS - 20
            _, before = self.colour_error("before%d" % lens, frame, scene, "--ca", "off", columns=columns)
            report, after = self.colour_error("after%d" % lens, frame, scene, columns=columns)
            fit = report["chromatic_aberration"]["lenses"]
            self.assertEqual([(l["left"], l["width"]) for l in fit], [(0, self.LENS), (self.LENS, self.LENS)])
            for c in "RB":
                curve = fit[lens]["colours"][c]
                self.assertTrue(curve["applied"])
                close(curve["edge_sites"], sign * 0.8 * curve["reach"] * math.sqrt(2), 0.03)
            for c in (0, 2):
                self.assertLess(after[c], before[c] / 2, (before, after))

    def test_smeared_blue_is_measured_and_undone(self):
        tail = ((-0.5, 0.55), (2, 0.3), (4.5, 0.15))
        frame, scene = self.fringed("smeared", 0.6, 0.6, tail=tail)
        report, after = self.colour_error("smeared-after", frame, scene)
        lens, = report["chromatic_aberration"]["lenses"]
        self.assertFalse(lens["colours"]["R"]["smear"]["applied"])
        smear = lens["colours"]["B"]["smear"]
        self.assertTrue(smear["applied"], smear)
        # The same curves without the smear.
        saved = self.folder / "moved.json"
        smear["applied"] = False
        saved.write_text(json.dumps(report))
        _, moved = self.colour_error("smeared-moved", frame, scene, "--ca", saved)
        self.assertLess(after[2], moved[2] / 3, (moved, after))

    def test_motion_does_not_bias_measured_exposure(self):
        # The long frame moved by two sites over texture that clips in part of it:
        # sites bright in the long frame drop out, those dark in it stay.
        size = 192
        rng = random.Random(3)
        waves = [(rng.uniform(0, 7), rng.uniform(6, 20), rng.uniform(0, 3), 1) for _ in range(12)]
        def scene(y, x):
            return 0.13 * math.exp(0.35 * sum(math.sin(2 * math.pi * (x * math.cos(t) + y * math.sin(t)) / l + p)
                                              for p, l, t, _ in waves))
        for label, true_ratio in (("nominal", 4), ("shutter-error", 4 * 2 ** 0.1)):
            short, long = self.folder / "s.dng", self.folder / "l.dng"
            dng(short, (1, 40), lambda y, x, c: min(1, scene(y, x)), width=size, height=size)
            dng(long, (1, 10), lambda y, x, c: min(1, true_ratio * scene(y + 2, x + 1)), width=size, height=size)
            report, _ = self.fuse("moved-" + label, short, long, "--no-deghost")
            step, = report["groups"][0]["exposure_steps"]
            self.assertTrue(step["applied"])
            self.assertLess(abs(math.log2(step["ratio"] / true_ratio)), 0.03, label)

    def test_saturation_below_the_white_level_is_found(self):
        # The sensor stops at 0.8 of the stated range. A gradient reaches 5 at the
        # reference exposure, so the frames clip over different areas.
        def frame(name, seconds, exposure, ceiling, scene):
            path = self.folder / name
            dng(path, seconds, lambda y, x, c: min(ceiling, exposure * scene(y, x)))
            return path
        ramp = lambda y, x: 5 * (x / SIZE) ** 2 + 0.05
        frames = [frame("a.dng", (1, 160), 1 / 16, 0.8, ramp), frame("b.dng", (1, 40), 1 / 4, 0.8, ramp),
                  frame("c.dng", (1, 10), 1, 0.8, ramp)]
        at = 64 * SIZE + 100  # 3.1: clips in c, near the ceiling of b
        report, rgb = self.fuse("found", *frames, "--no-deghost", "--normalize", "none", "--aux")
        level = report["inputs"][0]["saturation_level"][1]
        close(level, BLACK + 0.79 * (WHITE - BLACK), 0.002)
        self.assertTrue(any("saturates below its stated white level" in w for w in report["warnings"]))
        close(rgb["G"][at] * 0.1, ramp(64, 100), 0.03)
        _, wrong = self.fuse("metadata", *frames, "--no-deghost", "--normalize", "none", "--saturation", "metadata")
        self.assertLess(wrong["G"][at] * 0.1, 0.7 * ramp(64, 100))
        # Two frames: only one clips, and the shorter shows the scene was brighter.
        report, _ = self.fuse("proved", frames[0], frames[2], "--no-deghost")
        close(report["inputs"][0]["saturation_level"][1], level, 1e-3)
        # A flat bright patch piles up too, but nothing shows that it clipped.
        patch = lambda y, x: 0.7 if x > 64 else 0.05
        flat = [frame("p.dng", (1, 40), 1 / 4, 1, patch), frame("q.dng", (1, 10), 1, 1, patch)]
        report, _ = self.fuse("patch", *flat, "--no-deghost")
        close(report["inputs"][0]["saturation_level"][1], WHITE, 1e-6)
        report, _ = self.fuse("given", frames[2], "--saturation", str(BLACK + 0.79 * (WHITE - BLACK)))
        close(report["inputs"][0]["saturation_level"][1], level, 1e-3)
        self.fuse("bad", frames[2], "--saturation", "10", error="between the black and white")

    def test_mhc_keeps_neutral_texture_neutral(self):
        # A grey scene seen with unequal channel sensitivities: the demosaic must
        # not turn its detail into colour.
        sensitivity = (0.5, 1, 0.625)
        frame = self.folder / "grey.dng"
        def scene(y, x):
            return 0.3 * (1 + 0.5 * math.sin(2 * math.pi * (0.8 * x + 0.6 * y) / 7))
        dng(frame, (1, 10), lambda y, x, c: sensitivity[c] * scene(y, x))
        def cast(*args):
            _, rgb = self.fuse("grey", frame, "--space", "camera", "--force", *args)
            errors = []
            for y in range(8, SIZE - 8):
                for x in range(8, SIZE - 8):
                    r, g, b = (rgb[k][y * SIZE + x] / s for k, s in zip("RGB", sensitivity))
                    errors += [r / g - 1, b / g - 1]
            return math.sqrt(sum(e * e for e in errors) / len(errors))
        cast_mhc = cast("--demosaic", "mhc", "--edges", "linear")
        # The same scene recorded with equal channels is the best MHC can do.
        balanced = self.folder / "balanced.dng"
        dng(balanced, (1, 10), lambda y, x, c: scene(y, x), neutral=((1, 1), (1, 1), (1, 1)))
        frame, sensitivity = balanced, (1, 1, 1)
        close(cast_mhc, cast("--demosaic", "mhc", "--edges", "linear"), 0.02)

    def test_unmeasurable_step_borrows_the_camera_shutter_correction(self):
        true_ratio = 4 * 2 ** 0.1
        frames = {}
        for name, scale in (("plain", 1), ("filtered", 0.004)):
            long, short = self.folder / f"{name}-long.dng", self.folder / f"{name}-short.dng"
            dng(long, (1, 10), lambda y, x, c: 0.05 * true_ratio * scale)
            dng(short, (1, 40), lambda y, x, c: 0.05 * scale)
            frames[name] = [long.name, short.name]
        manifest = self.folder / "groups.json"
        manifest.write_text(json.dumps({"groups": [
            {"name": "plain", "frames": frames["plain"]},
            {"name": "filtered", "frames": frames["filtered"], "ev": 8}]}))
        report, _ = self.fuse("borrowed", "--groups", manifest, "--no-deghost")
        step, = report["groups"][1]["exposure_steps"]
        self.assertFalse(step["applied"])
        self.assertEqual(step["borrowed_from"], "plain")
        close(step["ratio"], true_ratio, 1e-3)
        self.assertFalse(any("could not be measured" in w for w in report["warnings"]))

    def test_noise_is_measured_without_noise_profile(self):
        shot, read = 2e-4, 1e-6
        generator = random.Random(7)
        width = 256
        def scene(scale):
            def value(y, x, c):
                signal = 0.002 * (0.85 / 0.002) ** (x / (width - 1)) * scale
                return signal + generator.gauss(0, math.sqrt(shot * signal + read))
            return value
        long, short = self.folder / "noisy-long.dng", self.folder / "noisy-short.dng"
        dng(long, (1, 10), scene(1), width=width, height=width, noise=None)
        dng(short, (1, 40), scene(0.25), width=width, height=width, noise=None)
        report, _ = self.fuse("noisy", long, short, "--no-deghost")
        fit, = report["noise_fits"]
        self.assertEqual(fit["read_noise"], "bracket")
        close(fit["S"], shot, 0.1)
        close(fit["O"], read, 0.3)
        self.assertEqual({i["noise_profile"]["source"] for i in report["inputs"]}, {"measured"})
        self.assertFalse(any("generic" in w for w in report["warnings"]))

        # A single frame cannot be measured and gets a generic profile with a warning.
        report, _ = self.fuse("generic", long)
        self.assertEqual(report["noise_profile"]["source"], "generic")
        self.assertTrue(any("generic profile" in w for w in report["warnings"]))


# The DNG fixture's ColorMatrix1 (XYZ to camera), written by synthetic.dng().
COLOR_MATRIX = ((0.671, -0.237, -0.083), (-0.305, 1.175, 0.142), (-0.051, 0.106, 0.507))
BRADFORD = ((0.8951, 0.2664, -0.1614), (-0.7502, 1.7135, 0.0367), (0.0389, -0.0685, 1.0296))
ACES_PRIMARIES = ((0.7347, 0.2653), (0.0, 1.0), (0.0001, -0.077))
ACES_WHITE = (0.32168 / 0.33767, 1.0, (1 - 0.32168 - 0.33767) / 0.33767)


def times(m, v):
    return tuple(sum(a * b for a, b in zip(row, v)) for row in m)


def solve(m, v):
    """m⁻¹ · v by Cramer's rule."""
    def det(a):
        return (a[0][0] * (a[1][1] * a[2][2] - a[1][2] * a[2][1]) -
                a[0][1] * (a[1][0] * a[2][2] - a[1][2] * a[2][0]) +
                a[0][2] * (a[1][0] * a[2][1] - a[1][1] * a[2][0]))
    return tuple(det([[v[r] if c == k else m[r][c] for c in range(3)] for r in range(3)]) / det(m)
                 for k in range(3))


def reference_ap0(raw, neutral):
    """AP0 of a raw camera triplet, from the definitions alone: ColorMatrix to XYZ,
    Bradford from the camera neutral to the ACES white, then the AP0 primaries. A
    neutral keeps its green level."""
    white = solve(COLOR_MATRIX, neutral)
    xyz = tuple(v / white[1] for v in solve(COLOR_MATRIX, raw))
    source = times(BRADFORD, tuple(v / white[1] for v in white))
    target = times(BRADFORD, ACES_WHITE)
    adapted = solve(BRADFORD, tuple(c * t / s for c, t, s in zip(times(BRADFORD, xyz), target, source)))
    primaries = tuple(zip(*((x, y, 1 - x - y) for x, y in ACES_PRIMARIES)))  # Columns are R, G, B
    scale = solve(primaries, ACES_WHITE)
    return tuple(v / s for v, s in zip(solve(primaries, adapted), scale))


class ColourTests(ReviewBase):
    """Known colours through the whole program."""

    def ap0(self, name, raw, neutral, *args):
        frame = self.folder / (name + ".dng")
        dng(frame, (1, 1), lambda y, x, c: raw[c],
            neutral=tuple((round(n * 10000), 10000) for n in neutral))
        report, rgb = self.fuse(name, frame, "--space", "aces", "--normalize", "none", *args)
        return report, tuple(rgb[c][1000] for c in "RGB")

    def test_neutral_keeps_its_level_under_any_white_balance(self):
        # Daylight, tungsten (red multiplier below green) and shade neutrals.
        for i, neutral in enumerate(((0.5, 1, 0.625), (1.25, 1, 0.4), (0.4, 1, 0.8))):
            for method in ("metadata", "adobe"):
                with self.subTest(neutral=neutral, matrix=method):
                    _, rgb = self.ap0(f"neutral-{i}-{method}", [0.2 * n for n in neutral], neutral,
                                      "--matrix", method)
                    for value in rgb:
                        close(value, 0.2, 5e-5)

    def test_white_balance_scale_does_not_change_exposure(self):
        for i, factor in enumerate((1, 2, 0.3)):
            wb = ",".join(str(factor * w) for w in (2, 1, 1.6))
            report, rgb = self.ap0(f"scale-{i}", (0.1, 0.2, 0.125), (0.5, 1, 0.625),
                                   "--wb", "custom:" + wb, "--matrix", "metadata")
            for value in rgb:
                close(value, 0.2, 5e-5)
            for value, expected in zip(report["white_balance"]["multipliers"], (2, 1, 1.6)):
                close(value, expected)

    def test_dng_colours_match_an_independent_transform(self):
        neutral = (0.5, 1, 0.625)
        for i, raw in enumerate(((0.3, 0.2, 0.05), (0.05, 0.3, 0.1), (0.05, 0.15, 0.3), (0.25, 0.4, 0.2))):
            with self.subTest(raw=raw):
                _, rgb = self.ap0(f"patch-{i}", raw, neutral, "--matrix", "metadata")
                for value, expected in zip(rgb, reference_ap0(raw, neutral)):
                    close(value, expected, 1e-4)

    def test_scene_white_from_an_illuminant(self):
        # Published chromaticities. Without spectral data the camera's matrix gives the white.
        for name, (x, y) in (("D65", (0.31272, 0.32903)), ("d50", (0.34567, 0.35850)), ("2856K", (0.44757, 0.40745))):
            with self.subTest(illuminant=name):
                camera = times(COLOR_MATRIX, (x / y, 1, (1 - x - y) / y))
                report, rgb = self.ap0("white-" + name, [0.2 * v / camera[1] for v in camera], (0.5, 1, 0.625),
                                       "--wb", "illuminant:" + name)
                self.assertEqual(report["white_balance"]["illuminant_source"], "color_matrix")
                for value, expected in zip(report["white_balance"]["multipliers"], camera):
                    close(value, camera[1] / expected, 4e-3)
                for value in rgb:
                    close(value, 0.2, 5e-4)
        frame = self.folder / "white-D65.dng"
        self.fuse("bad-light", frame, "--space", "aces", "--wb", "illuminant:candle", error="unknown illuminant 'candle'")
        self.fuse("no-light", frame, "--space", "aces", "--wb", "illuminant:", error="needs a name")

    def test_luminance_scale(self):
        # A rate of 0.2 at f/2.2: the constant times N² times the rate.
        raw, neutral = (0.1, 0.2, 0.125), (0.5, 1, 0.625)
        report, rgb = self.ap0("nominal", raw, neutral, "--normalize", "luminance")
        close(rgb[1], 1.2 * 2.2 ** 2 * 0.2, 1e-3)
        close(report["white_luminance"], 1)
        self.assertTrue(any("nominal constant" in w for w in report["warnings"]))
        report, rgb = self.ap0("measured", raw, neutral, "--normalize", "luminance", "--luminance-constant", 2)
        close(rgb[1], 2 * 2.2 ** 2 * 0.2, 1e-3)
        self.assertFalse(any("nominal constant" in w for w in report["warnings"]))
        # Other scales record what 1.0 stands for.
        report, rgb = self.ap0("recorded", raw, neutral, "--luminance-constant", 2)
        close(rgb[1] * report["white_luminance"], 2 * 2.2 ** 2 * 0.2, 1e-3)

        manual = self.folder / "manual.dng"
        dng(manual, (1, 1), lambda y, x, c: raw[c], aperture=(0, 1))
        aces = ("--space", "aces", "--normalize", "luminance")
        self.fuse("manual", manual, *aces, error="pass --f-number")
        _, planes = self.fuse("manual", manual, *aces, "--f-number", 4)
        close(planes["G"][1000], 1.2 * 16 * 0.2, 2e-3)

    # Where EXIF's orientations show the stored pixel (y, x) of a w x h image.
    UPRIGHT = {1: lambda y, x, w, h: (y, x), 2: lambda y, x, w, h: (y, w - 1 - x),
               3: lambda y, x, w, h: (h - 1 - y, w - 1 - x), 4: lambda y, x, w, h: (h - 1 - y, x),
               5: lambda y, x, w, h: (x, y), 6: lambda y, x, w, h: (x, h - 1 - y),
               7: lambda y, x, w, h: (w - 1 - x, h - 1 - y), 8: lambda y, x, w, h: (w - 1 - x, y)}

    def pgm(self, name, width, height, selected):
        path = self.folder / name
        path.write_bytes(f"P5\n{width} {height}\n255\n".encode() +
                         bytes(255 if selected(y, x) else 0 for y in range(height) for x in range(width)))
        return str(path)

    def test_output_masks_and_positions_are_upright(self):
        w, h = 96, 64
        def bracket(orientation):
            frames = [self.folder / f"turn-{orientation}-{i}.dng" for i in range(2)]
            for frame, time in zip(frames, (1, 4)):
                dng(frame, (time, 10), lambda y, x, c: time * (0.05 + 0.001 * x + 0.0007 * y * (1 + c) + 0.02 * (x // 9 % 2)),
                    width=w, height=h, orientation=orientation)
            return frames
        def selected(y, x):  # On the sensor
            return x < 40 and y > 10
        def manifest(frames, mask):
            path = self.folder / "turned.json"
            path.write_text(json.dumps({"groups": [{"name": "a", "frames": [str(f) for f in frames], "valid_mask": mask}]}))
            return path
        on_sensor = self.pgm("sensor.pgm", w, h, selected)
        plain = bracket(1)
        report, stored = self.fuse("stored", *plain, "--aux", "--explain", "21,30")
        self.assertEqual(report["orientation"], {"method": "auto", "exif": 1, "recorded_exif": 1,
                                                 "sensor_width": w, "sensor_height": h})
        reference, = report["explain"]
        _, masked = self.fuse("stored-masked", "--groups", manifest(plain, on_sensor), "--aux")
        self.assertNotEqual(masked["G"], stored["G"])
        for exif, place in self.UPRIGHT.items():
            with self.subTest(exif=exif):
                frames = bracket(exif)
                width, height = (h, w) if exif > 4 else (w, h)
                source = [None] * (w * h)
                for y in range(h):
                    for x in range(w):
                        row, col = place(y, x, w, h)
                        source[row * width + col] = y * w + x
                def upright(planes):
                    return {name: [plane[i] for i in source] for name, plane in planes.items()}
                row, col = place(21, 30, w, h)
                report, image = self.fuse("upright", *frames, "--aux", "--force", "--explain", f"{row},{col}",
                                          "--write-cfa", self.folder / "turned-cfa.exr")
                self.assertEqual((report["width"], report["height"], report["orientation"]["exif"]), (width, height, exif))
                self.assertEqual(image, upright(stored))
                self.assertFalse(any("orientation" in warning for warning in report["warnings"]))
                attributes, _ = read_exr(self.folder / "upright.exr")
                self.assertEqual(struct.unpack("<i", attributes["rawfuse:orientation"][1]), (exif,))
                # The mosaic keeps the sensor's grid.
                attributes, mosaic = read_exr(self.folder / "turned-cfa.exr")
                self.assertEqual(struct.unpack("<4i", attributes["dataWindow"][1]), (0, 0, w - 1, h - 1))
                self.assertEqual(len(mosaic["Y"]), w * h)

                trace, = report["explain"]
                self.assertEqual([trace[k] for k in ("row", "col", "sensor_row", "sensor_col")], [row, col, 21, 30])
                for key in ("site_colour", "output_rgb", "groups"):
                    self.assertEqual(trace[key], reference[key])
                around = [None] * 9
                for k, value in enumerate(reference["neighbours_3x3"]):
                    r, c = place(21 + k // 3 - 1, 30 + k % 3 - 1, w, h)
                    around[(r - row + 1) * 3 + c - col + 1] = value
                self.assertEqual(trace["neighbours_3x3"], around)

                # A mask painted on the upright image; and, where its size tells, one in sensor order.
                painted = self.pgm("painted.pgm", width, height,
                                   lambda r, c: selected(*divmod(source[r * width + c], w)))
                for mask in [painted] + ([on_sensor] if exif > 4 else []):
                    _, image = self.fuse("turned-mask", "--groups", manifest(frames, mask), "--aux", "--force")
                    self.assertEqual(image, upright(masked))

                report, image = self.fuse("kept", *frames, "--aux", "--force", "--orientation", "sensor", "--explain", "21,30")
                self.assertEqual(image, stored)
                self.assertEqual((report["orientation"]["exif"], report["orientation"]["recorded_exif"]), (1, exif))
                self.assertEqual(report["explain"], [reference])
                if exif > 4:
                    _, image = self.fuse("kept-mask", "--groups", manifest(frames, painted), "--aux", "--force", "--orientation", "sensor")
                    self.assertEqual(image, masked)
        self.fuse("outside", *bracket(8), "--explain", f"{w},0", error=f"outside the {w} x {h}")
        self.fuse("bad-mask", "--groups", manifest(plain, self.pgm("small.pgm", h, w, selected)), error="expected a full active-area image")

    def test_frames_that_disagree_on_the_orientation_follow_the_first(self):
        frames = [self.folder / f"held-{i}.dng" for i in range(3)]
        for frame, orientation, time in zip(frames, (6, 6, 1), (1, 2, 4)):
            dng(frame, (time, 10), lambda y, x, c: time * 0.05, width=96, height=64, orientation=orientation)
        report, _ = self.fuse("held", *frames)
        self.assertEqual((report["width"], report["height"]), (64, 96))
        self.assertTrue(any("1 frame records another camera orientation" in w for w in report["warnings"]))
        report, _ = self.fuse("held-other", *frames[::-1])
        self.assertEqual((report["width"], report["height"]), (96, 64))

    def test_flat_field_follows_the_sensor(self):
        # Fused from flat frames of a camera held upside down, for photos held in any way.
        w, h = 96, 64
        flat, scene = self.folder / "flat.dng", self.folder / "scene.dng"
        def light(y, x):
            return 0.5 + 0.004 * x + 0.001 * y
        dng(flat, (1, 1), lambda y, x, c: 0.2 / light(y, x), width=w, height=h, orientation=3)
        self.fuse("flat", flat, "--normalize", "none")
        for orientation in (1, 3, 8):
            dng(scene, (1, 1), lambda y, x, c: 0.4 * light(y, x), width=w, height=h, orientation=orientation)
            _, image = self.fuse("flattened", scene, "--normalize", "none", "--vignette", self.folder / "flat.exr", "--force")
            size = w if orientation < 5 else h
            for y in range(8, h - 8, 7):
                for x in range(8, w - 8, 7):
                    row, col = self.UPRIGHT[orientation](y, x, w, h)
                    close(image["G"][row * size + col], 0.08, 2e-3)

    def test_explanation_follows_the_pixel(self):
        frames = []
        for i, exposure in enumerate(((1, 4), (1, 1), (4, 1))):
            frames.append(self.folder / f"explain-{i}.dng")
            time = exposure[0] / exposure[1]
            dng(frames[-1], exposure, lambda y, x, c: min(1, time * (0.4 + 0.001 * (x + y))), neutral=((1, 1),) * 3)
        for demosaic in ("bilinear", "mhc", "splat"):
            with self.subTest(demosaic=demosaic):
                report, rgb = self.fuse("explain-" + demosaic, *frames, "--space", "aces", "--demosaic", demosaic,
                                        "--explain", "10,20", "--explain", "33,41")
                self.assertEqual(len(report["explain"]), 2)
                for trace in report["explain"]:
                    i = trace["row"] * SIZE + trace["col"]
                    for value, channel in zip(trace["output_rgb"], "RGB"):
                        self.assertEqual(value, rgb[channel][i])
                    # The printed steps reproduce the pixel.
                    balanced = [v * w for v, w in zip(trace["camera_rgb"], report["white_balance"]["multipliers"])]
                    for value, expected in zip(times(report["matrix"]["values"], balanced), trace["output_rgb"]):
                        close(value * trace["scale"], expected, 1e-5)
                    group, = trace["groups"]
                    used = [f for f in group["frames"] if f["weight"] > 0]
                    self.assertEqual([f["state"] for f in group["frames"]], ["usable", "usable", "clipped"])
                    close(sum(f["weight"] for f in used), 1, 1e-9)
                    close(sum(f["weight"] * f["rate"] for f in used), group["merged"]["value"], 1e-5)
                    self.assertTrue(group["used"])
        self.fuse("explain-outside", *frames, "--explain", f"{SIZE},0", error="outside the 128 x 128")


def load_tests(loader, tests, pattern):
    """RAWFUSE_TEST_SHARD=K/N runs every Nth test from the Kth, so CTest can run
    the suite in parallel. All shards together run every test once."""
    shard, _, count = os.environ.get("RAWFUSE_TEST_SHARD", "0/1").partition("/")
    cases = [test(name) for test in (ReviewTests, ColourTests) for name in loader.getTestCaseNames(test)]
    return unittest.TestSuite(cases[int(shard)::int(count)])


if __name__ == "__main__":
    unittest.main()
