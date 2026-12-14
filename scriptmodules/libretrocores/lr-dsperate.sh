#!/usr/bin/env bash

# This file is part of RetroPie-Extra.
# DSperate and its libretro wrapper are GPL-3.0-or-later.

rp_module_id="lr-dsperate"
rp_module_desc="NDS emu - DSperate libretro (experimental AArch64 software renderer)"
rp_module_help="ROM Extensions: .nds .zip\n\nCopy your Nintendo DS roms to $romdir/nds\n\nOptional BIOS: bios9.bin, bios7.bin and firmware.bin in $biosdir. Otherwise FreeBIOS and generated firmware are used. Native ARM64 build with JIT and NEON; no XINIT, no PGO. Touch input currently requires the libretro pointer. Back up existing DS saves and states before testing another core."
rp_module_licence="GPL3 https://raw.githubusercontent.com/thwonp/dsperate-lr/27b9d76fb4c900d29f9629806f316527b5da90c2/LICENSE"
rp_module_repo="git https://github.com/thwonp/dsperate-lr.git main 27b9d76fb4c900d29f9629806f316527b5da90c2"
rp_module_section="exp"
# RetroPie generic ARM boards may not expose the aarch64 platform flag.
# Check the actual compiler target in build_lr-dsperate instead.
rp_module_flags=""

function depends_lr-dsperate() {
    getDepends build-essential git cmake ninja-build pkg-config
}

function sources_lr-dsperate() {
    gitPullOrClone || return 1
    [[ "$(git -C "$md_build" rev-parse HEAD)" == "27b9d76fb4c900d29f9629806f316527b5da90c2" ]] || return 1
    # gitPullOrClone checks out the pinned wrapper after cloning/updating.
    # Update the nested repository again for that exact wrapper revision.
    git -C "$md_build" submodule sync --recursive || return 1
    git -C "$md_build" submodule update --init --recursive || return 1
    [[ "$(git -C "$md_build/DSperate" rev-parse HEAD)" == "99618eb956c66083618395dbae9bb5cbf0241d16" ]] || return 1
}

function build_lr-dsperate() {
    if [[ "$(gcc -dumpmachine)" != aarch64* || "$(g++ -dumpmachine)" != aarch64* ]]; then
        md_ret_errors+=("lr-dsperate requires a native AArch64 compiler and userspace")
        return 1
    fi

    local out="$md_build/build-retropie"
    local status=0
    # Unlike upstream build.sh, use native tools and no version-specific PGO.
    # Build both parts with the same compiler and matching JIT/NEON definitions.
    rm -rf -- "$out"
    mkdir -p "$out" || return 1
    rpSwap on 1500
    cmake -S "$md_build/DSperate" -B "$out/core" -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_PROJECT_INCLUDE="$md_build/cmake/dsperate-pic.cmake" \
        -DDSPERATE_PGO=OFF -DDSPERATE_TUNE=-mtune=cortex-a55 \
        -DDSPERATE_JIT=ON -DDSPERATE_NEON=ON \
        -DDSPERATE_TESTS=OFF -DDSPERATE_HEADLESS=OFF -DDSPERATE_SDL=OFF \
        -DDSPERATE_WAYLAND=OFF -DDSPERATE_CHEEVOS=OFF -DDSPERATE_NET=OFF \
        -DDSPERATE_VULKAN=OFF -DDSPERATE_GLES=OFF || status=$?
    if (( status == 0 )); then
        cmake --build "$out/core" --target dsperate_core --parallel 2 || status=$?
    fi
    if (( status == 0 )); then
        cmake -S "$md_build" -B "$out/lr" -G Ninja \
            -DCMAKE_BUILD_TYPE=Release -DDSPERATE_BUILD="$out/core" \
            -DCMAKE_CXX_FLAGS=-mtune=cortex-a55 || status=$?
    fi
    if (( status == 0 )); then
        cmake --build "$out/lr" --parallel 2 || status=$?
    fi
    rpSwap off
    (( status == 0 )) || return "$status"

    # Check the shared library architecture and required Libretro symbols.
    local so="$out/lr/dsperate_libretro.so"
    [[ -s "$so" ]] || return 1
    LC_ALL=C readelf -h "$so" | grep -q "Machine:.*AArch64" || return 1
    local symbol symbols
    symbols="$(nm -D --defined-only "$so")" || return 1
    for symbol in retro_init retro_run retro_load_game retro_get_system_info retro_serialize retro_unserialize; do
        grep -Eq "[[:space:]]${symbol}(@@[^[:space:]]+)?$" <<< "$symbols" || return 1
    done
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
display_version = "v3.3.0 (libretro wrapper)"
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
description = "Experimental DSperate Libretro wrapper for AArch64. Software rendering, JIT, optional BIOS and pointer touch. Save states are core-specific."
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
