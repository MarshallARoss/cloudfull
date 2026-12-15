#!/usr/bin/env python3
#
# Cloudfull
#
# Copyright (C) 2026 Marshall Ross.
# SPDX-License-Identifier: GPL-3.0-or-later
#
"""Offline tests for the pure parts of scripts/ad_stills.py.
No Chrome, no network.

Run: python3 -m unittest scripts/test_ad_stills.py -v
"""
import argparse, os, struct, sys, tempfile, unittest, zlib

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ad_stills as A  # noqa: E402


class ParsePhrases(unittest.TestCase):
    def test_skips_blank_and_comment_lines(self):
        text = "# header\n\nClean your cloud\n   \n  # indented comment\nHopescroll\n"
        self.assertEqual(A.parse_phrases(text), ["Clean your cloud", "Hopescroll"])

    def test_keeps_text_exactly(self):
        text = "Video organization that’s private, effective, familiar, and fun\nstop PAYING $30/mo!\n"
        self.assertEqual(A.parse_phrases(text), [
            "Video organization that’s private, effective, familiar, and fun",
            "stop PAYING $30/mo!"])

    def test_hash_inside_phrase_is_kept(self):
        self.assertEqual(A.parse_phrases("We're #1\n"), ["We're #1"])

    def test_example_file_has_five_phrases(self):
        path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "ad_stills_phrases.example.txt")
        with open(path, encoding="utf-8") as f:
            self.assertEqual(len(A.parse_phrases(f.read())), 5)


class LineBreaks(unittest.TestCase):
    def test_pipe_splits_lines(self):
        self.assertEqual(A.phrase_lines("Stop paying|$30/mo|for iCloud"), ["Stop paying", "$30/mo", "for iCloud"])

    def test_pipe_becomes_br_and_text_is_escaped(self):
        self.assertEqual(A.phrase_html('A <b> & "x"|next'), "A &lt;b&gt; &amp; &quot;x&quot;<br>next")

    def test_no_pipe_is_one_line(self):
        self.assertEqual(A.phrase_html("Hopescroll"), "Hopescroll")


class Names(unittest.TestCase):
    def test_slug_basic(self):
        self.assertEqual(A.slugify("Stop paying $30/mo for iCloud"), "stop-paying-30-mo-for-icloud")

    def test_slug_drops_apostrophes_and_non_ascii(self):
        self.assertEqual(A.slugify("That’s café time"), "thats-cafe-time")

    def test_slug_max_length_at_word_boundary(self):
        slug = A.slugify("Video organization that’s private, effective, familiar, and fun")
        self.assertEqual(slug, "video-organization-thats-private")
        self.assertLessEqual(len(slug), 40)

    def test_slug_long_single_word_is_cut(self):
        self.assertEqual(len(A.slugify("x" * 100)), 40)

    def test_slug_empty_falls_back(self):
        self.assertEqual(A.slugify("!!! ☁"), "phrase")

    def test_output_name(self):
        self.assertEqual(A.output_name(3, "Clean your cloud", "vertical", "white"),
                         "03_clean-your-cloud_vertical_white.png")


class Options(unittest.TestCase):
    def test_defaults(self):
        a = A.build_parser().parse_args(["p.txt"])
        self.assertEqual((a.text, a.shape, a.bg, a.out, a.brand),
                         ("black", "both", "#81D3FE", "ad-stills-out", "Cloudfull.app"))

    def test_both_expands(self):
        self.assertEqual(A.expand_choice("both", A.TEXT_COLORS), ["black", "white"])
        self.assertEqual(A.expand_choice("both", A.SHAPES), ["square", "vertical"])
        self.assertEqual(A.expand_choice("white", A.TEXT_COLORS), ["white"])

    def test_bad_choice_rejected(self):
        with self.assertRaises(SystemExit):
            A.build_parser().parse_args(["p.txt", "--text", "red"])

    def test_hex_colour(self):
        self.assertEqual(A.hex_color("#2b6cb0"), "#2B6CB0")
        for bad in ("2b6cb0", "#12345", "#GGGGGG", "red"):
            with self.assertRaises(argparse.ArgumentTypeError):
                A.hex_color(bad)

    def test_shape_sizes(self):
        self.assertEqual((A.SHAPES["square"]["w"], A.SHAPES["square"]["h"]), (1080, 1080))
        self.assertEqual((A.SHAPES["vertical"]["w"], A.SHAPES["vertical"]["h"]), (1080, 1350))


class PngSize(unittest.TestCase):
    def _png(self, w, h):
        ihdr = struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)
        chunk = struct.pack(">I", len(ihdr)) + b"IHDR" + ihdr + struct.pack(">I", zlib.crc32(b"IHDR" + ihdr))
        return b"\x89PNG\r\n\x1a\n" + chunk

    def test_reads_header(self):
        with tempfile.NamedTemporaryFile(suffix=".png", delete=False) as f:
            f.write(self._png(1080, 1350))
        try:
            self.assertEqual(A.png_size(f.name), (1080, 1350))
        finally:
            os.unlink(f.name)

    def test_not_png(self):
        with tempfile.NamedTemporaryFile(suffix=".png", delete=False) as f:
            f.write(b"not a png at all, just text bytes")
        try:
            self.assertIsNone(A.png_size(f.name))
        finally:
            os.unlink(f.name)


class Page(unittest.TestCase):
    def test_page_has_phrase_colours_and_fit_script(self):
        page = A.build_page("Stop paying|$30/mo", "square", "#FFFFFF", "#2B6CB0", "Cloudfull.app", None)
        self.assertIn("Stop paying<br>$30/mo", page)
        self.assertIn("color:#FFFFFF", page)
        self.assertIn("background:#2B6CB0", page)
        self.assertIn("document.fonts.ready", page)
        self.assertIn("text-wrap:balance", page)
        self.assertIn("-apple-system", page)


if __name__ == "__main__":
    unittest.main()
