#!/usr/bin/env python3
"""Build a monochrome "Segoe UI Emoji" font from OpenMoji for LINE under Wine.

Usage:
    python3 make_seguiemj.py OpenMoji-color-glyf_colr_0.ttf OpenMoji-black-glyf.ttf seguiemj.ttf

Both input fonts come from openmoji-font.zip of an OpenMoji release
(https://github.com/hfg-gmuend/openmoji/releases). Requires fonttools.

Why each step is needed (tested with kron4ek-wine-11.6 + LINE's Qt 6.6):
  1. LINE asks for the family "Segoe UI Emoji" by name, so the font is renamed.
  2. In the COLR font every base glyph is an invisible placeholder; the drawing
     lives in colour layers. The base glyphs get the black-glyf outlines instead.
  3. LINE's colour path draws nothing under Wine, so COLR/CPAL are removed and
     LINE falls back to plain outlines (black-and-white emoji).
"""
import sys

from fontTools.pens.areaPen import AreaPen
from fontTools.pens.recordingPen import DecomposingRecordingPen
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib import TTFont

FAMILY = "Segoe UI Emoji"


def rename(font):
    name = font["name"]
    for rec in list(name.names):
        if rec.nameID in (1, 4, 16, 17, 21, 22):
            name.removeNames(nameID=rec.nameID)
    name.removeNames(nameID=6)
    for pid, eid, lid in ((3, 1, 0x409), (1, 0, 0)):
        name.setName(FAMILY, 1, pid, eid, lid)
        name.setName("Regular", 2, pid, eid, lid)
        name.setName(FAMILY, 4, pid, eid, lid)
        name.setName("SegoeUIEmoji", 6, pid, eid, lid)


def fill_base_glyphs(color, black):
    cgs, bgs = color.getGlyphSet(), black.getGlyphSet()
    glyf, hmtx = color["glyf"], color["hmtx"]
    bases = set(color["COLR"].ColorLayers) | set(color.getBestCmap().values())
    filled = 0
    for n in sorted(bases):
        area = AreaPen(cgs)
        cgs[n].draw(area)
        if abs(area.value) > 0 or n not in bgs:
            continue
        rec = DecomposingRecordingPen(bgs)
        bgs[n].draw(rec)
        pen = TTGlyphPen(None)
        rec.replay(pen)
        g = pen.glyph()
        g.recalcBounds(glyf)
        glyf[n] = g
        hmtx[n] = (hmtx[n][0], getattr(g, "xMin", 0))
        filled += 1
    return filled


def main(color_path, black_path, out_path):
    color, black = TTFont(color_path), TTFont(black_path)
    rename(color)
    filled = fill_base_glyphs(color, black)
    del color["COLR"]
    del color["CPAL"]
    color.save(out_path)
    print(f"{out_path}: family {FAMILY!r}, {filled} glyphs filled, colour tables removed")


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    main(*sys.argv[1:])
