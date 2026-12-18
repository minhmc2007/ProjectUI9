# One UI Port Patcher (ProjectUI)

ProjectUI is a KernelSU systemless module that patches existing One UI stock files at flash time. It does not build or ship an AOSP ROM and it does not bundle Samsung APKs, JARs, DEX files, or framework resources. Patched targets use unified-diff `.patch` files applied to files decoded from the device itself; binary replacements use a committed source file with `kind=file`.

Author: `Minhmc2077`

## What v1 does

The v1 patch set (`oneui9`) targets the reference SM-A556E One UI 9 firmware profile:

| Target | Kind | Change |
|--------|------|--------|
| `floating-feature` | XML | Changes `SEC_FLOATING_FEATURE_LAUNCHER_CONFIG_ANIMATION_TYPE` from `LowEnd` to `HighEnd` and applies the live blur/AOD/3D transition floating-feature settings. |
| `settings-about` | APK (smali) | Adds a `ProjectUI Version` preference to Settings > About software information. The value is read at runtime from `ro.projectui.version`; no version literal is stored in the patch. |
| `framework-signature` | JAR (DEX) | Allows the custom platform signature in `services.jar` so patched APKs are accepted by the framework. Modeled on [UN1CA](https://github.com/UN1CA/UN1CA) commit `161575434a3c32c81b32531839458f87f623bc5f`, based on EverestOS-AOSP `frameworks_base` commit `9d302efb52770dfb85e19c51ad31f781c7844ca3`. The embedded certificate is the non-secret `keys/testkey.der`. |
| `liveblur-surfaceflinger`, `liveblur-libandroid-runtime`, `liveblur-libgui`, `liveblur-libui` | file | Replaces the SurfaceFlinger and runtime binaries with the committed live blur payloads; `system.prop` enables background blur. |

The About screen section is added alongside the stock fields and preserves them. The ProjectUI version is single-sourced from `PROJECT_VERSION := 9` in the root `Makefile`. The build generates `module.prop` (`version=9`) and `system.prop` (`ro.projectui.version=9`); changing the Makefile and rebuilding updates the displayed version without editing any `.patch`.

The framework signature bypass follows UN1CA's approach and deliberately credits UN1CA in the patch header and in this README.

## Requirements

Device install:

- Samsung arm64 device running One UI (non-Samsung, non-arm64, missing One UI, or missing metamodule devices abort before changes).
- KernelSU with an active system-mounting metamodule (`/data/adb/metamodule` must resolve to an enabled module with `module.prop`).
- Stock target fingerprint matching a profile in the selected patch set. v1 matches SM-A556E on One UI 9.
- About 2 GB free space under `$TMPDIR` during install (the workspace peaks around 1.4 GB; KernelSU's `/dev/tmp` tmpfs has about 2.8 GB on the 8 GB reference device).
- Offline install; the runtime and patch engine are inside the module zip.

Host build/validation:

- Linux x86_64 with `make`, `git`, `curl`, `zip`, `unzip`, `xz`, a host JDK for `javac`/Gradle, and `clang` or `aarch64-linux-gnu-gcc` for the arm64 preload helper.
- `adb` for `make validate` with one authorized device (or `ANDROID_SERIAL`).

## Build

```sh
git submodule update --init --recursive
make tools
make build
```

`make tools` fetches the pinned inputs in `toolchain.lock` into `build/toolchain/` and checks their SHA-256:

- Full JDK 8 arm64 archive `jre-8-aarch64.tar.xz` from `Project-crafting/openjdk-android-hostcraft`.
- Apktool 2.9.3.
- uber-apk-signer 1.3.0.
- Compiled `smali.jar` and `baksmali.jar` built from the pinned `google/smali` submodule.
- Java helper `helper.jar` built from `helper/Repack.java` and `helper/SplitDex.java`.
- `jre_untag.so`, an arm64 preload shim built from `helper/jre_untag.c`.

The build output is `build/dist/projectui-9.zip`. It contains only `module.prop`, `system.prop`, `customize.sh`, `lib/`, `patches/`, and `tools/`; it never contains `system/` or vendor files. The zip is reproducible byte-for-byte from the same source revision and `toolchain.lock`. `scripts/build.sh` also verifies that the framework patch embeds `keys/testkey.der` and that `module.prop` uses author `Minhmc2077`.

CI builds on x86_64 Linux via `.github/workflows/build.yml`; do not run the full build on a low-memory phone.

## Install behavior

`customize.sh` runs inside KernelSU at flash time:

1. Preflight checks `KSU=true`, `ARCH=arm64`, Samsung manufacturer, arm64 ABI/machine, One UI version, and an active metamodule.
2. Reads genuine stock files from the underlying root block device (`/proc/mounts` root entry, mounted read-only in a temporary workspace) so KernelSU/magic-mount overlays do not hide the real stock file. If the root block device cannot be mounted, it falls back to live paths with a trace entry.
3. Extracts the JRE and toolchain into a temporary workspace, installs device Samsung framework resources for apktool, and selects matching patch sets from data-only manifests.
4. For each target, verifies the stock SHA-256, decodes it, dry-runs and applies each patch in manifest order, then rebuilds it. Any mismatch, decode failure, patch conflict, or rebuild failure aborts the whole install.
5. Stages every rebuilt file and declared stale-ODEX/VDEX/ART whiteout into `$MODPATH/system` in one final step only after all targets succeed. On success `module.prop` is updated with the version, patch set, and `success`.

On failure, a reportable log is written to `/storage/emulated/0/Download/projectui-install-<UTC>.log` (falling back to `/sdcard/Download` or the temporary directory) with device profile, failure stage, failing command, exit code, and bounded tool output. The log path is printed in the installer UI.

### On-device toolchain details

- The JRE 8 build crashes on Android bionic because heap pointers are tagged with `0xB4`; `helper/jre_untag.c` interposes `JLI_Launch` and calls `mallopt(-204, 0)` before forwarding to the real JVM entry. `module/lib/toolchain.sh` generates a `java` wrapper that sets `LD_PRELOAD`/`LD_LIBRARY_PATH` accordingly.
- Device firmware has no `aapt2`, so `apktool b` cannot run on the phone. APK targets are decoded with the device Samsung framework resources, patched in smali, and rebuilt by reassembling changed `smali*` directories into DEX with `smali`, repacking a copy of the stock APK with `helper.jar` (`Repack`, deterministic timestamps, STORED alignment, old signatures stripped), and signing with `uber-apk-signer` using the committed `keys/testkey.jks`.
- JAR targets are DEX-only. `services.jar` contains concatenated DEX 041 containers; `helper/SplitDex.java` counts the images and baksmali part selectors decode them into `smali`, `smali_classes2`, etc. Changed directories are reassembled into DEX 040 `classes*.dex` entries and repacked into a copy of the stock JAR.
- Raw file targets (`kind=file`) are not patched or rebuilt. The manifest names a committed `source=` payload and optional `mode=` permission, and install copies that file into `$MODPATH/system` at the target path (magic-mounted by KernelSU).

## Signing key

`keys/testkey.jks` is a committed, non-secret test key used to re-sign rebuilt APKs and to identify the custom platform signature in the framework patch. Keystore/key password and alias are all `projectui`. Certificate details are in `keys/README.md`.

## Tests and validation

```sh
make test    # offline manifest, profile, device preflight, patch, and data tests
make lint    # validate all patch set manifests against the manifest contract
make validate ANDROID_SERIAL=<serial>
```

`make validate` pulls every manifest target from the connected device into ignored `build/validation/` (reading genuine stock via a temporary read-only root mount when possible), verifies hashes, decodes using device framework resources, and applies each patch with the same engine as the installer. It prints `PASS <target>` or `CONFLICT ...`, never writes vendor files into tracked paths, and removes the workspace unless `KEEP=1`.

Exit codes: `0` all targets pass, `1` fingerprint/decode/patch conflict, `2` setup or manifest error.

## Repository layout

```text
Makefile                 # PROJECT_VERSION := 9; build/test/lint/validate/tools/clean
toolchain.lock           # pinned URLs, checksums, submodule commit, contract id
module/
  module.prop.in         # generated module.prop template
  customize.sh           # KernelSU installer entry
  lib/                   # shared shell engine (preflight, stock, manifest, decode, apply, rebuild, stage)
  patches/oneui9/        # manifest.conf, .patch files, and committed kind=file payloads
scripts/
  toolchain.sh           # fetch/verify toolchain, build helper + smali/baksmali
  build.sh               # stage payload and deterministic zip
  validate.sh            # adb validation CLI
  lint-manifest.sh       # manifest contract linter
helper/
  Repack.java            # deterministic zip/apk/jar repacker and signature stripper
  SplitDex.java          # DEX/DEX 041 container counter
  jre_untag.c            # bionic heap-tag workaround preload
keys/                    # committed non-secret test key and certificate
tests/                   # offline shell tests and fixtures
third_party/smali        # google/smali submodule
third_party/baksmali     # google/smali submodule (same monorepo builds both tools)
```

Generated files under `build/` (including validation pulls) are ignored.

## Credits

- Framework signature bypass: UN1CA commit `161575434a3c32c81b32531839458f87f623bc5f` and EverestOS-AOSP `frameworks_base` commit `9d302efb52770dfb85e19c51ad31f781c7844ca3`.
- Live blur binaries and floating-feature settings: `s_series_anim_blur_a55` (HazyxLeaf).
- arm64 JDK 8 runtime: `Project-crafting/openjdk-android-hostcraft`.
- Apktool, smali/baksmali (`google/smali`), and uber-apk-signer.
