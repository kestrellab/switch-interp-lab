#!/usr/bin/env python3
"""Writes the two tiny test programs made for the boot tests (public domain, CC0):

  stripes.a26  Atari 2600, 4 KB: colour bars that scroll every frame and a steady tone on channel 0.
  stripes.sms  Master System, 32 KB: palette colour 0 rewritten all through the frame (moving stripes) and a PSG tone.
  stripes.nds  Nintendo DS, 128 KB: the top screen in VRAM display mode, refilled with moving colour stripes (silent).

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


def nintendo_ds():
    """ARM9 code at 0x02000000; the ARM7 just waits. Direct boot only: no Nintendo logo, no secure area."""
    code = []

    def at():
        return 0x02000000 + 4 * len(code)

    literals = [0x04000304, 0x8003, 0x04000240, 0x04000000, 0x00020000, 0x06800000]
    pool = 0x02000000 + 4 * 18          # the literal pool follows the 18 instructions below

    def ldr(rd, index):                  # ldr rd, [pc, #offset] (pc = this instruction + 8)
        offset = pool + 4 * index - (at() + 8)
        assert 0 <= offset < 4096
        code.append(0xE59F0000 | rd << 12 | offset)

    def branch(cond, target):
        code.append(cond << 28 | 0x0A000000 | (((target - (at() + 8)) >> 2) & 0xFFFFFF))

    ldr(0, 0); ldr(1, 1)
    code.append(0xE1C010B0)              # strh r1, [r0]       POWCNT1 = LCDs on, 2D engine A, A on top
    ldr(0, 2)
    code.append(0xE3A01080)              # mov r1, #0x80
    code.append(0xE5C01000)              # strb r1, [r0]       VRAMCNT_A = on, LCDC
    ldr(0, 3); ldr(1, 4)
    code.append(0xE5801000)              # str r1, [r0]        DISPCNT = display mode 2 (VRAM A)
    code.append(0xE3A03000)              # mov r3, #0
    loop = at()
    ldr(0, 5)                            # r0 = VRAM A
    code.append(0xE3A02903)              # mov r2, #0xC000     256 x 192 pixels
    inner = at()
    code.append(0xE0831322)              # add r1, r3, r2, lsr #6
    code.append(0xE0C010B2)              # strh r1, [r0], #2
    code.append(0xE2522001)              # subs r2, r2, #1
    branch(0x1, inner)                   # bne inner
    code.append(0xE2833001)              # add r3, r3, #1
    branch(0xE, loop)                    # b loop
    assert len(code) == 18
    arm9 = b"".join(x.to_bytes(4, "little") for x in code + literals)
    arm7 = (0xEAFFFFFE).to_bytes(4, "little")  # b .
    rom = bytearray(131072)
    rom[0:12] = b"BOOTTEST".ljust(12, b"\0")
    rom[0x0C:0x10] = b"####"
    rom[0x14] = 0x07                     # 128 KB device capacity
    for offset, value in ((0x20, 0x200), (0x24, 0x02000000), (0x28, 0x02000000), (0x2C, len(arm9)),
                          (0x30, 0x400), (0x34, 0x037F8000), (0x38, 0x037F8000), (0x3C, len(arm7)),
                          (0x80, len(rom)), (0x84, 0x200)):
        rom[offset:offset + 4] = value.to_bytes(4, "little")
    rom[0x200:0x200 + len(arm9)] = arm9
    rom[0x400:0x400 + len(arm7)] = arm7
    crc = 0xFFFF                         # header CRC-16 (MODBUS) over 0x000-0x15D
    for byte in rom[:0x15E]:
        crc ^= byte
        for _ in range(8):
            crc = (crc >> 1) ^ 0xA001 if crc & 1 else crc >> 1
    rom[0x15E:0x160] = crc.to_bytes(2, "little")
    return bytes(rom)


def main():
    out = os.path.dirname(os.path.abspath(__file__))
    for name, data in (("stripes.a26", atari2600()), ("stripes.sms", master_system()),
                       ("stripes.nds", nintendo_ds())):
        with open(os.path.join(out, name), "wb") as f:
            f.write(data)
        print(name, len(data))


if __name__ == "__main__":
    sys.exit(main())
