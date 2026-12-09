#!/usr/bin/env python3
"""Make Texel/Resources/arcade_games.json: the games the arcade core (MAME) can run, from MAME's own -listxml.

Usage: make_game_list.py mame0289lx.zip|mame0289.xml [sources.txt] [output.json]

Only machines from the driver files in sources.txt (the ones compiled into the core by Tools/build_core_arcade.sh)
are kept, plus the BIOS and device sets they need. Per set:
  t title, y year, m maker, p parent (clone of), b BIOS set, r screen rotation (90/270 = vertical),
  k buttons, n players, s driver status (g good, i imperfect, p preliminary), v 1 when save states work,
  x "bios" or "device" for sets that are not games, d device sets with their own ROMs (qsound...),
  c CRC32s of the ROMs the set needs (not the selectable BIOS ROMs, not undumped ones), h CHD disk names (u: those MAME has no dump of, q: only a bad dump),
  i controls other than a joystick ("lightgun" marks a light-gun game).
The listxml is data from MAME's release (github.com/mamedev/mame/releases); no ROMs are involved.
"""
import json
import sys
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path

here = Path(__file__).resolve().parent
source = Path(sys.argv[1])
sources_file = Path(sys.argv[2]) if len(sys.argv) > 2 else here / "sources.txt"
output = Path(sys.argv[3]) if len(sys.argv) > 3 else here.parent.parent / "Texel/Resources/arcade_games.json"

wanted = set()
for line in sources_file.read_text().splitlines():
    line = line.strip()
    if line and not line.startswith("#"):
        wanted.add(line.removeprefix("src/mame/"))


def open_xml():
    if source.suffix.lower() == ".zip":
        archive = zipfile.ZipFile(source)
        return archive.open(next(n for n in archive.namelist() if n.endswith(".xml")))
    return open(source, "rb")


# Drivers whose discs MAME lists as undumped (no checksum) but still opens by name: American Laser Games' laserdiscs,
# which players capture themselves. The core loads such a CHD without checking it, so the game list names it.
listed_undumped = {"amiga/alg.cpp"}

version = None
machines = {}
devices = {}  # name -> (has roms, device refs)
with open_xml() as stream:
    for event, element in ET.iterparse(stream, events=("start", "end")):
        if event == "start":
            if element.tag == "mame" and version is None:
                version = (element.get("build") or "").split(" ")[0]
            continue
        if element.tag != "machine":
            continue
        name = element.get("name")
        roms = [r for r in element.findall("rom") if r.get("status") != "nodump" and r.get("crc") and r.get("optional") != "yes"]
        refs = sorted({d.get("name") for d in element.findall("device_ref")})
        if element.get("isdevice") == "yes":
            if roms:
                devices[name] = {"t": element.findtext("description") or name, "x": "device",
                                 "c": " ".join(sorted({r.get("crc") for r in roms}))}
            element.clear()
            continue
        if element.get("sourcefile") not in wanted:
            element.clear()
            continue
        entry = {"t": element.findtext("description") or name, "y": element.findtext("year") or "",
                 "m": element.findtext("manufacturer") or ""}
        if element.get("cloneof"):
            entry["p"] = element.get("cloneof")
        if element.get("romof") and element.get("romof") != element.get("cloneof"):
            entry["b"] = element.get("romof")
        if element.get("isbios") == "yes":
            entry["x"] = "bios"
        display = element.find("display")
        if display is not None and display.get("rotate") not in (None, "0"):
            entry["r"] = int(display.get("rotate"))
        inputs = element.find("input")
        if inputs is not None:
            entry["n"] = int(inputs.get("players") or 0)
            buttons = [int(c.get("buttons") or 0) for c in inputs.findall("control")]
            if buttons and max(buttons):
                entry["k"] = max(buttons)
            kinds = sorted({c.get("type") for c in inputs.findall("control")} - {"joy", None})
            if kinds:
                entry["i"] = " ".join(kinds)
        driver = element.find("driver")
        if driver is not None:
            entry["s"] = (driver.get("status") or "good")[0]
            if driver.get("savestate") == "supported":
                entry["v"] = 1
        crcs = sorted({r.get("crc") for r in roms if not r.get("bios")})
        # A BIOS set made only of selectable BIOS ROMs (alg_bios: one Kickstart) is still recognised by them.
        if not crcs and element.get("isbios") == "yes":
            crcs = sorted({r.get("crc") for r in roms})
        if crcs:
            entry["c"] = " ".join(crcs)
        disks = [d.get("name") for d in element.findall("disk") if d.get("optional") != "yes"
                 and (d.get("status") != "nodump" or element.get("sourcefile") in listed_undumped)]
        if disks:
            entry["h"] = " ".join(disks)
            # Discs MAME has no dump of (u) or only a bad one (q): the game page says so instead of asking for a file.
            status = {d.get("name"): d.get("status") for d in element.findall("disk")}
            undumped = [d for d in disks if status.get(d) == "nodump"]
            imperfect = [d for d in disks if status.get(d) == "baddump"]
            if undumped:
                entry["u"] = " ".join(undumped)
            if imperfect:
                entry["q"] = " ".join(imperfect)
        entry["_refs"] = refs
        machines[name] = entry
        element.clear()

# Device sets with ROMs that the kept games need (qsound.zip for CPS2...).
needed_devices = set()
for entry in machines.values():
    refs = [r for r in entry.pop("_refs") if r in devices]
    if refs:
        entry["d"] = " ".join(refs)
        needed_devices.update(refs)
for name in sorted(needed_devices):
    machines.setdefault(name, devices[name])

output.parent.mkdir(parents=True, exist_ok=True)
with open(output, "w", encoding="utf-8", newline="\n") as file:
    json.dump({"mame": version, "sets": machines}, file, ensure_ascii=False, separators=(",", ":"), sort_keys=True)
games = sum(1 for e in machines.values() if "x" not in e)
print(f"MAME {version}: {games} games, {len(machines) - games} BIOS/device sets -> {output} ({output.stat().st_size // 1024} KB)")
