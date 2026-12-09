#!/usr/bin/env python3
"""Make Texel/Resources/mame_all_sets.bin: every MAME arcade set name (not only the ones the core runs), so the importer
can tell an arcade ROM set it can't run from a ZIP of console games and say which driver it needs.

Usage: make_all_sets.py mame0289lx.zip|mame0289.xml [output]

Kept: machines that take coins (arcade boards) and BIOS sets, with ROMs to load. One line per set,
"name<TAB>driver<TAB>flags<TAB>description", flags "n" for a Neo Geo game (it or its parent runs on the neogeo BIOS).
The text is compressed with raw DEFLATE (Apple's COMPRESSION_ZLIB reads it). The listxml is data from MAME's release
(github.com/mamedev/mame/releases); no ROMs are involved.
"""
import sys, zipfile, zlib
import xml.etree.ElementTree as ET
from pathlib import Path

source = Path(sys.argv[1])
output = Path(sys.argv[2]) if len(sys.argv) > 2 else Path(__file__).resolve().parent.parent.parent / "Texel/Resources/mame_all_sets.bin"

def open_xml():
    if source.suffix.lower() == ".zip":
        archive = zipfile.ZipFile(source)
        return archive.open(next(n for n in archive.namelist() if n.endswith(".xml")))
    return open(source, "rb")

rows, romof = {}, {}
version = None
with open_xml() as stream:
    for event, element in ET.iterparse(stream, events=("start", "end")):
        if event == "start":
            if element.tag == "mame" and version is None:
                version = (element.get("build") or "").split(" ")[0]
            continue
        if element.tag != "machine":
            continue
        name = element.get("name")
        inputs = element.find("input")
        arcade = inputs is not None and inputs.get("coins") not in (None, "0")
        has_roms = element.find("rom") is not None
        if element.get("isdevice") != "yes" and has_roms and (arcade or element.get("isbios") == "yes"):
            driver = Path(element.get("sourcefile") or "").stem
            description = (element.findtext("description") or name).replace("\t", " ").replace("\n", " ")
            rows[name] = [driver, description]
            romof[name] = element.get("romof")
        element.clear()

def neo(name):
    for _ in range(8):
        if name is None: return False
        if name == "neogeo": return True
        name = romof.get(name)
    return False

lines = [f"# MAME {version}"] + [f"{n}\t{d}\t{'n' if neo(n) else ''}\t{t}" for n, (d, t) in sorted(rows.items())]
text = ("\n".join(lines) + "\n").encode("utf-8")
packer = zlib.compressobj(9, zlib.DEFLATED, -15)
data = packer.compress(text) + packer.flush()
output.write_bytes(data)
print(f"MAME {version}: {len(rows)} arcade sets, {len(text)//1024} KB text -> {output} ({len(data)//1024} KB)")
