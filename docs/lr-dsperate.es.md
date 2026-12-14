# lr-dsperate (experimental)

Wrapper: https://github.com/thwonp/dsperate-lr/tree/27b9d76fb4c900d29f9629806f316527b5da90c2
DSperate: https://github.com/beebono/DSperate/tree/99618eb956c66083618395dbae9bb5cbf0241d16

Native AArch64, Release, JIT/NEON, software only, no PGO. Uses the upstream two-CMake approach and PIC include. No XINIT or modifications to the existing default emulator or global RetroArch core options. Build jobs limited to two. GCC 12 on Debian 12 is the target; no ARM64 build or hardware execution has yet been verified. PGO and GPU acceleration are deliberately out of scope for this baseline. The wrapper's original PGO-fingerprint patch is not needed with PGO OFF.

The wrapper exposes pointer touch, not an analog-controlled stylus; CPAD patches are unrelated. The frame skip requires the frontend audio-buffer-status callback; test RetroArch behavior before relying on it. Quick saves are not compatible with other DS cores. Back up SRAM and states or use separate RetroArch save directories before comparison.

Validation: build checks ELF architecture and Libretro symbols; then test Mario Kart DS in X11 and TTY, audio, reset, exit/relaunch, SRAM, save states, pointer, frame skip off and auto. Compare equal configurations and scenes against melonDS-ReARMed. No performance claims are made.

Platform detection: the module is visible on generic RetroPie platforms (including boards with an empty platform name). The native GCC/G++ AArch64 target check in the build function remains mandatory; x86-64 builds are not supported.
