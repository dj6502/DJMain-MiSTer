# Release notes

English / [日本語](RELEASE.ja.md)

The newest release is at the top. The version is the date in the name of the rbf.

## 2026-12-30

`releases/DJMain_20261230.rbf` (the bottom of the OSD shows `2026-12-30 21:03:44`)

### New

- **Titles run straight from a CHD.** Converting it to a raw image is no longer needed. This takes the included `MiSTer_chd` and two lines in `MiSTer.ini`; see "Preparing the hard disk image" in the [README](README.md). Raw images work as before
- **Larger ROMs**, for your own MRAs: program up to 4MB, sprites up to 4MB, tiles up to 8MB. The titles listed in the README do not use them

### Fixed

- Horizontal stripes in the sprites when many of them wait off the screen, as in the song select of 2nd MIX in Event Mode
- The music could fall behind the picture for good when the memory was busy. It now catches up
- 3rd MIX could not find its ROMs under the name MAME gives them. The set this core uses (ver JA-A) is `bm3rdmixa` in MAME, and its MRA now looks for `bm3rdmixa.zip`. A `bm3rdmix.zip` with the same files still works. Thanks to alhumbra ([#1](https://github.com/dj6502/DJMain-MiSTer/pull/1))

### Known problems

- The first beatmania stopped once with `E730 HDD ERROR` before the song select. It did not happen again in 11 more starts, and the cause is not known

### Updating from 2026-11-20

1. Delete `_Arcade/cores/DJMain_20261120.rbf` and put `DJMain_20261230.rbf` there
2. Replace `beatmania 3rd MIX.mra` with the new one. Its settings and button mapping are kept
3. To use CHDs, also set up `MiSTer_chd` as the README describes

The other MRAs, and the ROMs and raw images you have, can stay as they are.

## 2026-11-20

First release.
