#!/usr/bin/env python3
"""Writes the tiny home computer test programs made for the boot tests (public domain, CC0):

  stripes-msx.rom    MSX cartridge, 16 KB at 0x4000: screen 0 in white on dark blue with a red border (C-BIOS calls),
                     a line of text, then waits with interrupts on.
  stripes-c64.prg    Commodore 64 program: a BASIC line (10 SYS2061) and code that loops writing the raster line to the
                     border and background colours (moving stripes) with a SID tone on voice 1.
  stripes-amiga.adf  Amiga floppy, 880 KB: an OFS boot block whose code turns off DMA and interrupts and writes the
                     beam position to COLOR00 for ever (stripes). The rest of the disk is empty.
  stripes-dos.zip    DOS: STRIPES.COM in a ZIP, which DOSBox Pure opens as drive C: VGA mode 13h filled with stripes,
                     then waits for ever.

Run it from anywhere: python Tools/boot-tests/content/make_computers.py. The files are committed (the ADF gzipped with
gzip -9n, as stripes-amiga.adf.gz); this is their source.
"""
import io
import os
import sys
import zipfile


def msx():
    org = 0x4000
    rom = bytearray(16384)
    rom[0:4] = b"AB" + (org + 0x10).to_bytes(2, "little")   # cartridge header: ID, INIT address
    code = bytearray()

    def emit(*values):
        code.extend(values)

    emit(0x3E, 15, 0x32, 0xE9, 0xF3)          # LD A,15 / LD (FORCLR),A   white text
    emit(0x3E, 4, 0x32, 0xEA, 0xF3)           # LD A,4  / LD (BAKCLR),A   dark blue
    emit(0x3E, 6, 0x32, 0xEB, 0xF3)           # LD A,6  / LD (BDRCLR),A   red border
    emit(0xCD, 0x6C, 0x00)                    # CALL INITXT (screen 0)
    emit(0xCD, 0x62, 0x00)                    # CALL CHGCLR
    message_at = len(code)
    emit(0x21, 0, 0)                          # LD HL,message (patched below)
    loop = len(code)
    emit(0x7E, 0xB7)                          # LD A,(HL) / OR A
    emit(0x28, 6)                             # JR Z,done
    emit(0xCD, 0xA2, 0x00)                    # CALL CHPUT
    emit(0x23)                                # INC HL
    emit(0x18, (loop - (len(code) + 2)) & 0xFF)   # JR loop
    done = len(code)
    emit(0xFB, 0x76)                          # EI / HALT
    emit(0x18, (done - (len(code) + 2)) & 0xFF)   # JR done
    message = len(code)
    code.extend(b"KESTREL LAB MSX BOOT TEST\0")
    code[message_at + 1:message_at + 3] = (org + 0x10 + message).to_bytes(2, "little")
    rom[0x10:0x10 + len(code)] = code
    return bytes(rom)


def c64():
    load = 0x0801
    # 10 SYS2061
    basic = bytearray()
    line_end = load + 2 + 2 + 1 + 4 + 1          # next-line pointer, line number, SYS token, "2061", end of line
    basic += line_end.to_bytes(2, "little") + (10).to_bytes(2, "little") + bytes([0x9E]) + b"2061" + b"\0"
    basic += b"\0\0"                              # end of program
    assert load + len(basic) == 2061
    code = bytearray([
        0xA9, 0x0F, 0x8D, 0x18, 0xD4,             # LDA #$0F / STA $D418  volume
        0xA9, 0x00, 0x8D, 0x05, 0xD4,             # LDA #$00 / STA $D405  attack/decay
        0xA9, 0xF0, 0x8D, 0x06, 0xD4,             # LDA #$F0 / STA $D406  sustain full
        0xA9, 0x00, 0x8D, 0x00, 0xD4,             # LDA #$00 / STA $D400  frequency low
        0xA9, 0x1C, 0x8D, 0x01, 0xD4,             # LDA #$1C / STA $D401  frequency high (about 440 Hz)
        0xA9, 0x11, 0x8D, 0x04, 0xD4,             # LDA #$11 / STA $D404  triangle, gate on
        0x78,                                     # SEI
    ])
    loop = load + len(basic) + len(code)
    code += bytes([
        0xAD, 0x12, 0xD0,                         # LDA $D012  raster line
        0x8D, 0x20, 0xD0,                         # STA $D020  border
        0x4A,                                     # LSR A
        0x8D, 0x21, 0xD0,                         # STA $D021  background
        0x4C, loop & 0xFF, loop >> 8,             # JMP loop
    ])
    return load.to_bytes(2, "little") + bytes(basic) + bytes(code)


def amiga():
    disk = bytearray(80 * 2 * 11 * 512)
    boot = bytearray(1024)
    boot[0:4] = b"DOS\0"
    boot[8:12] = (880).to_bytes(4, "big")         # root block
    boot[12:12 + 28] = bytes([
        0x41, 0xF9, 0x00, 0xDF, 0xF0, 0x00,       # lea $dff000,a0
        0x31, 0x7C, 0x7F, 0xFF, 0x00, 0x9A,       # move.w #$7fff,$9a(a0)   INTENA off
        0x31, 0x7C, 0x7F, 0xFF, 0x00, 0x96,       # move.w #$7fff,$96(a0)   DMACON off
        0x31, 0x68, 0x00, 0x06, 0x01, 0x80,       # move.w 6(a0),$180(a0)   VHPOSR to COLOR00
        0x60, 0xF8,                               # bra.s (back to the move)
        0x4E, 0x71,                               # nop
    ])
    total = 0
    for i in range(0, 1024, 4):
        total += int.from_bytes(boot[i:i + 4], "big")
        if total > 0xFFFFFFFF:
            total = (total & 0xFFFFFFFF) + 1
    boot[4:8] = (~total & 0xFFFFFFFF).to_bytes(4, "big")
    disk[0:1024] = boot
    return bytes(disk)


def dos():
    com = bytearray([
        0xB8, 0x13, 0x00, 0xCD, 0x10,             # mov ax,13h / int 10h      320x200, 256 colours
        0xB8, 0x00, 0xA0, 0x8E, 0xC0,             # mov ax,0A000h / mov es,ax
        0x31, 0xFF,                               # xor di,di
        0xB9, 0x00, 0xFA,                         # mov cx,64000
    ])
    loop = len(com)
    com += bytes([0x89, 0xF8, 0x88, 0xE0, 0xAA])  # mov ax,di / mov al,ah / stosb
    com += bytes([0xE2, (loop - (len(com) + 2)) & 0xFF])   # loop
    com += bytes([0xEB, 0xFE])                    # jmp $
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w", zipfile.ZIP_STORED) as archive:
        info = zipfile.ZipInfo("STRIPES.COM", date_time=(2026, 1, 1, 0, 0, 0))
        archive.writestr(info, bytes(com))
    return buffer.getvalue()


def main():
    out = os.path.dirname(os.path.abspath(__file__))
    for name, data in (("stripes-msx.rom", msx()), ("stripes-c64.prg", c64()), ("stripes-amiga.adf", amiga()),
                       ("stripes-dos.zip", dos())):
        with open(os.path.join(out, name), "wb") as f:
            f.write(data)
        print(name, len(data))


if __name__ == "__main__":
    sys.exit(main())
