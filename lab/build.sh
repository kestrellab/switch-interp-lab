#!/usr/bin/env bash
# Builds what the lab needs on an Apple Silicon Mac (or a macOS GitHub runner):
#   lab/out/new.dylib    the interpreter from this checkout (Tools/switch-core)
#   lab/out/base.dylib   the interpreter from another checkout, if BASE_SRC is set (same Unicorn build)
#   lab/out/kernels.bin  the guest benchmark kernels
#   lab/out/lab          the harness
# Needs Xcode's command line tools, CMake, pkg-config, and Homebrew's llvm and lld for the guest kernels.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
out="$root/lab/out"
mkdir -p "$out"
host="$root/Vendor/build-switch/host"

# 1. Unicorn (cached between runs by the workflow), built by the project's own script.
JOBS=${JOBS:-$(sysctl -n hw.ncpu)} "$root/Tools/switch-core/build-cpu.sh" host

# 2. Both interpreters, built the same way (same flags as build-cpu.sh, same link order) against the same Unicorn,
# so the only difference between them is the source.
build_engine() { # source checkout, output name
    local core="$1/Tools/switch-core" obj="$out/$2-obj"
    rm -rf "$obj"
    mkdir -p "$obj"
    local flags=(-std=c11 -O2 -Wall -Wextra -Werror -I"$root/Vendor/switch-unicorn/include" ${A64_CFLAGS:-})
    clang "${flags[@]}" -c "$core/interpreter.c" -o "$obj/interpreter.o"
    clang "${flags[@]}" -O3 -c "$core/a64/a64_decode.c" -o "$obj/a64_decode.o"
    clang "${flags[@]}" -O3 -mllvm -enable-tail-merge=false -c "$core/a64/a64_exec.c" -o "$obj/a64_exec.o"
    clang "${flags[@]}" -O3 -mllvm -enable-tail-merge=false -c "$core/a64/a64_neon.c" -o "$obj/a64_neon.o"
    clang "${flags[@]}" -O3 -c "$core/a64/a64_profile.c" -o "$obj/a64_profile.o"
    local engine="$host/unicorn"
    clang -dynamiclib "$obj/interpreter.o" "$obj/a64_decode.o" "$obj/a64_exec.o" "$obj/a64_neon.o" "$obj/a64_profile.o" \
        "$engine/libunicorn-static.a" "$engine/libarm-softmmu.a" "$engine/libaarch64-softmmu.a" \
        "$engine/libunicorn-common.a" -install_name "@rpath/$2.dylib" -o "$out/$2.dylib"
    otool -tV "$out/$2.dylib" | awk '/^_/ {p = /^_a64_/} p' > "$out/$2.dis"
}
build_engine "$root" new
if [[ -n "${BASE_SRC:-}" ]]; then build_engine "$BASE_SRC" base; fi

# 3. Guest kernels: freestanding ARMv8.0-A code for the Switch's Cortex-A57, linked at 0x10000.
llvm_bin=${LLVM_BIN:-$(brew --prefix llvm)/bin}
lld_bin=${LLD_BIN:-$(brew --prefix lld)/bin}
kflags=(--target=aarch64-none-elf -march=armv8-a -mtune=cortex-a57 -O2 -ffreestanding -fno-pic -fno-stack-protector
    -fno-asynchronous-unwind-tables -fno-unwind-tables -mno-outline-atomics -fno-math-errno -Wall -Wextra)
"$llvm_bin/clang" "${kflags[@]}" -c "$root/lab/kernels/kernels.c" -o "$out/kernels.o"
"$llvm_bin/clang" --target=aarch64-none-elf -c "$root/lab/kernels/start.S" -o "$out/start.o"
"$lld_bin/ld.lld" -T "$root/lab/kernels/kernel.ld" -static --no-pie -o "$out/kernels.elf" "$out/start.o" "$out/kernels.o"
"$llvm_bin/llvm-objcopy" -O binary "$out/kernels.elf" "$out/kernels.bin"
"$llvm_bin/llvm-objdump" -d --no-show-raw-insn "$out/kernels.elf" > "$out/kernels.dis"

# 4. The harness.
clang -std=c11 -O2 -Wall -Wextra "$root/lab/lab.c" -o "$out/lab"
echo "lab: built $(ls "$out" | tr '\n' ' ')"
