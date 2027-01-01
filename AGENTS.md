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

- Native Windows path: the launcher creates the game suspended, injects the hook DLL, waits for the hook bootstrap ready event, then resumes the game; mode arrives via the ZZZ_TOUCH_MODE environment variable. zzz-touch-unlocker.exe still deliberately refuses to run under Wine/Proton (exit 4), but that is an intentional support boundary, not a technical impossibility. The old "first wineserver client" explanation was withdrawn after the 2027-01-01 review; see `CORRECTION_PLAN.md` and `proton/README.md`.
- Proton/dwproton path: `proton/zzz-touch-unlocker run` cleans the prefix, starts the game through dwproton waitforexitandrun, waits out the startup grace (default 6000 ms), then attaches with the injector via the runtime's files/bin/wine. The injector is the only writer of zzz-touch-mode.txt next to the DLL; the hook reads ZZZ_TOUCH_MODE first, then that file (`modeSource=ENV|FILE`).
- Verified launch model (2027-01-01, dwproton 11.0-20, ZZZ 3.4.0, Genshin CN 7.3.0): dwproton/Proton starts its built-in `C:\windows\system32\steam.exe` stub before the game, and a live steam.exe ancestor is what the games require under Wine. With it, launching the game through dwproton, pre-warming the prefix with `wine cmd /c exit` (ZZZ 5/5), and creating the game suspended from a Wine helper then resuming it all passed. Without that ancestor, bare runtime wine failed on Genshin after ~5 s (driverError 643, ZwLoadDriver c0000355, NtRaiseHardError 0x50000018). The old claims "game must be the first wineserver client", "any earlier prefix client kills it", and "early OpenProcess with VM access kills it" are not supported and must not be reintroduced as facts. One of 5 cold ZZZ runs still failed with the same signature; its cause is unknown.
- Prefix cleaning is operational hygiene, not a HoYoKProtect requirement: keep `clean`/`status` for reproducibility and stale-process cleanup, but do not describe `--no-clean` as a protect-triggered hazard. Injection timing still matters for hook arming: the hook must arm before Unity initializes; NTR_ABORT early override arm failed means the attach was too late — lower --grace-ms. The anti-cheat-driver rationale for the grace gate is unproven, and real-game hook injection timing has not been re-verified since the review (the actual native launcher binary and older game versions were not re-tested). Locator polling budget is ZZZ_TOUCH_FINALIZE_TIMEOUT_MS (default 60000 ms, clamped 1000..600000).
- Address resolution is pattern-only: unique pattern match plus structural validation (hook/patterns.cpp and the locators). Do not introduce fixed RVAs or offsets. Mode 0 = desktop (game layout enum 2), mode 1 = mobile (enum 1, default). MinHook is unused; do not wire up third_party/MinHook. The unlocker does runtime patches only: do not reintroduce save/serialization interception or write game files.
- DllMain only spawns a worker thread; hook initialization runs in hook/touch_hook.cpp after the loader lock. Do not move work into DllMain.
- Logs: the hook writes logs/touch-YYYYMMDD-HHMMSS.log under the log dir (DLL directory by default; --log-dir or ZZZ_TOUCH_LOG_DIR override it), and game stdout/stderr goes to game.log there. Verdict markers in the hook log are `NTR_READY` and `NTR_ABORT <reason>`.
- `proton/prefix-session.sh` is sourced by the POSIX launcher and owns only the /proc view of prefix clients, game lookup, clean and status; it does not resolve runtime paths, launch, inject, or write the mode file. --pid in attach is the Windows-side pid printed by the injector, not the Linux pid.
- POSIX launcher exit codes: 0 ok, 1 argument/precheck failure, 2 game exited early, 3 injection failed, 4 prefix not clean. The native launcher is intentionally left out of dist/proton. MinGW links the C++ runtime statically so the hook DLL and tools can be dropped into a Proton prefix.

## Docs and repo boundaries

- README.md (English) and README_zh_CN.md (Chinese) are parallel user docs; proton/README.md (Chinese) is the detailed Proton guide. Read proton/README.md and `CORRECTION_PLAN.md` before changing proton/ or the attach path. Keep the matching README current when CLI flags, mode semantics, or runtime behavior change. `CORRECTION_PLAN.md` holds the re-verification facts and the pending code/test corrections; update it as items are completed.
- Gitignored paths: third_party/, source/, analysis/, docs/, build/, build-proton/, dist/. There is no docs/version-compatibility.md here although README.md and README_zh_CN.md link to it (docs/ is ignored).
