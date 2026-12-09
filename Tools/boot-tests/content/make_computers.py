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
  stripes-vic20.prg, stripes-c128.prg, stripes-plus4.prg, stripes-pet.prg
                     The C64 program's idea on the other Commodores: raster stripes in the border and a tone (the PET,
                     without colours, changes the characters on its screen).
  stripes-spectrum.z80  ZX Spectrum 48K snapshot: border stripes and a beeper tone.
  stripes-cpc.sna    Amstrad CPC snapshot: border stripes, a tone left playing on the sound chip.
  stripes-atari8bit.xex  Atari 8-bit program: the scan line in the background colour, a POKEY tone.
  stripes-atarist.st Atari ST floppy (720 KB) whose boot sector cycles the first palette colour.
  blank-pc98.d88     An unformatted PC-98 floppy: the machine starts on Neko Project II Kai's simulated BIOS.

Run it from anywhere: python Tools/boot-tests/content/make_computers.py. The files are committed (the ADF gzipped with
gzip -9n, as stripes-amiga.adf.gz, and so the Spectrum, CPC and ST images); this is their source.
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


def basic_sys(load, code):
    """A Commodore BASIC line, 10 SYS<address>, followed by the machine code it calls (any machine with BASIC 2 or later).
    The address always has four digits here, so the line is 12 bytes with the end-of-program marker."""
    target = load + 12
    assert len(str(target)) == 4
    line_end = load + 2 + 2 + 1 + 4 + 1
    basic = line_end.to_bytes(2, "little") + (10).to_bytes(2, "little") + bytes([0x9E]) + str(target).encode() + b"\0" + b"\0\0"
    assert load + len(basic) == target
    return load.to_bytes(2, "little") + basic + code(target)


def vic20():
    # VIC: $9004 is the raster line, $900F the border and background; $900E the volume, $900B the middle oscillator.
    def code(start):
        loop = start + 11
        return bytes([0xA9, 0x0F, 0x8D, 0x0E, 0x90, 0xA9, 0xE0, 0x8D, 0x0B, 0x90, 0x78,
                      0xAD, 0x04, 0x90, 0x8D, 0x0F, 0x90, 0x4C, loop & 0xFF, loop >> 8])
    return basic_sys(0x1001, code)


def c128():
    # The C64's program at the C128's BASIC start: the VIC-II and SID are at the same addresses in bank 15.
    def code(start):
        setup = bytes([0xA9, 0x0F, 0x8D, 0x18, 0xD4, 0xA9, 0x00, 0x8D, 0x05, 0xD4, 0xA9, 0xF0, 0x8D, 0x06, 0xD4,
                       0xA9, 0x00, 0x8D, 0x00, 0xD4, 0xA9, 0x1C, 0x8D, 0x01, 0xD4, 0xA9, 0x11, 0x8D, 0x04, 0xD4, 0x78])
        loop = start + len(setup)
        return setup + bytes([0xAD, 0x12, 0xD0, 0x8D, 0x20, 0xD0, 0x4A, 0x8D, 0x21, 0xD0, 0x4C, loop & 0xFF, loop >> 8])
    return basic_sys(0x1C01, code)


def plus4():
    # TED: $FF1D the raster line, $FF19 the border, $FF15 the background; $FF11 voice 1 on at full volume, $FF0E/$FF12 its
    # frequency (the low two bits of $FF12 only).
    def code(start):
        setup = bytes([0xA9, 0x1F, 0x8D, 0x11, 0xFF, 0xA9, 0x80, 0x8D, 0x0E, 0xFF,
                       0xAD, 0x12, 0xFF, 0x29, 0xFC, 0x09, 0x02, 0x8D, 0x12, 0xFF, 0x78])
        loop = start + len(setup)
        return setup + bytes([0xAD, 0x1D, 0xFF, 0x8D, 0x19, 0xFF, 0x8D, 0x15, 0xFF, 0x4C, loop & 0xFF, loop >> 8])
    return basic_sys(0x1001, code)


def pet():
    # No colours on a PET: the program keeps changing the characters on the screen ($8000), and plays a square wave on
    # CB2 through the VIA's shift register ($E84B free-running, $E84A the pattern, $E848 the rate).
    def code(start):
        setup = bytes([0xA9, 0x10, 0x8D, 0x4B, 0xE8, 0xA9, 0x0F, 0x8D, 0x4A, 0xE8, 0xA9, 0x40, 0x8D, 0x48, 0xE8,
                       0x78, 0xA2, 0x00])
        loop = start + len(setup)
        return setup + bytes([0xFE, 0x00, 0x80, 0xE8, 0x4C, loop & 0xFF, loop >> 8])
    return basic_sys(0x0401, code)


def spectrum():
    """A 48K .z80 snapshot (version 1, uncompressed) whose code at 0x8000 cycles the border colours and the beeper."""
    ram = bytearray(48 * 1024)
    ram[0x8000 - 0x4000:0x8000 - 0x4000 + 11] = bytes([
        0xF3,                       # DI
        0x0E, 0x00,                 # LD C,0
        0x79, 0xE6, 0x17,           # loop: LD A,C / AND 17h   border colour and the speaker bit
        0xD3, 0xFE,                 # OUT (FEh),A
        0x0C,                       # INC C
        0x18, 0xF8,                 # JR loop
    ])
    header = bytearray(30)
    header[6:8] = (0x8000).to_bytes(2, "little")      # PC
    header[8:10] = (0xFF00).to_bytes(2, "little")     # SP
    header[10] = 0x3F                                 # I
    header[12] = 0                                    # border 0, not compressed
    header[23:25] = (0x5C3A).to_bytes(2, "little")    # IY
    header[29] = 1                                    # IM 1
    return bytes(header) + bytes(ram)


def cpc():
    """A 64K CPC snapshot (.sna version 1). Its code at 0x4000 cycles the border through the palette; the sound chip is
    left playing a tone on channel A."""
    header = bytearray(0x100)
    header[0:8] = b"MV - SNA"
    header[0x10] = 1
    header[0x21:0x23] = (0xBFF0).to_bytes(2, "little")     # SP
    header[0x23:0x25] = (0x4000).to_bytes(2, "little")     # PC
    header[0x25] = 1                                        # IM 1
    header[0x2E] = 0x10                                     # the border pen selected
    for pen in range(17):
        header[0x2F + pen] = (pen * 7) % 27                 # hardware colours
    header[0x40] = 0x0D                                     # mode 1, both ROMs off
    header[0x43:0x43 + 18] = bytes([63, 40, 46, 0x8E, 38, 0, 25, 30, 0, 7, 0, 0, 0x30, 0, 0, 0, 0, 0])
    header[0x59] = 0x82                                     # PPI control
    psg = [0x80, 0, 0, 0, 0, 0, 0, 0x3E, 15, 0, 0, 0, 0, 0, 0xFF, 0]
    header[0x5B:0x5B + 16] = bytes(psg)
    header[0x6B:0x6D] = (64).to_bytes(2, "little")
    ram = bytearray(64 * 1024)
    ram[0x4000:0x4013] = bytes([
        0xF3,                       # DI
        0x01, 0x10, 0x7F,           # LD BC,7F10h
        0xED, 0x49,                 # OUT (C),C        select the border
        0x1E, 0x40,                 # LD E,40h
        0xED, 0x59,                 # loop: OUT (C),E  its colour
        0x7B, 0x3C, 0xE6, 0x1F,     # LD A,E / INC A / AND 1Fh
        0xF6, 0x40, 0x5F,           # OR 40h / LD E,A
        0x18, 0xF5,                 # JR loop
    ])
    return bytes(header) + bytes(ram)


def atari8bit():
    """An Atari 8-bit program (.xex) at 0x2000: a POKEY tone, then the scan line count written to the background colour."""
    org = 0x2000
    setup = bytes([0xA9, 0x03, 0x8D, 0x0F, 0xD2,        # SKCTL
                   0xA9, 0x50, 0x8D, 0x00, 0xD2,        # AUDF1
                   0xA9, 0xAF, 0x8D, 0x01, 0xD2,        # AUDC1: pure tone, volume 15
                   0xA9, 0x00, 0x8D, 0x08, 0xD2,        # AUDCTL
                   0x78, 0xA9, 0x00, 0x8D, 0x0E, 0xD4]) # SEI / NMIEN off, so the OS leaves the colours alone
    loop = org + len(setup)
    code = setup + bytes([0xAD, 0x0B, 0xD4, 0x8D, 0x1A, 0xD0, 0x4C, loop & 0xFF, loop >> 8])  # VCOUNT to COLBK
    end = org + len(code) - 1
    return (b"\xFF\xFF" + org.to_bytes(2, "little") + end.to_bytes(2, "little") + code
            + (0x02E0).to_bytes(2, "little") + (0x02E1).to_bytes(2, "little") + org.to_bytes(2, "little"))


def atari_st():
    """A 720 KB Atari ST floppy whose boot sector writes a counter to the first palette colour for ever (stripes)."""
    disk = bytearray(737280)
    boot = bytearray(512)
    boot[0:2] = bytes([0x60, 0x1C])                     # BRA.S to the code at 0x1E
    boot[0x0B:0x0D] = (512).to_bytes(2, "little")       # bytes per sector
    boot[0x0D] = 2                                      # sectors per cluster
    boot[0x0E:0x10] = (1).to_bytes(2, "little")         # reserved sectors
    boot[0x10] = 2                                      # FATs
    boot[0x11:0x13] = (112).to_bytes(2, "little")       # root entries
    boot[0x13:0x15] = (1440).to_bytes(2, "little")      # sectors
    boot[0x15] = 0xF9
    boot[0x16:0x18] = (5).to_bytes(2, "little")         # sectors per FAT
    boot[0x18:0x1A] = (9).to_bytes(2, "little")         # sectors per track
    boot[0x1A:0x1C] = (2).to_bytes(2, "little")         # sides
    boot[0x1E:0x28] = bytes([0x70, 0x00,                # moveq #0,d0
                             0x52, 0x40,                # loop: addq.w #1,d0
                             0x31, 0xC0, 0x82, 0x40,    # move.w d0,$ffff8240.w
                             0x60, 0xF8])               # bra.s loop
    total = sum(int.from_bytes(boot[i:i + 2], "big") for i in range(0, 510, 2)) & 0xFFFF
    boot[510:512] = ((0x1234 - total) & 0xFFFF).to_bytes(2, "big")   # executable: the words add up to 0x1234
    disk[0:512] = boot
    for fat in (1, 6):
        disk[fat * 512:fat * 512 + 3] = bytes([0xF9, 0xFF, 0xFF])
    return bytes(disk)


def pc98():
    """An empty, unformatted 2HD floppy (.d88): Neko Project II Kai starts on its simulated BIOS and asks for a disk."""
    header = bytearray(0x2B0)
    header[0:16] = b"KESTREL LAB TEST"
    header[0x1B] = 0x20                                 # 2HD
    header[0x1C:0x20] = (0x2B0).to_bytes(4, "little")   # disk size: the header only
    return bytes(header)


def main():
    out = os.path.dirname(os.path.abspath(__file__))
    for name, data in (("stripes-msx.rom", msx()), ("stripes-c64.prg", c64()), ("stripes-amiga.adf", amiga()),
                       ("stripes-dos.zip", dos()), ("stripes-vic20.prg", vic20()), ("stripes-c128.prg", c128()),
                       ("stripes-plus4.prg", plus4()), ("stripes-pet.prg", pet()), ("stripes-spectrum.z80", spectrum()),
                       ("stripes-cpc.sna", cpc()), ("stripes-atari8bit.xex", atari8bit()), ("stripes-atarist.st", atari_st()),
                       ("blank-pc98.d88", pc98())):
        with open(os.path.join(out, name), "wb") as f:
            f.write(data)
        print(name, len(data))


if __name__ == "__main__":
    sys.exit(main())
