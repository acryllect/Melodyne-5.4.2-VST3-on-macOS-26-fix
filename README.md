# Melodyne 5.4.2 VST3 on macOS 26 (Tahoe): root cause and fix

**Date:** 2026-12-17
**System:** macOS 26.7.3 (25G342), Apple Silicon
**Install:** Celemony Melodyne 5 Studio 5.4.2.006 (MORiA package)

## Symptom

After updating macOS to 26.4+, Melodyne loaded fine as a standalone app and under Rosetta (x86_64), and the AU worked in some hosts, but the native arm64 VST3/AU failed to load with:

> Melodyne 5.4.2 (b 006) has encountered a problem that prevents it from loading properly. Please contact Celemony Software GmbH for further assistance.

In Cubase 16 the VST3 was still listed from cache ("OK (CACHED)" in `vstscannermaster.log`), but calling `GetPluginFactory()` on `Melodyne.vst3` returned `NULL`.

## Root cause

The VST3, AU, AAX and standalone binaries are thin loaders. At startup they load the shared core from:

```
/Library/Application Support/Celemony/Bundles/MelodyneCoreF-5.4.2.006.sbb/Contents/MacOS/MelodyneCoreF
```

and call an obfuscated export symbol, `C869701EF43D`, passing the plugin bundle. That function performs a code-signature check (builds a requirement string, calls `SecStaticCodeCreateWithPath`, `SecRequirementCreateWithString`, `SecStaticCodeCheckValidity`). The release had neutralized the checks so the cracked bundle passes.

In the **arm64 slice**, the stubbed-out `SecStaticCodeCreateWithPath` call was replaced with:

```asm
mov  w0, #1
mov  x20, x0        ; x20 = 1
...
cbnz w20, 0x13b84   ; taken -> cmp w20, #3 -> b.ne 0x13ba8 -> epilogue
```

The success path at `0x13ba4` sets `mov w0, #1`, but the branched-to path at `0x13ba8` lands on two NOPs and the function epilogue, so the return value is whatever the preceding `CFRelease` call leaves in `w0`.

Up to macOS 26.3, `CFRelease` happened to leave the object pointer in `x0` (non-zero), so the loader's `if (result == 0) fail` check passed. On macOS 26.4+, `CFRelease` leaves `x0` at zero, so `C869701EF43D` returns 0, the loader shows the "Installation Error" dialog and returns a null plugin factory.

Why other configurations worked:

- **Rosetta / x86_64:** the x86_64 slice has an explicit `mov eax, 1` on the shared exit path before `ret`, so it always returns 1.
- **Standalone app:** it does not use this signature-check path the same way, so it was unaffected.
- **AAX:** uses the same CoreF loader, so it would hit the same bug in Pro Tools.

## Fix

Single 4-byte patch in the arm64 slice of the shared core, then re-sign ad-hoc.

- File: `/Library/Application Support/Celemony/Bundles/MelodyneCoreF-5.4.2.006.sbb/Contents/MacOS/MelodyneCoreF`
- Fat-binary arm64 slice file offset for vaddr `0x13ba8`: `0x3003ba8`
- Bytes before: `1f 20 03 d5` (`nop`)
- Bytes after: `20 00 80 52` (`mov w0, #1`)

The instruction at `0x13ba8` becomes `mov w0, #1`, so the function returns success (1) regardless of what `CFRelease` leaves in `w0`. The existing `mov w0, #1` at `0x13ba4` is untouched. One patch fixes VST3, AU and AAX because all of them load this same shared binary.

Then the modified bundle was ad-hoc signed again, because editing the Mach-O invalidates the old signature and arm64 code must carry a valid signature to execute:

```sh
codesign --force --sign - \
  "/Library/Application Support/Celemony/Bundles/MelodyneCoreF-5.4.2.006.sbb"
```

A backup of the original bundle was kept at:

```
/Library/Application Support/Celemony/Bundles/MelodyneCoreF-5.4.2.006.sbb.bak-original
```

Reverting means deleting the patched `.sbb` folder and renaming the backup back.

## Verification

- `codesign --verify --strict --verbose=2` on the patched bundle: "valid on disk", "satisfies its Designated Requirement".
- `C869701EF43D` called directly with the VST3 bundle: returned `0` before the patch, `1` after.
- VST3: loading `Melodyne.vst3` through `CFBundleLoadExecutable` and calling `GetPluginFactory()` returned a non-null factory (previously `NULL`).
- AU: `AudioComponentFindNext('aumf','MPLG','CLMY')` found "Celemony: Melodyne" and `AudioComponentInstanceNew` returned status `0`.
- Cubase 16 confirmed loading the VST3 after restart.

Not tested: full audio processing and GUI interaction inside a DAW session, and the AAX build in Pro Tools.

## Caveat

Reinstalling Melodyne or applying any update that replaces the CoreF bundle will overwrite the patch. The same 4-byte change and re-sign would need to be repeated on the new `MelodyneCoreF-*.sbb`.
