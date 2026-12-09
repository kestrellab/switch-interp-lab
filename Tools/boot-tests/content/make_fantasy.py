#!/usr/bin/env python3
"""Writes the tiny test programs for the fantasy consoles' boot tests (public domain, CC0):

  stripes.ch8    CHIP-8: a 5-line box drawn (XOR) one pixel further right every cycle, the sound timer kept running.
  stripes.lutro  Lutro: a ZIP holding main.lua, which moves a filled square across the screen.
  stripes.p8     PICO-8 (fake-08): a text cart that moves a red square across a dark blue screen.
  stripes.tic    TIC-80: a cart with one code chunk (Lua) that clears the screen and moves a square through the colours.
  stripes.nx     LowRes NX: a BASIC program that prints a line every frame (the built-in font scrolls up).
  stripes.wasm   WASM-4: a hand-written module whose update() fills the framebuffer with a pattern that changes every frame.

Run it from anywhere: python Tools/boot-tests/content/make_fantasy.py. The files are committed; this is their source.
"""
import io
import os
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))


def write(name, data):
    with open(os.path.join(HERE, name), "wb") as f:
        f.write(data)


def chip8():
    return bytes([
        0x00, 0xE0,  # 200 cls
        0xA2, 0x14,  # 202 I = 214 (the box)
        0x60, 0x00,  # 204 V0 = 0
        0x61, 0x08,  # 206 V1 = 8
        0xD0, 0x15,  # 208 draw 5 lines at V0, V1
        0x70, 0x01,  # 20A V0 += 1
        0x62, 0x0A,  # 20C V2 = 10
        0xF2, 0x18,  # 20E sound timer = V2
        0x12, 0x08,  # 210 jump 208
        0x00, 0x00,  # 212
        0xF0, 0x90, 0x90, 0x90, 0xF0,  # 214 the box
    ])


def lutro():
    main = (
        "local t = 0\n"
        "function lutro.update(dt) t = t + 1 end\n"
        "function lutro.draw()\n"
        "  lutro.graphics.clear()\n"
        "  lutro.graphics.setColor(255, 200, 40, 255)\n"
        "  lutro.graphics.rectangle(\"fill\", t % 300, 100, 20, 20)\n"
        "end\n"
    )
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w", zipfile.ZIP_DEFLATED) as z:
        info = zipfile.ZipInfo("main.lua", date_time=(2026, 1, 1, 0, 0, 0))
        z.writestr(info, main)
    return buffer.getvalue()


def pico8():
    return (
        "pico-8 cartridge // http://www.pico-8.com\n"
        "version 41\n"
        "__lua__\n"
        "t=0\n"
        "function _update() t+=1 end\n"
        "function _draw() cls(1) rectfill(t%120,60,t%120+8,68,8) end\n"
    ).encode()


def tic80():
    code = (
        "-- script: lua\n"
        "t=0\n"
        "function TIC()\n"
        " cls(1)\n"
        " rect(t%220,60,16,16,t%15+1)\n"
        " t=t+1\n"
        "end\n"
    ).encode()
    # A chunk: type (5 = code) with the bank in the top three bits, a 16-bit size, a reserved byte, the data.
    return bytes([5]) + len(code).to_bytes(2, "little") + b"\0" + code


def lowresnx():
    return b"DO\n  PRINT \"KESTREL LAB\"\n  WAIT VBL\nLOOP\n"


def leb_u(n):
    out = bytearray()
    while True:
        b = n & 0x7F
        n >>= 7
        out.append(b | (0x80 if n else 0))
        if not n:
            return bytes(out)


def leb_s(n):
    out = bytearray()
    while True:
        b = n & 0x7F
        n >>= 7
        done = (n == 0 and not b & 0x40) or (n == -1 and b & 0x40)
        out.append(b if done else b | 0x80)
        if done:
            return bytes(out)


def wasm4():
    def section(kind, body):
        return bytes([kind]) + leb_u(len(body)) + body

    def name(text):
        return leb_u(len(text)) + text.encode()

    counter, framebuffer, size = 0x3000, 0xA0, 160 * 160 // 4
    const = lambda n: b"\x41" + leb_s(n)
    code = (
        b"\x01\x01\x7F"                                           # one i32 local (i)
        + const(counter) + const(counter) + b"\x2D\x00\x00"        # counter's byte
        + const(1) + b"\x6A" + b"\x3A\x00\x00"                    # + 1, stored back
        + b"\x03\x40"                                             # loop
        + const(framebuffer) + b"\x20\x00\x6A"                    #   framebuffer + i
        + b"\x20\x00" + const(counter) + b"\x2D\x00\x00" + b"\x6A"  #   i + counter
        + b"\x3A\x00\x00"                                         #   stored there
        + b"\x20\x00" + const(1) + b"\x6A" + b"\x22\x00"          #   i += 1
        + const(size) + b"\x49" + b"\x0D\x00"                     #   again while i < size
        + b"\x0B\x0B"                                             # end loop, end function
    )
    return (
        b"\0asm\x01\0\0\0"
        + section(1, b"\x01\x60\x00\x00")                                    # type: () -> ()
        + section(2, b"\x01" + name("env") + name("memory") + b"\x02\x00\x01")  # import env.memory
        + section(3, b"\x01\x00")                                            # one function
        + section(7, b"\x01" + name("update") + b"\x00\x00")                 # export update
        + section(10, b"\x01" + leb_u(len(code)) + code)
    )


if __name__ == "__main__":
    write("stripes.ch8", chip8())
    write("stripes.lutro", lutro())
    write("stripes.p8", pico8())
    write("stripes.tic", tic80())
    write("stripes.nx", lowresnx())
    write("stripes.wasm", wasm4())
