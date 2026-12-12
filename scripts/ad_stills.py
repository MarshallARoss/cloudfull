#!/usr/bin/env python3
#
# Cloudfull
#
# Copyright (C) 2026 Marshall Ross.
# SPDX-License-Identifier: GPL-3.0-or-later
#
"""Renders ad still images (PNG) from a list of phrases.

Each still: a #81D3FE background with four faint white clouds, the
Cloudfull icon tile, the phrase as the biggest text, and the brand line
under it. The phrase size is fitted in the page so every phrase fits,
from one word to a long sentence.

Phrase file: one phrase per line. Blank lines and lines that start with
`#` are skipped. A `|` inside a phrase forces a line break. Phrases are
used exactly as written.

Usage:
  python3 scripts/ad_stills.py scripts/ad_stills_phrases.example.txt
  python3 scripts/ad_stills.py phrases.txt --text both --shape both
  python3 scripts/ad_stills.py phrases.txt --text white --bg '#2B6CB0' --out /tmp/stills

Output: <out>/NN_slug_<shape>_<text>.png, for example
  ad-stills-out/01_stop-paying-30-mo-for-icloud_square_black.png
Shapes: square 1080x1080, vertical 1080x1350.

Needs Google Chrome (rendered headless with a throwaway profile) and,
for the exact look, /Library/Fonts/SF-Pro-Display-{Bold,Black}.otf.
Python 3 standard library only.
"""
import argparse
import html
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import unicodedata

CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
FONT_DIR = "/Library/Fonts"
FONT_FILES = {700: "SF-Pro-Display-Bold.otf", 900: "SF-Pro-Display-Black.otf"}

BG_DEFAULT = "#81D3FE"
TEXT_COLORS = {"black": "#1B1E2D", "white": "#FFFFFF"}

# Layout per shape. The square and vertical values match the approved samples.
SHAPES = {
    "square": {"w": 1080, "h": 1080, "tile": 230, "radius": 51, "cloud": (184, 121),
               "shadow": "0 11px 36px", "gap": 44, "max_font": 150, "brand_font": 54,
               "clouds": [(-90, 20, 330, 217, 0.26), (830, 70, 300, 197, 0.22),
                          (-60, 850, 300, 197, 0.30), (820, 870, 280, 184, 0.20)]},
    "vertical": {"w": 1080, "h": 1350, "tile": 280, "radius": 62, "cloud": (224, 147),
                 "shadow": "0 14px 44px", "gap": 56, "max_font": 158, "brand_font": 57,
                 "clouds": [(-90, 20, 330, 217, 0.26), (830, 70, 300, 197, 0.22),
                            (-60, 1120, 300, 197, 0.30), (820, 1140, 280, 184, 0.20)]},
}
SIDE_PAD = 70       # px, left and right safe margin
VERT_PAD = 60       # px, top and bottom safe margin
MIN_FONT = 24       # px, the fit never goes below this

# The owner's cloud art (viewBox 0 0 844 556, drawn flipped).
CLOUD_BODY = (
    "M426 541 c-20 -3 -30 -5 -47 -11 -40 -14 -77 -40 -100 -73 l-4 -5 -6 1 c-3 0 -12 0 -19 0 "
    "-28 0 -55 -9 -77 -25 -32 -22 -52 -53 -57 -86 l-1 -8 -9 -5 c-33 -16 -59 -42 -76 -76 -12 -25 "
    "-17 -45 -16 -73 0 -25 3 -43 12 -63 22 -54 69 -91 129 -102 10 -1 21 -1 267 -1 l256 0 13 2 "
    "c22 4 42 11 61 23 55 34 86 99 77 163 -5 36 -19 67 -44 93 -13 14 -28 25 -46 35 -2 2 -3 3 -3 7 "
    "-3 18 -8 32 -17 46 -16 24 -45 40 -71 40 l-7 0 -3 7 c-5 11 -18 29 -29 42 -40 44 -99 70 -160 70 "
    "-10 0 -20 -1 -23 -1z")
EYE_LEFT = ("M330 320 c-11 -4 -18 -12 -18 -24 0 -8 2 -13 6 -18 9 -10 23 -11 33 -1 9 10 9 23 2 34 "
            "-6 7 -16 11 -23 9z")
EYE_RIGHT = ("M504 320 c-14 -3 -22 -20 -16 -35 5 -14 20 -19 32 -12 4 3 6 5 9 10 4 8 4 15 0 24 "
             "-3 7 -8 10 -15 13 -5 1 -5 1 -10 0z")
SMILE = ("M285 233 c-5 -4 -3 -14 5 -30 12 -25 34 -47 63 -61 20 -10 36 -14 58 -16 62 -5 123 28 147 81 "
         "5 11 7 19 6 23 -1 4 -3 5 -7 5 -4 0 -5 -3 -6 -9 -2 -9 -12 -26 -23 -39 -19 -22 -46 -37 -78 -44 "
         "-15 -3 -39 -3 -54 0 -21 4 -37 11 -54 22 -24 17 -42 41 -46 62 -1 3 -2 6 -2 7 -2 1 -8 1 -9 -1z")

HEX_RE = re.compile(r"^#(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{6})$")


# ---------- pure parts (tested in scripts/test_ad_stills.py) ----------

def parse_phrases(text):
    """Returns the phrases in a phrase file's text, in order.
    Skips blank lines and lines that start with '#' (after leading spaces)."""
    out = []
    for line in text.splitlines():
        s = line.strip()
        if not s or s.startswith("#"):
            continue
        out.append(s)
    return out


def phrase_lines(phrase):
    """Splits a phrase at '|' into the lines that are forced apart."""
    return [part.strip() for part in phrase.split("|") if part.strip()]


def phrase_html(phrase):
    """HTML for the phrase: escaped text, '|' becomes <br>."""
    return "<br>".join(html.escape(line, quote=True) for line in phrase_lines(phrase))


def slugify(phrase, max_len=40):
    """Lowercase ASCII words joined by '-', cut at a word boundary."""
    s = unicodedata.normalize("NFKD", phrase).encode("ascii", "ignore").decode("ascii").lower()
    s = s.replace("'", "")
    words = re.findall(r"[a-z0-9]+", s)
    slug = ""
    for word in words:
        nxt = word if not slug else slug + "-" + word
        if len(nxt) > max_len:
            if not slug:
                slug = word[:max_len]
            break
        slug = nxt
    return slug or "phrase"


def output_name(index, phrase, shape, text):
    """NN_slug_<shape>_<text>.png; index is 1-based line order."""
    return "%02d_%s_%s_%s.png" % (index, slugify(phrase), shape, text)


def expand_choice(value, choices):
    """'both' -> all choices, else a one-item list."""
    return list(choices) if value == "both" else [value]


def hex_color(value):
    """argparse type for a #RGB or #RRGGBB colour."""
    if not HEX_RE.match(value):
        raise argparse.ArgumentTypeError("not a hex colour like #81D3FE: %r" % value)
    return value.upper()


def png_size(path):
    """(width, height) from a PNG file's IHDR header, or None."""
    with open(path, "rb") as f:
        head = f.read(24)
    if len(head) < 24 or head[:8] != b"\x89PNG\r\n\x1a\n" or head[12:16] != b"IHDR":
        return None
    return struct.unpack(">II", head[16:24])


def build_parser():
    p = argparse.ArgumentParser(
        description="Render Cloudfull ad still images (PNG) from a phrases file, "
                    "through headless Google Chrome.",
        epilog="Phrase file: one phrase per line; blank lines and lines that start "
               "with '#' are skipped; '|' forces a line break. Output names: "
               "NN_slug_<shape>_<text>.png.")
    p.add_argument("phrases", help="text file with one phrase per line")
    p.add_argument("--text", choices=["black", "white", "both"], default="black",
                   help="text colour: black (#1B1E2D), white (#FFFFFF), or both (default: black)")
    p.add_argument("--shape", choices=["square", "vertical", "both"], default="both",
                   help="square 1080x1080, vertical 1080x1350, or both (default: both)")
    p.add_argument("--bg", type=hex_color, default=BG_DEFAULT,
                   help="background and tile colour as hex (default: %s)" % BG_DEFAULT)
    p.add_argument("--out", default="ad-stills-out",
                   help="output folder, created if missing (default: ./ad-stills-out)")
    p.add_argument("--brand", default="Cloudfull.app",
                   help="small line under the phrase (default: Cloudfull.app)")
    return p


# ---------- page ----------

def font_faces():
    """@font-face rules for SF Pro Display, or None if a file is missing."""
    rules = []
    for weight, name in FONT_FILES.items():
        path = os.path.join(FONT_DIR, name)
        if not os.path.isfile(path):
            return None
        rules.append("@font-face{font-family:'SF Pro Display';src:url('file://%s');"
                     "font-weight:%d;font-style:normal;}" % (path, weight))
    return "\n".join(rules)


def _cloud_svg(fill):
    return ('<svg viewBox="0 0 844 556" width="100%%" height="100%%">'
            '<g transform="translate(0,556) scale(1,-1)"><g fill="%s"><path d="%s"/></g></g></svg>'
            % (fill, CLOUD_BODY))


def _icon_svg():
    return ('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 844 556" width="100%%" height="100%%">'
            '<g transform="translate(0,556) scale(1,-1)">'
            '<g fill="#F4F4F4"><path d="%s"/></g>'
            '<g fill="#21261B"><path d="%s"/><path d="%s"/><path d="%s"/></g>'
            '</g></svg>' % (CLOUD_BODY, EYE_LEFT, EYE_RIGHT, SMILE))


def build_page(phrase, shape, text_color, bg, brand, faces):
    s = SHAPES[shape]
    family = "'SF Pro Display', -apple-system, sans-serif" if faces else "-apple-system, sans-serif"
    clouds = "".join(
        '<div style="position:absolute;left:%dpx;top:%dpx;width:%dpx;height:%dpx;opacity:%s">%s</div>'
        % (x, y, w, h, op, _cloud_svg("#FFFFFF")) for (x, y, w, h, op) in s["clouds"])
    cw, ch = s["cloud"]
    return """<!DOCTYPE html><html><head><meta charset="utf-8"><style>
%(faces)s
*{margin:0;padding:0;box-sizing:border-box}
html,body{width:%(w)dpx;height:%(h)dpx;overflow:hidden;background:%(bg)s}
.c{position:relative;width:%(w)dpx;height:%(h)dpx;background:%(bg)s;overflow:hidden}
.w{position:absolute;inset:%(vp)dpx %(sp)dpx;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:%(gap)dpx;text-align:center}
.t{flex:none;width:%(tile)dpx;height:%(tile)dpx;border-radius:%(radius)dpx;background:%(bg)s;box-shadow:%(shadow)s rgba(27,30,45,.28);display:flex;align-items:center;justify-content:center}
.h{flex:none;width:100%%;font-family:%(family)s;font-weight:900;font-size:%(max_font)dpx;line-height:1.04;color:%(fg)s;letter-spacing:-0.02em;text-wrap:balance;overflow-wrap:normal;word-break:normal}
.b{flex:none;font-family:%(family)s;font-weight:700;font-size:%(brand_font)dpx;color:%(fg)s;letter-spacing:-0.01em;white-space:nowrap}
</style></head><body><div class="c">%(clouds)s<div class="w" id="w">
<div class="t"><div style="width:%(cw)dpx;height:%(ch)dpx">%(icon)s</div></div>
<div class="h" id="h">%(phrase)s</div>
<div class="b" id="b">%(brand)s</div>
</div></div><script>
(async function(){
  try { await document.fonts.ready; } catch (e) {}
  var w = document.getElementById('w'), h = document.getElementById('h');
  function fits(){
    // No word wider than the text box, and the whole stack inside the safe area.
    var stack = 0, kids = w.children;
    for (var i = 0; i < kids.length; i++) stack += kids[i].getBoundingClientRect().height;
    stack += %(gap)d * (kids.length - 1);
    return h.scrollWidth <= h.clientWidth + 0.5 && stack <= w.clientHeight + 0.5;
  }
  var size = %(max_font)d;
  h.style.fontSize = size + 'px';
  while (!fits() && size > %(min_font)d) { size -= 1; h.style.fontSize = size + 'px'; }
  // The phrase stays the biggest text: shrink the brand line under it if needed.
  if (size <= %(brand_font)d) document.getElementById('b').style.fontSize = Math.floor(size * 0.8) + 'px';
  document.documentElement.setAttribute('data-fit', fits() ? 'ok' : 'fail');
  document.documentElement.setAttribute('data-size', String(size));
})();
</script></body></html>""" % {
        "faces": faces or "", "w": s["w"], "h": s["h"], "bg": bg, "vp": VERT_PAD, "sp": SIDE_PAD,
        "gap": s["gap"], "tile": s["tile"], "radius": s["radius"], "shadow": s["shadow"],
        "family": family, "max_font": s["max_font"], "min_font": MIN_FONT, "fg": text_color,
        "brand_font": s["brand_font"], "clouds": clouds, "cw": cw, "ch": ch, "icon": _icon_svg(),
        "phrase": phrase_html(phrase), "brand": html.escape(brand, quote=True)}


# ---------- render ----------

def render(html_path, png_path, width, height, profile_dir):
    """Screenshots the page with headless Chrome.
    Returns (ok, fit_attr, phrase_px, stderr)."""
    cmd = [CHROME, "--headless=new", "--disable-gpu", "--hide-scrollbars",
           "--no-first-run", "--no-default-browser-check", "--allow-file-access-from-files",
           "--user-data-dir=" + profile_dir, "--force-device-scale-factor=1",
           "--window-size=%d,%d" % (width, height), "--virtual-time-budget=5000",
           "--screenshot=" + png_path, "--dump-dom", "file://" + html_path]
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=120)
    except subprocess.TimeoutExpired:
        return False, None, None, "timed out"
    fit = re.search(r'data-fit="(\w+)"', r.stdout)
    px = re.search(r'data-size="(\d+)"', r.stdout)
    return (r.returncode == 0 and os.path.isfile(png_path), fit.group(1) if fit else None,
            px.group(1) if px else None, r.stderr)


def main(argv=None):
    args = build_parser().parse_args(argv)
    if not os.path.isfile(CHROME):
        print("error: Google Chrome not found at %s" % CHROME, file=sys.stderr)
        return 2
    try:
        with open(args.phrases, encoding="utf-8") as f:
            phrases = parse_phrases(f.read())
    except OSError as e:
        print("error: cannot read phrases file: %s" % e, file=sys.stderr)
        return 2
    if not phrases:
        print("error: no phrases in %s" % args.phrases, file=sys.stderr)
        return 2
    faces = font_faces()
    if faces is None:
        print("warning: SF Pro Display Bold/Black not found in %s; using -apple-system" % FONT_DIR,
              file=sys.stderr)

    out_dir = os.path.abspath(args.out)
    os.makedirs(out_dir, exist_ok=True)
    work = tempfile.mkdtemp(prefix="ad-stills-")
    failures = 0
    try:
        profile = os.path.join(work, "chrome-profile")
        for i, phrase in enumerate(phrases, 1):
            for shape in expand_choice(args.shape, SHAPES):
                for text in expand_choice(args.text, TEXT_COLORS):
                    name = output_name(i, phrase, shape, text)
                    page = os.path.join(work, name[:-4] + ".html")
                    with open(page, "w", encoding="utf-8") as f:
                        f.write(build_page(phrase, shape, TEXT_COLORS[text], args.bg, args.brand, faces))
                    # Render into the temp folder; only a checked PNG moves to --out,
                    # so a stale file there never passes as this run's output.
                    png = os.path.join(work, name)
                    w, h = SHAPES[shape]["w"], SHAPES[shape]["h"]
                    ok, fit, px, err = render(page, png, w, h, profile)
                    size = png_size(png) if ok else None
                    if not ok:
                        failures += 1
                        print("FAIL %s: Chrome render failed %s" % (name, (err or "").strip()[-300:]),
                              file=sys.stderr)
                    elif size != (w, h):
                        failures += 1
                        print("FAIL %s: size %s, expected %dx%d" % (name, size, w, h), file=sys.stderr)
                    elif fit != "ok":
                        failures += 1
                        print("FAIL %s: phrase does not fit (fit=%s)" % (name, fit), file=sys.stderr)
                    else:
                        dest = os.path.join(out_dir, name)
                        os.replace(png, dest)
                        print("wrote %s (%dx%d, phrase %spx)" % (dest, w, h, px))
    finally:
        shutil.rmtree(work, ignore_errors=True)
    if failures:
        print("%d render(s) failed" % failures, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
