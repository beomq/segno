# /// script
# requires-python = ">=3.12,<3.13"
# dependencies = ["verovio==6.4.1", "cairosvg==2.9.1"]
# ///
"""Render evaluation-only music in the working directory. Run alpha.cjs first."""

import itertools
import random
import re
import xml.etree.ElementTree as ET
from pathlib import Path

import cairosvg
import verovio


def alpha_pdfs():
    # Cairo does not load the SVG's embedded music font. Outline each Bravura
    # glyph from this alphaTab release so missing glyphs cannot become bars.
    ns = "{http://www.w3.org/2000/svg}"
    ET.register_namespace("", ns[1:-1])
    font = ET.parse("node_modules/@coderline/alphatab/dist/font/Bravura.svg")
    glyphs = {g.get("unicode"): g for g in font.iter(ns + "glyph")}
    files = sorted(Path("alpha").glob("*.svg"))
    if len(files) != 240:
        raise ValueError("Run alpha.cjs in an empty npm working directory first")
    for path in files:
        svg = ET.parse(path)
        for group in svg.iter(ns + "g"):
            if group.get("class") != "at":
                continue
            text = group.find(ns + "text")
            size = re.search(r"font-size: ([0-9.]+)%", text.get("style", ""))
            scale = 0.036 * (float(size[1]) * 0.01 if size else 1)
            symbols = [glyphs[c] for c in text.text]
            x = 0
            if text.get("text-anchor") == "middle":
                x = -sum(int(g.get("horiz-adv-x", 1000)) for g in symbols) / 2
            for glyph in symbols:
                ET.SubElement(
                    group,
                    ns + "path",
                    d=glyph.get("d", ""),
                    fill=text.get("fill", "black"),
                    transform=f"scale({scale} {-scale}) translate({x} 0)",
                )
                x += int(glyph.get("horiz-adv-x", 1000))
            group.remove(text)
        cairosvg.svg2pdf(bytestring=ET.tostring(svg.getroot()), write_to=str(path.with_suffix(".pdf")))


def measure(index, bar, variant):
    rng = random.Random(23 + index + 100 * variant)
    durations = rng.choice([(4, 4, 8, 8, 4), (8, 8, 8, 8, 4, 4), (2, 4, 4), (4, 4, 4, 4)])
    notes = "".join(f'<note pname="{rng.choice("defgabc")}" oct="{rng.choice((4, 5))}" dur="{d}"/>' for d in durations)
    return f'<measure n="{index + 1}" {bar}><staff n="1"><layer n="1">{notes}</layer></staff></measure>'


def verovio_pdfs():
    target = Path("verovio")
    target.mkdir(exist_ok=True)
    toolkit = verovio.toolkit()
    fonts = ("Leipzig", "Bravura", "Leland", "Gootville", "Petaluma")
    patterns = {
        "rep": ['left="rptstart"', "", 'right="rptboth"', "", 'right="rptend"', 'right="end"'],
        "plain": ["", 'right="dbl"', "", "", 'right="dbl"', 'right="end"'],
    }
    for font, lines, variant, pattern in itertools.product(fonts, (4, 5, 6), range(4), patterns):
        score = "".join(measure(i, bar, variant) for i, bar in enumerate(patterns[pattern]))
        mei = f"""<mei xmlns="http://www.music-encoding.org/ns/mei" meiversion="5.0">
<meiHead><fileDesc><titleStmt><title>Test</title></titleStmt><pubStmt/></fileDesc></meiHead>
<music><body><mdiv><score><scoreDef><staffGrp><staffDef n="1" lines="{lines}" clef.shape="G" clef.line="2"/></staffGrp></scoreDef>
<section>{score}</section>
</score></mdiv></body></music></mei>"""
        toolkit.setOptions(
            {
                "adjustPageWidth": True,
                "adjustPageHeight": True,
                "breaks": "none",
                "pageMarginTop": 90,
                "pageMarginBottom": 90,
                "font": font,
                "header": "none",
                "footer": "none",
            }
        )
        if not toolkit.loadData(mei):
            raise ValueError("Could not parse MEI")
        svg = toolkit.renderToSVG(1)
        if svg.count('class="staff"') != 6:
            raise ValueError("Expected six measures on a single system")
        output = target / f"{font}-{lines}-{variant}-{pattern}.pdf"
        cairosvg.svg2pdf(bytestring=svg.encode(), write_to=str(output))


if __name__ == "__main__":
    alpha_pdfs()
    verovio_pdfs()
