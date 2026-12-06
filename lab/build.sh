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

# 1. Unicorn (cached between runs by the workflow) and the interpreter from this checkout.
JOBS=${JOBS:-$(sysctl -n hw.ncpu)} "$root/Tools/switch-core/build-cpu.sh" host
cp "$host/libtexel_switch_cpu.dylib" "$out/new.dylib"
install_name_tool -id "@rpath/new.dylib" "$out/new.dylib"

# 2. The same interpreter files from BASE_SRC, against the same Unicorn.
if [[ -n "${BASE_SRC:-}" ]]; then
    base_obj="$out/base-obj"
    rm -rf "$base_obj"
    mkdir -p "$base_obj"
    flags=(-std=c11 -O2 -Wall -Wextra -I"$root/Vendor/switch-unicorn/include")
    core="$BASE_SRC/Tools/switch-core"
    clang "${flags[@]}" -c "$core/interpreter.c" -o "$base_obj/interpreter.o"
    clang "${flags[@]}" -O3 -c "$core/a64/a64_decode.c" -o "$base_obj/a64_decode.o"
    clang "${flags[@]}" -O3 -mllvm -enable-tail-merge=false -c "$core/a64/a64_exec.c" -o "$base_obj/a64_exec.o"
    clang "${flags[@]}" -O3 -mllvm -enable-tail-merge=false -c "$core/a64/a64_neon.c" -o "$base_obj/a64_neon.o"
    clang "${flags[@]}" -O3 -c "$core/a64/a64_profile.c" -o "$base_obj/a64_profile.o"
    engine="$host/unicorn"
    clang -dynamiclib "$base_obj"/*.o "$engine/libunicorn-static.a" "$engine/libarm-softmmu.a" \
        "$engine/libaarch64-softmmu.a" "$engine/libunicorn-common.a" -install_name "@rpath/base.dylib" -o "$out/base.dylib"
fi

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
