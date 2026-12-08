#!/usr/bin/env bash
# Builds what the lab needs, on an Apple Silicon Mac (macOS runner) or on 64-bit ARM Linux (ubuntu-24.04-arm runner):
#   lab/out/new.engine   the interpreter from this checkout (Tools/switch-core), as a shared library
#   lab/out/base.engine  the interpreter from another checkout, if BASE_SRC is set (same Unicorn build)
#   lab/out/*.dis        their handlers, disassembled
#   lab/out/kernels.bin  the guest benchmark kernels
#   lab/out/lab          the harness
# macOS needs Xcode's command line tools, CMake, pkg-config and Homebrew's llvm and lld; Linux needs clang, lld,
# llvm, CMake and pkg-config.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
out="$root/lab/out"
mkdir -p "$out"
host="$root/Vendor/build-switch/host"
os=$(uname)

# 1. Unicorn, cached between runs by the workflow.
if [[ "$os" == Darwin ]]; then
    JOBS=${JOBS:-$(sysctl -n hw.ncpu)} "$root/Tools/switch-core/build-cpu.sh" host
else
    # The same pinned source, patches and options as Tools/switch-core/build-cpu.sh, position independent so it can go
    # into a shared library.
    src="$root/Vendor/switch-unicorn"
    source "$root/Tools/vita-cpu/prepare-unicorn.sh"
    prepare_vita_unicorn "$src" "$root/Tools/patches/vita"
    for patch in "$root"/Tools/patches/melonx-unicorn/*.patch; do
        if ! git -C "$src" apply --reverse --check "$patch" 2>/dev/null; then git -C "$src" apply "$patch"; fi
    done
    if [[ ! -f "$host/unicorn/libunicorn-static.a" ]]; then
        CC=clang cmake -S "$src" -B "$host/unicorn" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
            '-DUNICORN_ARCH=arm;aarch64' -DUNICORN_TCG_INTERPRETER=ON -DUNICORN_BUILD_TESTS=OFF -DUNICORN_INSTALL=OFF \
            -DCMAKE_POSITION_INDEPENDENT_CODE=ON
        cmake --build "$host/unicorn" --config Release --target unicorn -j "${JOBS:-$(nproc)}"
    fi
fi

# 2. Both interpreters, built the same way (the flags of build-cpu.sh, one link order) against the same Unicorn, so
# the only difference between them is the source.
build_engine() { # source checkout, output name
    local core="$1/Tools/switch-core" obj="$out/$2-obj"
    rm -rf "$obj"
    mkdir -p "$obj"
    local flags=(-std=c11 -O2 -Wall -Wextra -Werror -fPIC -I"$root/Vendor/switch-unicorn/include" ${A64_CFLAGS:-})
    if [[ "$os" != Darwin ]]; then flags+=(-D_GNU_SOURCE); fi
    clang "${flags[@]}" -c "$core/interpreter.c" -o "$obj/interpreter.o"
    clang "${flags[@]}" -O3 -c "$core/a64/a64_decode.c" -o "$obj/a64_decode.o"
    clang "${flags[@]}" -O3 -mllvm -enable-tail-merge=false -c "$core/a64/a64_exec.c" -o "$obj/a64_exec.o"
    clang "${flags[@]}" -O3 -mllvm -enable-tail-merge=false -c "$core/a64/a64_neon.c" -o "$obj/a64_neon.o"
    clang "${flags[@]}" -O3 -c "$core/a64/a64_profile.c" -o "$obj/a64_profile.o"
    local engine="$host/unicorn"
    local objs=("$obj/interpreter.o" "$obj/a64_decode.o" "$obj/a64_exec.o" "$obj/a64_neon.o" "$obj/a64_profile.o")
    local libs=("$engine/libunicorn-static.a" "$engine/libarm-softmmu.a" "$engine/libaarch64-softmmu.a" "$engine/libunicorn-common.a")
    if [[ "$os" == Darwin ]]; then
        clang -dynamiclib "${objs[@]}" "${libs[@]}" -install_name "@rpath/$2.engine" -o "$out/$2.engine"
        otool -tV "$out/$2.engine" | awk '/^_/ {p = /^_a64_/} p' > "$out/$2.dis"
    else
        clang -shared -Wl,-Bsymbolic "${objs[@]}" -Wl,--start-group "${libs[@]}" -Wl,--end-group -lm -lpthread \
            -o "$out/$2.engine"
        llvm-objdump -d --no-show-raw-insn "$out/$2.engine" | awk '/^[0-9a-f]+ </ {p = /<a64_/} p' > "$out/$2.dis"
    fi
}
build_engine "$root" new
if [[ -n "${BASE_SRC:-}" ]]; then build_engine "$BASE_SRC" base; fi

# 3. Guest kernels: freestanding ARMv8.0-A code for the Switch's Cortex-A57, linked at 0x10000.
if [[ "$os" == Darwin ]]; then
    llvm_bin=${LLVM_BIN:-$(brew --prefix llvm)/bin}
    lld_bin=${LLD_BIN:-$(brew --prefix lld)/bin}
else
    llvm_bin=${LLVM_BIN:-$(dirname "$(command -v llvm-objcopy)")}
    lld_bin=${LLD_BIN:-$(dirname "$(command -v ld.lld)")}
fi
kflags=(--target=aarch64-none-elf -march=armv8-a -mtune=cortex-a57 -O2 -ffreestanding -fno-pic -fno-stack-protector
    -fno-asynchronous-unwind-tables -fno-unwind-tables -mno-outline-atomics -fno-math-errno -Wall -Wextra)
kclang=clang
if [[ "$os" == Darwin ]]; then kclang="$llvm_bin/clang"; fi
"$kclang" "${kflags[@]}" -c "$root/lab/kernels/kernels.c" -o "$out/kernels.o"
python3 "$root/lab/kernels/gen_bigcode.py" > "$out/bigcode.c"
"$kclang" "${kflags[@]}" -Wno-unused-variable -c "$out/bigcode.c" -o "$out/bigcode.o"
"$kclang" --target=aarch64-none-elf -c "$root/lab/kernels/start.S" -o "$out/start.o"
"$lld_bin/ld.lld" -T "$root/lab/kernels/kernel.ld" -static --no-pie -o "$out/kernels.elf" "$out/start.o" "$out/kernels.o"     "$out/bigcode.o"
"$llvm_bin/llvm-objcopy" -O binary "$out/kernels.elf" "$out/kernels.bin"
"$llvm_bin/llvm-objdump" -d --no-show-raw-insn "$out/kernels.elf" > "$out/kernels.dis"

# 4. The harness.
clang -std=c11 -O2 -g -Wall -Wextra "$root/lab/lab.c" -o "$out/lab" -ldl -lm
echo "lab: built $(ls "$out" | tr '\n' ' ')"
