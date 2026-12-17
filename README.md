# Melodyne 5.4.2 VST3 fix for macOS 26 (Tahoe)

Fixes the "Installation Error" when loading Melodyne 5.4.2.006 as a VST3, AU or AAX on macOS 26.4 and later (Apple Silicon).

The fix modifies the existing installation in place. No reinstall or update needed.

## Who this is for

- Apple Silicon Mac (M1/M2/M3/M4/M5)

- macOS 26.4 or later (tested on macOS 26.7.3)

- Melodyne 5 Studio 5.4.2.006 installed (the MORiA 5.4.2.006 package)

- A DAW where Melodyne previously failed with:

  > Melodyne 5.4.2 (b 006) has encountered a problem that prevents it from loading properly. Please contact Celemony Software GmbH for further assistance.

The standalone Melodyne app and running the DAW under Rosetta were already working, so they are not affected. Intel Macs do not have this problem.

## Quick fix

1. Open Terminal.

2. Run the patch script from this folder:

   ```sh
   cd /path/to/Melodyne-Tahoe-Fix
   sudo sh patch-melodyne-tahoe.sh
   ```

   If the folder is in Downloads:

   ```sh
   cd ~/Downloads/Melodyne-Tahoe-Fix
   sudo sh patch-melodyne-tahoe.sh
   ```

   Terminal asks for your Mac login password. Nothing appears while you type; press Return.

3. Quit and reopen your DAW. If Melodyne still does not show up, rescan plugins in the DAW.

Expected output:

```
Patched arm64 instruction at 0x13ba8 (nop -> mov w0, #1).
Re-signing /Library/Application Support/Celemony/Bundles/MelodyneCoreF-5.4.2.006.sbb ...
... valid on disk
... satisfies its Designated Requirement
Done. Restart your DAW.
```

If you run the script a second time it reports "Already patched" and makes no changes.

The script creates a backup of the original bundle before changing anything:

```
/Library/Application Support/Celemony/Bundles/MelodyneCoreF-5.4.2.006.sbb.bak-original
```

## How to undo

```sh
cd /path/to/Melodyne-Tahoe-Fix
sudo sh revert-melodyne-tahoe.sh
```

This puts the backup back. If you prefer to do it by hand:

```sh
sudo rm -rf "/Library/Application Support/Celemony/Bundles/MelodyneCoreF-5.4.2.006.sbb"
sudo mv "/Library/Application Support/Celemony/Bundles/MelodyneCoreF-5.4.2.006.sbb.bak-original" \
        "/Library/Application Support/Celemony/Bundles/MelodyneCoreF-5.4.2.006.sbb"
```

## Why it breaks on macOS 26.4

The VST3, AU, AAX and standalone loaders all share the same core binary:

```
/Library/Application Support/Celemony/Bundles/MelodyneCoreF-5.4.2.006.sbb/Contents/MacOS/MelodyneCoreF
```

At startup the plugins call the core's `C869701EF43D` function, which checks the plugin's code signature and returns 1 on success, 0 on failure. In this release the check is stubbed out, and in the arm64 slice the success path falls through to the function return without setting the return register. It relies on whatever the previous `CFRelease` call happened to leave in `w0`.

Up to macOS 26.3, `CFRelease` left a non-zero value in `x0`, so the loader saw "success". On macOS 26.4+, `CFRelease` zeroes `x0`, so the call returns 0, the loader shows the "Installation Error" dialog and refuses to load the plugin.

The x86_64 slice sets the return value explicitly (`mov eax, 1`), which is why running under Rosetta worked. The standalone app does not go through this check in the same way, which is why it kept working.

## What the patch changes

One instruction in the arm64 slice of `MelodyneCoreF`:

|                 |                                                              |
| --------------- | ------------------------------------------------------------ |
| File            | `/Library/Application Support/Celemony/Bundles/MelodyneCoreF-5.4.2.006.sbb/Contents/MacOS/MelodyneCoreF` |
| Virtual address | `0x13ba8` (file offset `0x3003ba8` in this build)            |
| Before          | `1f 20 03 d5` (`nop`)                                        |
| After           | `20 00 80 52` (`mov w0, #1`)                                 |

The function now returns 1 (success) on its normal exit path instead of relying on the leftover register value. The modified bundle is then re-signed ad-hoc with `codesign --force --sign -`, because any edit invalidates the existing Mach-O signature and arm64 code must have a valid signature to load.

Patching the shared core covers VST3, AU and AAX at once. Standalone is unaffected but shares the same file, so it continues to work.

The script checks that the binary is the expected universal build and that the bytes at the patch offset match before writing anything. If the build is different, it stops with "unexpected bytes" and leaves the installation untouched.

## Manual patch (if you prefer not to run the script)

Make a backup first:

```sh
sudo cp -Rp "/Library/Application Support/Celemony/Bundles/MelodyneCoreF-5.4.2.006.sbb" \
           "/Library/Application Support/Celemony/Bundles/MelodyneCoreF-5.4.2.006.sbb.bak-original"
```

Patch the four bytes:

```sh
sudo python3 - <<'PY'
p = "/Library/Application Support/Celemony/Bundles/MelodyneCoreF-5.4.2.006.sbb/Contents/MacOS/MelodyneCoreF"
d = bytearray(open(p, "rb").read())
off = 0x3003ba8
old = bytes.fromhex("1f2003d5")  # nop
new = bytes.fromhex("20008052")  # mov w0, #1
if d[off:off+4] == new:
    print("Already patched")
elif d[off:off+4] == old:
    d[off:off+4] = new
    open(p, "wb").write(d)
    print("Patched")
else:
    raise SystemExit("Unexpected bytes at patch offset, aborting")
PY
```

Re-sign and verify:

```sh
sudo codesign --force --sign - "/Library/Application Support/Celemony/Bundles/MelodyneCoreF-5.4.2.006.sbb"
sudo codesign --verify --strict --verbose=2 "/Library/Application Support/Celemony/Bundles/MelodyneCoreF-5.4.2.006.sbb"
```

Then restart the DAW.

## Troubleshooting

**`error: not found: .../MelodyneCoreF`**
Melodyne 5.4.2.006 is not installed at the standard location, or a different version is installed. This fix is specific to 5.4.2.006.

**`unexpected bytes at 0x13ba8 ...`**
The installed `MelodyneCoreF` is a different build. Nothing was changed. Only the 5.4.2.006 build has been tested.

**`error: run this with sudo`**
Run the script with `sudo sh patch-melodyne-tahoe.sh` as shown above.

**Plugin still fails after the patch**
Fully quit the DAW (not just close the project), reopen it, and rescan plugins. Make sure the DAW is running natively (not under Rosetta). Verify the signature with:

```sh
sudo codesign --verify --strict --verbose=2 "/Library/Application Support/Celemony/Bundles/MelodyneCoreF-5.4.2.006.sbb"
```

You should see "valid on disk" and "satisfies its Designated Requirement".

**After reinstalling or updating Melodyne**
A reinstall or update replaces the CoreF bundle and undoes the patch. Run the patch script again on the new install if it is the same 5.4.2.006 build; if it is a newer Melodyne version, check whether that version already works on macOS 26.4+ before patching.

## Files in this folder

- `patch-melodyne-tahoe.sh` - applies the patch and re-signs the bundle
- `revert-melodyne-tahoe.sh` - restores the original bundle from the backup
- `README.md` - this guide
