"""Turns a checkout into the app without the Switch engine, to check that the two stay separate.

Run from the top of the repository, before xcodegen, on a checkout that can be thrown away (CI does this for
engine "none"). The normal build never runs it, so it changes nothing there.
"""
import pathlib
import shutil

ENGINE = ["Texel/Emulation/Switch", "Texel/Import/SwitchCompressed.swift", "Texel/Import/SwitchPackage.swift",
          "Texel/Sync/SwitchSaves.swift"]
FRAMEWORKS = ["TexelSwitch", "libavutil", "libavcodec", "libswresample"]

for name in ENGINE + [f"Cores/{f}.xcframework" for f in FRAMEWORKS]:
    path = pathlib.Path(name)
    if not path.exists():
        raise SystemExit(f"{name} isn't there: update Tools/without-switch/apply.py")
    shutil.rmtree(path) if path.is_dir() else path.unlink()

project = pathlib.Path("project.yml")
text = project.read_text(encoding="utf-8")
for f in FRAMEWORKS:
    entry = f"      - framework: Cores/{f}.xcframework\n        embed: true\n        link: false\n"
    if text.count(entry) != 1:
        raise SystemExit(f"project.yml: no single entry for {f}")
    text = text.replace(entry, "")
project.write_text(text, encoding="utf-8", newline="\n")
shutil.copyfile("Tools/without-switch/NoSwitch.swift", "Texel/Emulation/NoSwitch.swift")
print("The Switch engine is out of this checkout.")
