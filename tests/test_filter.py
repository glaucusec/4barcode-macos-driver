#!/usr/bin/env python3
import pathlib
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
FILTER = ROOT / "build" / "rasterto4barcode-tspl"
GENERATOR = ROOT / "build" / "make_test_raster"
GRAY_GENERATOR = ROOT / "build" / "make_gray_raster"


class FilterTests(unittest.TestCase):
    def run_filter(self, options="", raster_copies=1, argv_copies=1):
        with tempfile.TemporaryDirectory() as directory:
            raster = pathlib.Path(directory) / "page.ras"
            subprocess.run([GENERATOR, raster, str(raster_copies)], check=True)
            return subprocess.run(
                [FILTER, "1", "test", "fixture", str(argv_copies), options,
                 raster],
                check=True,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )

    def halftone_gradient(self, mode, width=64, height=256):
        """Returns the filter's dark-dot rows for a white-to-black gradient."""
        luma = bytes(255 - y * 255 // (height - 1)
                     for y in range(height) for _ in range(width))
        stride = (width + 7) // 8
        with tempfile.TemporaryDirectory() as directory:
            raster = pathlib.Path(directory) / "gray.ras"
            subprocess.run([GRAY_GENERATOR, raster, str(width), str(height)],
                           input=luma, check=True)
            tspl = subprocess.run(
                [FILTER, "1", "test", "fixture", "1", f"HalftoneType={mode}",
                 raster],
                check=True, stdout=subprocess.PIPE,
                stderr=subprocess.PIPE).stdout
        header = f"BITMAP 0,0,{stride},{height},0,".encode()
        start = tspl.index(header) + len(header)
        data = bytes(b ^ 0xFF for b in tspl[start:start + stride * height])
        return [[(data[y * stride + x // 8] >> (7 - x % 8)) & 1
                 for x in range(width)] for y in range(height)]

    @staticmethod
    def lone_dot_share(dots, rows):
        """Share of printed dots with no printed dot above, below, left or
        right. A thermal head prints such dots weakly or not at all."""
        lone = total = 0
        for y in rows:
            for x in range(1, len(dots[0]) - 1):
                if dots[y][x]:
                    total += 1
                    lone += not (dots[y][x - 1] or dots[y][x + 1] or
                                 dots[y - 1][x] or dots[y + 1][x])
        return lone / total

    def test_clustered_halftone_has_no_lone_dots_in_mid_greys(self):
        mid = range(77, 179)  # 30% to 70% grey on a 256-row gradient
        clustered = self.halftone_gradient("Clustered")
        self.assertEqual(self.lone_dot_share(clustered, mid), 0)
        # The dispersed halftones form a checkerboard near 50% grey.
        self.assertGreater(self.lone_dot_share(
            self.halftone_gradient("Ordered"), mid), 0.3)

    def test_clustered_halftone_keeps_tone(self):
        dots = self.halftone_gradient("Clustered")
        for start in range(0, 256, 32):
            rows = dots[start:start + 32]
            printed = sum(map(sum, rows)) / (len(rows) * len(rows[0]))
            wanted = sum(y / 255 for y in range(start, start + 32)) / 32
            self.assertAlmostEqual(printed, wanted, delta=0.05)

    def test_native_architecture(self):
        result = subprocess.run(["file", FILTER], check=True, text=True,
                                stdout=subprocess.PIPE)
        self.assertIn("arm64", result.stdout)
        self.assertNotIn("x86_64", result.stdout)

    def test_emits_tspl2_and_expected_bitmap_dimensions(self):
        result = self.run_filter(
            "MediaMethod=Direct PaperType=LabelGaps GapsHeight=3 "
            "PrintSpeed=4 Darkness=8"
        )
        output = result.stdout
        self.assertIn(b"SIZE 2.0 mm, 1.0 mm\r\n", output)
        self.assertIn(b"GAP 3 mm, 0 mm\r\n", output)
        self.assertIn(b"SET RIBBON OFF\r\n", output)
        self.assertIn(b"SPEED 4\r\nDENSITY 8\r\n", output)
        marker = b"BITMAP 0,0,2,8,0,"
        start = output.index(marker) + len(marker)
        bitmap = output[start:start + 16]
        self.assertEqual(len(bitmap), 16)
        # Clean-room oracle capture from the vendor filter. TSPL2 encodes a
        # printed dot as 0 and white as 1.
        self.assertEqual(
            bitmap,
            bytes.fromhex("77 77 ae ee dd dd ab bb 77 77 ea ee dd dd ba bb"),
        )
        self.assertTrue(output.endswith(b"\r\nPRINT 1,1\r\n"))

    def test_black_mark_and_transfer_options(self):
        result = self.run_filter(
            "MediaMethod=Transfer PaperType=LabelMark GapsHeight=4 "
            "PostAction=Cut PrintSpeed=6 Darkness=12"
        )
        self.assertIn(b"BLINE 4 mm, 0 mm\r\n", result.stdout)
        self.assertIn(b"SET RIBBON ON\r\n", result.stdout)
        self.assertIn(b"SET CUTTER ON\r\n", result.stdout)

    def test_version(self):
        result = subprocess.run([FILTER, "--version"], check=True, text=True,
                                stdout=subprocess.PIPE)
        self.assertRegex(result.stdout, r"^rasterto4barcode-tspl 0\.1\.1")

    def test_raster_copy_count_overrides_job_copy_count(self):
        result = self.run_filter(raster_copies=1, argv_copies=5)
        self.assertTrue(result.stdout.endswith(b"\r\nPRINT 1,1\r\n"))

    def test_raster_copy_count_is_safely_bounded(self):
        result = self.run_filter(raster_copies=999999, argv_copies=1)
        self.assertTrue(result.stdout.endswith(b"\r\nPRINT 1,999\r\n"))

    def test_job_copy_count_is_fallback_for_missing_raster_count(self):
        result = self.run_filter(raster_copies=0, argv_copies=7)
        self.assertTrue(result.stdout.endswith(b"\r\nPRINT 1,7\r\n"))


if __name__ == "__main__":
    unittest.main(verbosity=2)
