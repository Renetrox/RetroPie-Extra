#!/usr/bin/env bash

# This file is part of RetroPie-Extra.
# DSperate and its libretro wrapper are GPL-3.0-or-later.

rp_module_id="lr-dsperate"
rp_module_desc="NDS emu - DSperate 4.6.0 libretro (experimental native software renderer)"
rp_module_help="ROM Extensions: .nds .zip\n\nCopy your Nintendo DS roms to $romdir/nds\n\nOptional BIOS: bios9.bin, bios7.bin and firmware.bin in $biosdir. Otherwise FreeBIOS and generated firmware are used. Native ARM64 (JIT, NEON, Cortex-A55 tuning) or x86-64 (interpreter, compatibility testing only). No Docker, XINIT or PGO. Software rendering only. Includes the upstream GLES-disabled stub build fix verified on x86-64. ARM64 runtime validation pending. Thread layout can be switched between layout and free; frameskip requires the frontend audio-buffer callback. Touch input currently requires the libretro pointer. Back up existing DS saves and states before testing another core."
rp_module_licence="GPL3 https://raw.githubusercontent.com/thwonp/dsperate-lr/aaa949075c23bd361302c24b1e6da1981579f6d8/LICENSE"
rp_module_repo="git https://github.com/thwonp/dsperate-lr.git main aaa949075c23bd361302c24b1e6da1981579f6d8"
rp_module_section="exp"
# Check the actual compiler target instead of RetroPie generic platform flags.
rp_module_flags=""

function depends_lr-dsperate() {
    getDepends build-essential binutils git cmake ninja-build pkg-config
}

function sources_lr-dsperate() {
    gitPullOrClone || return 1
    [[ "$(git -C "$md_build" rev-parse HEAD)" == "aaa949075c23bd361302c24b1e6da1981579f6d8" ]] || return 1
    # gitPullOrClone checks out the pinned wrapper after cloning/updating.
    # Update the nested repository again for that exact wrapper revision.
    git -C "$md_build" submodule sync --recursive || return 1
    git -C "$md_build" submodule update --init --recursive || return 1
    [[ "$(git -C "$md_build/DSperate" rev-parse HEAD)" == "6e87946d10732cd6d56b6399bdf4d53029086b42" ]] || return 1
}

function build_lr-dsperate() {
    local ctarget cxtarget
    ctarget="$(gcc -dumpmachine)" || return 1
    cxtarget="$(g++ -dumpmachine)" || return 1

    local jit neon lto machine
    local -a tune=() wrapper_tune=()
    case "$ctarget:$cxtarget" in
        aarch64*:aarch64*)
            jit=ON; neon=ON; lto=ON; machine="AArch64"
            tune=(-DDSPERATE_TUNE=-mtune=cortex-a55)
            wrapper_tune=(-DCMAKE_CXX_FLAGS=-mtune=cortex-a55)
            ;;
        x86_64*:x86_64*)
            jit=OFF; neon=OFF; lto=OFF; machine="X86-64"
            ;;
        *)
            md_ret_errors+=("lr-dsperate requires matching native AArch64 or x86-64 C/C++ compilers")
            return 1
            ;;
    esac

    local out="$md_build/build-retropie"
    local status=0
    # Unlike upstream build.sh, use native tools and no version-specific PGO.
    rm -rf -- "$out"
    mkdir -p "$out" || return 1

    # DSperate v4.6.0 removed Lean::span_buffer from its interface, but left
    # that definition in the GLES-disabled stub. Preserve the software-only
    # path. Form the fix from the pinned Git object, not arbitrary local edits.
    local stub_rel="src/core/gpu/gl/gl_lean_stub.cpp"
    local stub="$md_build/DSperate/$stub_rel"
    local wrapper="$md_build/CMakeLists.txt"
    git -C "$md_build/DSperate" show "HEAD:$stub_rel" > "$out/gl-stub.orig" || return 1
    git -C "$md_build" show HEAD:CMakeLists.txt > "$out/wrapper.orig" || return 1

    if ! grep -Fxq 'u32* Lean::span_buffer() { return nullptr; }' "$out/gl-stub.orig" ||
       grep -q 'span_buffer(' "$md_build/DSperate/src/core/gpu/gl/gl_lean.h"; then
        md_ret_errors+=("Unexpected upstream GLES stub/interface; refusing to apply the v4.6.0 fix")
        return 1
    fi
    sed '/^u32\* Lean::span_buffer() { return nullptr; }$/d' "$out/gl-stub.orig" > "$out/gl-stub.fixed" || return 1

    # The upstream wrapper hardcodes ARM JIT/NEON. The x86 build must match
    # the core's interpreter-only configuration; disable LTO there as in the
    # successful Pentium test. Keep the upstream LTO settings on ARM64.
    if [[ "$jit" == OFF ]]; then
        if ! grep -Fq 'PRIVATE DSPERATE_JIT=1 DSPERATE_NEON=1' "$out/wrapper.orig" ||
           ! grep -Fq 'INTERPROCEDURAL_OPTIMIZATION ON)' "$out/wrapper.orig"; then
            md_ret_errors+=("Unexpected upstream wrapper CMake; refusing to change the x86 build")
            return 1
        fi
        sed -e 's/PRIVATE DSPERATE_JIT=1 DSPERATE_NEON=1/PRIVATE/' \
            -e 's/INTERPROCEDURAL_OPTIMIZATION ON)/INTERPROCEDURAL_OPTIMIZATION OFF)/' \
            "$out/wrapper.orig" > "$out/wrapper.fixed" || return 1
    else
        cp "$out/wrapper.orig" "$out/wrapper.fixed" || return 1
    fi

    # Accept pristine files or exactly our patch left by an interrupted build.
    # Do not overwrite unrelated local edits; restore both files after building.
    if { ! cmp -s "$stub" "$out/gl-stub.orig" && ! cmp -s "$stub" "$out/gl-stub.fixed"; } ||
       { ! cmp -s "$wrapper" "$out/wrapper.orig" && ! cmp -s "$wrapper" "$out/wrapper.fixed"; }; then
        md_ret_errors+=("Unexpected local changes in DSperate build sources")
        return 1
    fi
    cp "$out/gl-stub.fixed" "$stub" || return 1
    if ! cp "$out/wrapper.fixed" "$wrapper"; then
        cp "$out/gl-stub.orig" "$stub"
        return 1
    fi

    rpSwap on 1500
    cmake -S "$md_build/DSperate" -B "$out/core" -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_PROJECT_INCLUDE="$md_build/cmake/dsperate-pic.cmake" \
        -DCMAKE_INTERPROCEDURAL_OPTIMIZATION="$lto" \
        -DDSPERATE_PGO=OFF "${tune[@]}" \
        -DDSPERATE_JIT="$jit" -DDSPERATE_NEON="$neon" \
        -DDSPERATE_TESTS=OFF -DDSPERATE_HEADLESS=OFF -DDSPERATE_SDL=OFF \
        -DDSPERATE_WAYLAND=OFF -DDSPERATE_CHEEVOS=OFF -DDSPERATE_NET=OFF \
        -DDSPERATE_VULKAN=OFF -DDSPERATE_GLES=OFF || status=$?
    if (( status == 0 )); then
        cmake --build "$out/core" --target dsperate_core --parallel 2 || status=$?
    fi
    if (( status == 0 )) && [[ ! -s "$out/core/src/core/libdsperate_core.a" ]]; then
        md_ret_errors+=("DSperate static core library was not generated")
        status=1
    fi
    if (( status == 0 )); then
        cmake -S "$md_build" -B "$out/lr" -G Ninja \
            -DCMAKE_BUILD_TYPE=Release -DDSPERATE_BUILD="$out/core" \
            "${wrapper_tune[@]}" || status=$?
    fi
    if (( status == 0 )); then
        cmake --build "$out/lr" --parallel 2 || status=$?
    fi
    rpSwap off
    cp "$out/gl-stub.orig" "$stub" || status=1
    cp "$out/wrapper.orig" "$wrapper" || status=1
    (( status == 0 )) || return "$status"

    # Check the shared library architecture and required Libretro symbols.
    local so="$out/lr/dsperate_libretro.so"
    [[ -s "$so" ]] || return 1
    LC_ALL=C readelf -h "$so" | grep -q "Machine:.*$machine" || return 1
    local symbol symbols
    symbols="$(nm -D --defined-only "$so")" || return 1
    for symbol in retro_api_version retro_init retro_run retro_load_game retro_get_system_info retro_serialize retro_unserialize; do
        grep -Eq "[[:space:]]${symbol}(@@[^[:space:]]+)?$" <<< "$symbols" || return 1
    done
    # Native ABI smoke check: catches unresolved dependencies before replacing
    # an installed core. No content, no video context and no frontend required.
    cat > "$out/check-libretro.c" <<'EOF'
#include <dlfcn.h>
#include <stdio.h>
#include <string.h>
#include "libretro.h"
int main(int argc, char **argv)
{
    if (argc != 2) return 1;
    void *core = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!core) { fprintf(stderr, "dlopen: %s\n", dlerror()); return 1; }
    unsigned (*api)(void) = dlsym(core, "retro_api_version");
    void (*info)(struct retro_system_info *) = dlsym(core, "retro_get_system_info");
    struct retro_system_info sys = {0};
    int ok = api && info && api() == RETRO_API_VERSION;
    if (ok) {
        info(&sys);
        ok = sys.library_name && !strcmp(sys.library_name, "DSperate");
    }
    dlclose(core);
    if (!ok) fprintf(stderr, "DSperate Libretro identity or API mismatch\n");
    else puts("DSperate native Libretro load/ABI check passed");
    return !ok;
}
EOF
    gcc -O2 -Wall -Wextra -I"$md_build/include" "$out/check-libretro.c" -ldl -o "$out/check-libretro" || return 1
    "$out/check-libretro" "$so" || return 1
    cp "$so" "$md_build/dsperate_libretro.so" || return 1
    cp "$md_build/DSperate/LICENSE" "$md_build/LICENSE-DSperate" || return 1

    cat > "$md_build/dsperate_libretro.info" <<'EOF'
display_name = "Nintendo - DS (DSperate)"
corename = "DSperate"
manufacturer = "Nintendo"
systemname = "Nintendo DS"
systemid = "nds"
supported_extensions = "nds|zip"
categories = "Emulator"
license = "GPLv3"
display_version = "v4.6.0 (libretro wrapper)"
savestate = "true"
savestate_features = "basic"
hw_render = "false"
firmware_count = 3
firmware0_desc = "Nintendo DS ARM9 BIOS (optional)"
firmware0_path = "bios9.bin"
firmware0_opt = "true"
firmware1_desc = "Nintendo DS ARM7 BIOS (optional)"
firmware1_path = "bios7.bin"
firmware1_opt = "true"
firmware2_desc = "Nintendo DS firmware (optional)"
firmware2_path = "firmware.bin"
firmware2_opt = "true"
description = "Experimental DSperate 4.6.0 native Libretro wrapper. Software rendering, optional BIOS and pointer touch. ARM64 uses JIT and NEON; x86-64 uses the interpreter. Save states are core-specific."
EOF
    md_ret_require="$md_build/dsperate_libretro.so"
}

function install_lr-dsperate() {
    md_ret_files=(
        'dsperate_libretro.so'
        'dsperate_libretro.info'
        'LICENSE'
        'LICENSE-DSperate'
        'README.md'
    )
}

function configure_lr-dsperate() {
    mkRomDir "nds"
    defaultRAConfig "nds"
    addEmulator 0 "$md_id" "nds" "$md_inst/dsperate_libretro.so"
    addSystem "nds"

    local info="$configdir/all/retroarch/cores/dsperate_libretro.info"
    if [[ "${md_mode:-}" == "remove" ]]; then
        rm -f -- "$info"
    else
        install -D -m 0644 "$md_inst/dsperate_libretro.info" "$info" || return 1
    fi
}
