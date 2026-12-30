# AGENTS.md

## Commands

- Windows native build (VS 2022+; run from cmd): `scripts/build.bat` configures and builds the x64 Release MSVC project into build/msvc-x64, then copies the launcher and hook DLL into dist/ (both gitignored).
- Linux/Proton cross build (x86_64-w64-mingw32-g++, cmake, ninja or make): `./scripts/build-proton.sh` writes build-proton/ and stages the hook DLL, attach injector, POSIX launcher and helpers into dist/proton/. It configures with -DZZZ_BUILD_TESTS=OFF.
- Shell syntax check used by CI:
  ```bash
  bash -n proton/zzz-touch-unlocker proton/prefix-session.sh proton/zzz-touch-selftest.sh scripts/build-proton.sh scripts/check-dwproton-touch.sh
  ```

## Tests

- `./proton/zzz-touch-selftest.sh` is the end-to-end Proton smoke test: synthetic ZenlessZoneZero.exe, throwaway prefix, no game. It needs dist/proton built, x86_64-w64-mingw32-gcc and the system dwproton (/usr/bin/dwproton). It exercises clean/status/dry-run/run/attach/clean; the hook is expected to load and end in `NTR_ABORT` (the dummy target has no GameAssembly) with `modeSource=FILE`. `--keep` preserves the temp dir.
- Native regression test `launcher_args_test` (tests/launcher_args_test.cpp) is built only when not cross-compiling (`ZZZ_BUILD_TESTS`, default ON), so the MinGW cross build neither builds nor registers it. It includes launcher/main.cpp directly and re-executes itself with `--child` to verify the CreateProcessW command-line round trip.
  <!-- agents-init: TODO verify build\msvc-x64\Release\launcher_args_test.exe (or ctest) on a native Windows build -->
- Pattern compatibility audit, read-only and requiring the game's UnityPlayer.dll and GameAssembly.dll (not shipped here): `python scripts/audit_compat_patterns.py <UnityPlayer.dll> <GameAssembly.dll>`. Exit 0 = COMPATIBLE_CANDIDATE, 1 = RE_AUDIT_REQUIRED, 2 = usage.

## Runtime model and traps

- Native Windows path: the launcher creates the game suspended, injects the hook DLL, waits for the hook bootstrap ready event, then resumes the game; mode arrives via the ZZZ_TOUCH_MODE environment variable. zzz-touch-unlocker.exe deliberately refuses to run under Wine/Proton (exit 4).
- Proton/dwproton path: `proton/zzz-touch-unlocker run` cleans the prefix, starts the game as the first wineserver client through dwproton waitforexitandrun, waits out the anti-cheat stage (default 6000 ms grace), then attaches with the injector via the runtime's files/bin/wine. The injector is the only writer of zzz-touch-mode.txt next to the DLL; the hook reads ZZZ_TOUCH_MODE first, then that file (`modeSource=ENV|FILE`).
- Prefix hygiene is a hard constraint: HoYoKProtect only loads its driver when the game is the first wineserver client of the prefix. Any earlier prefix client (wine cmd, wineboot, a helper, the native launcher) makes the game exit silently after ~5 s with NtRaiseHardError 0x50000018. Never add a prefix client before game launch; --no-clean is safe only after status shows the prefix clean. Do not "fix" the native launcher to run under Wine.
- Injection timing matters: the hook must arm before Unity initializes. NTR_ABORT early override arm failed means the attach was too late — lower --grace-ms. Locator polling budget is ZZZ_TOUCH_FINALIZE_TIMEOUT_MS (default 60000 ms, clamped 1000..600000).
- Address resolution is pattern-only: unique pattern match plus structural validation (hook/patterns.cpp and the locators). Do not introduce fixed RVAs or offsets. Mode 0 = desktop (game layout enum 2), mode 1 = mobile (enum 1, default). MinHook is unused; do not wire up third_party/MinHook. The unlocker does runtime patches only: do not reintroduce save/serialization interception or write game files.
- DllMain only spawns a worker thread; hook initialization runs in hook/touch_hook.cpp after the loader lock. Do not move work into DllMain.
- Logs: the hook writes logs/touch-YYYYMMDD-HHMMSS.log under the log dir (DLL directory by default; --log-dir or ZZZ_TOUCH_LOG_DIR override it), and game stdout/stderr goes to game.log there. Verdict markers in the hook log are `NTR_READY` and `NTR_ABORT <reason>`.
- `proton/prefix-session.sh` is sourced by the POSIX launcher and owns only the /proc view of prefix clients, game lookup, clean and status; it does not resolve runtime paths, launch, inject, or write the mode file. --pid in attach is the Windows-side pid printed by the injector, not the Linux pid.
- POSIX launcher exit codes: 0 ok, 1 argument/precheck failure, 2 game exited early, 3 injection failed, 4 prefix not clean. The native launcher is intentionally left out of dist/proton. MinGW links the C++ runtime statically so the hook DLL and tools can be dropped into a Proton prefix.

## Docs and repo boundaries

- README.md (English) and README_zh_CN.md (Chinese) are parallel user docs; proton/README.md (Chinese) is the detailed Proton guide. Read proton/README.md before changing proton/ or the attach path. Keep the matching README current when CLI flags, mode semantics, or runtime behavior change.
- Gitignored paths: third_party/, source/, analysis/, docs/, build/, build-proton/, dist/. There is no docs/version-compatibility.md here although README.md and README_zh_CN.md link to it (docs/ is ignored).
