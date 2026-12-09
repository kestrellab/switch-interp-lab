#!/usr/bin/env python3
"""Writes the two tiny test programs made for the boot tests (public domain, CC0):

  stripes.a26  Atari 2600, 4 KB: colour bars that scroll every frame and a steady tone on channel 0.
  stripes.sms  Master System, 32 KB: palette colour 0 rewritten all through the frame (moving stripes) and a PSG tone.

Run it from anywhere: python Tools/boot-tests/content/make_homebrew.py. The files are committed; this is their source.
"""
import os
import sys


class Asm:
    """Bytes with named labels and one-byte relative / two-byte absolute fix-ups."""

    def __init__(self, origin):
        self.origin, self.code, self.labels, self.fixups = origin, bytearray(), {}, []

    def label(self, name):
        self.labels[name] = self.origin + len(self.code)

    def db(self, *values):
        self.code += bytes(values)

    def rel(self, name):  # 8-bit branch offset from the byte after it
        self.fixups.append(("rel", len(self.code), name))
        self.code.append(0)

    def abs16(self, name):
        self.fixups.append(("abs", len(self.code), name))
        self.code += b"\0\0"

    def link(self):
        for kind, at, name in self.fixups:
            target = self.labels[name]
            if kind == "rel":
                offset = target - (self.origin + at + 1)
                assert -128 <= offset <= 127, name
                self.code[at] = offset & 0xFF
            else:
                self.code[at:at + 2] = target.to_bytes(2, "little")
        return bytes(self.code)


def atari2600():
    VSYNC, VBLANK, WSYNC, COLUBK, AUDC0, AUDF0, AUDV0 = 0x00, 0x01, 0x02, 0x09, 0x15, 0x17, 0x19
    a = Asm(0xF000)
    a.db(0x78, 0xD8)                    # sei; cld
    a.db(0xA9, 0x00, 0xAA)              # lda #0; tax
    a.label("clear")
    a.db(0x95, 0x00, 0xCA)              # sta $00,x; dex
    a.db(0xD0); a.rel("clear")          # bne clear
    a.db(0xA2, 0xFF, 0x9A)              # ldx #$ff; txs
    a.db(0xA9, 0x04, 0x85, AUDC0)       # pure tone
    a.db(0xA9, 0x10, 0x85, AUDF0)
    a.db(0xA9, 0x0F, 0x85, AUDV0)
    a.label("frame")
    a.db(0xA9, 0x02, 0x85, WSYNC, 0x85, VSYNC)          # vsync on, three lines
    a.db(0x85, WSYNC, 0x85, WSYNC, 0x85, WSYNC)
    a.db(0xA9, 0x00, 0x85, VSYNC)
    a.db(0xA9, 0x02, 0x85, VBLANK, 0xA2, 37)            # 37 lines of vertical blank
    a.label("vb")
    a.db(0x85, WSYNC, 0xCA, 0xD0); a.rel("vb")
    a.db(0xA9, 0x00, 0x85, VBLANK, 0xA2, 192)           # 192 visible lines
    a.label("line")
    a.db(0x8A, 0x18, 0x65, 0x80)                        # txa; clc; adc frame counter ($80)
    a.db(0x85, COLUBK, 0x85, WSYNC, 0xCA, 0xD0); a.rel("line")
    a.db(0xA9, 0x02, 0x85, VBLANK, 0xA2, 30)            # 30 lines of overscan
    a.label("os")
    a.db(0x85, WSYNC, 0xCA, 0xD0); a.rel("os")
    a.db(0xE6, 0x80)                                    # inc $80
    a.db(0x4C); a.abs16("frame")
    code = a.link()
    rom = bytearray(b"\xFF" * 4096)
    rom[:len(code)] = code
    rom[0xFFC:0x1000] = bytes([0x00, 0xF0, 0x00, 0xF0])  # reset and IRQ vectors: $F000
    return bytes(rom)


def master_system():
    a = Asm(0x0000)
    a.db(0xF3, 0xED, 0x56)              # di; im 1
    a.db(0x31, 0xF0, 0xDF)              # ld sp,$dff0
    a.db(0x21); a.abs16("vdp")          # ld hl,vdp
    a.db(0x06, 22, 0x0E, 0xBF)          # ld b,22; ld c,$bf
    a.db(0xED, 0xB3)                    # otir: eleven (value, register) pairs
    for value in (0x8E, 0x0F, 0x90):    # PSG channel 0: tone, then full volume
        a.db(0x3E, value, 0xD3, 0x7F)
    a.db(0x16, 0x00)                    # ld d,0
    a.label("loop")
    a.db(0x3E, 0x00, 0xD3, 0xBF)        # CRAM address 0
    a.db(0x3E, 0xC0, 0xD3, 0xBF)
    a.db(0x7A, 0xD3, 0xBE, 0x14)        # ld a,d; out ($be),a; inc d
    a.db(0x06, 0x40)                    # short delay: wider stripes
    a.label("wait")
    a.db(0x10); a.rel("wait")           # djnz wait
    a.db(0x18); a.rel("loop")           # jr loop
    a.label("vdp")
    # Mode 4, display on, name table $3800, sprites at $3F00 using tiles at $0000, backdrop colour 16.
    for register, value in enumerate((0x04, 0xC0, 0xFF, 0xFF, 0xFF, 0xFF, 0xFB, 0x00, 0x00, 0x00, 0xFF)):
        a.db(value, 0x80 | register)
    code = a.link()
    rom = bytearray(32768)
    rom[:len(code)] = code
    rom[0x7FF0:0x7FF8] = b"TMR SEGA"
    rom[0x7FFF] = 0x4C                  # export Master System, 32 KB
    return bytes(rom)


def main():
    out = os.path.dirname(os.path.abspath(__file__))
    for name, data in (("stripes.a26", atari2600()), ("stripes.sms", master_system())):
        with open(os.path.join(out, name), "wb") as f:
            f.write(data)
        print(name, len(data))


if __name__ == "__main__":
    sys.exit(main())
