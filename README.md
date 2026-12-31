# DJMain for MiSTer

English / [日本語](README.ja.md)

What changed in each release: [RELEASE.md](RELEASE.md)

Happy 28th "20, November"! We are very happy to release this core on November 20.

This repository is a core that runs Konami's DJMain arcade board on the MiSTer FPGA (DE10-Nano).

**No ROMs or disk images are included.** You have to supply your own.

The titles from 4th MIX to THE FINAL also need the disk's ATA password.

**Please do not ask anything about ROMs, disk images or ATA passwords.**

## Why this exists

beatmania is 28 years old, and you will hardly find one in an arcade any more.

The DJMain board carries a hard disk. Hard disks wear out with age, so most of the boards still around will stop working sooner or later.

This project began to preserve a working environment for beatmania, the origin of music game culture.

### On using AI

We know some people dislike source code written by AI. We chose to record how the board behaves while boards still exist, and we hope this is taken as a preservation effort.

## Supported titles

The core should support the DJMain titles from the first beatmania to THE FINAL, and Pop'n Music 1 to 3 (not every title has been checked).

Other titles that run on the DJMain board can be supported by writing an MRA file for them.

<table>
  <tr>
    <td align="center"><img src="docs/titles/bm1stmix.png" width="160" alt="beatmania"><br>beatmania</td>
    <td align="center"><img src="docs/titles/bm2ndmix.png" width="160" alt="beatmania 2nd MIX"><br>2nd MIX</td>
    <td align="center"><img src="docs/titles/bm3rdmix.png" width="160" alt="beatmania 3rd MIX"><br>3rd MIX</td>
    <td align="center"><img src="docs/titles/bmcompmx.png" width="160" alt="beatmania Complete MIX"><br>Complete MIX</td>
    <td align="center"><img src="docs/titles/bm4thmix.png" width="160" alt="beatmania 4th MIX"><br>4th MIX</td>
  </tr>
  <tr>
    <td align="center"><img src="docs/titles/bm5thmix.png" width="160" alt="beatmania 5th MIX"><br>5th MIX</td>
    <td align="center"><img src="docs/titles/bmcompm2.png" width="160" alt="beatmania Complete MIX 2"><br>Complete MIX 2</td>
    <td align="center"><img src="docs/titles/bmclubmx.png" width="160" alt="beatmania Club MIX"><br>Club MIX</td>
    <td align="center"><img src="docs/titles/bmcorerm.png" width="160" alt="beatmania CORE REMIX"><br>CORE REMIX</td>
    <td align="center"><img src="docs/titles/bm6thmix.png" width="160" alt="beatmania 6th MIX"><br>6th MIX</td>
  </tr>
  <tr>
    <td align="center"><img src="docs/titles/bm7thmix.png" width="160" alt="beatmania 7th MIX"><br>7th MIX</td>
    <td align="center"><img src="docs/titles/bmfinal.png" width="160" alt="beatmania THE FINAL"><br>THE FINAL</td>
    <td align="center"><img src="docs/titles/popn1a.png" width="160" alt="Pop'n Music"><br>Pop'n Music</td>
    <td align="center"><img src="docs/titles/popn2.png" width="160" alt="Pop'n Music 2"><br>Pop'n Music 2</td>
    <td align="center"><img src="docs/titles/popn3.png" width="160" alt="Pop'n Music 3"><br>Pop'n Music 3</td>
  </tr>
</table>

| Title | Disk password? |
|---|---|
| beatmania (1st MIX) | - |
| beatmania 2nd MIX | - |
| beatmania 3rd MIX | - |
| beatmania Complete MIX | - |
| beatmania 4th MIX | yes |
| beatmania 5th MIX | yes |
| beatmania Complete MIX 2 | yes |
| beatmania Club MIX | yes |
| beatmania CORE REMIX | yes |
| beatmania 6th MIX | yes |
| beatmania 7th MIX | yes |
| beatmania THE FINAL | yes |
| Pop'n Music | - |
| Pop'n Music 2 | - |
| Pop'n Music 3 | - |

Featuring DREAMS COME TRUE? What's that? 🤔

## Using it

### What you need

- A MiSTer (DE10-Nano, a 32MB SDRAM board and the I/O board)
- The ROM set of the title (a MAME-format zip, e.g. `bm1stmix.zip`)
- The hard disk image: a CHD from MAME, or a raw image converted from it (see "Preparing the hard disk image" below)
- For beatmania 4th MIX and later, the password of the disk (see "Titles with a locked disk" below)

### Where the files go on the SD card

Copy the files in `releases/` of this repository to the SD card (`/media/fat/`) as below: the MRAs to `_Arcade/_DJMain/`, the rbf to `_Arcade/cores/` and `MiSTer_chd` to the top of the card. Then put the ROM zips and disk images in `games/djmain/`.

```
/media/fat/
├── MiSTer_chd                             <- from releases/, for way A (CHD) only
├── _Arcade/
│   ├── _DJMain/
│   │   ├── beatmania.mra                  <- the MRAs from releases/
│   │   ├── beatmania 2nd MIX.mra
│   │   ├── beatmania 3rd MIX.mra
│   │   ├── beatmania Complete MIX.mra
│   │   ├── beatmania 4th MIX.mra
│   │   ├── beatmania 5th MIX.mra
│   │   ├── beatmania Complete MIX 2.mra
│   │   ├── beatmania Club MIX.mra
│   │   ├── beatmania CORE REMIX.mra
│   │   ├── beatmania 6th MIX.mra
│   │   ├── beatmania 7th MIX.mra
│   │   ├── beatmania THE FINAL.mra
│   │   ├── Pop'n Music.mra
│   │   ├── Pop'n Music 2.mra
│   │   └── Pop'n Music 3.mra
│   └── cores/
│       └── DJMain_YYYYMMDD.rbf            <- from releases/, as it is
└── games/
    └── djmain/
        ├── bm1stmix.zip                   <- the ROM zips
        ├── bm2ndmix.zip
        ├── bm3rdmixa.zip
        ├── bmcompmx.zip
        ├── bm4thmix.zip
        ├── bm5thmix.zip
        ├── bmcompm2.zip
        ├── bmclubmx.zip
        ├── bmcorerm.zip
        ├── bm6thmix.zip
        ├── bm7thmix.zip
        ├── bmfinal.zip
        ├── popn1a.zip
        ├── popn2.zip
        ├── popn3.zip
        ├── bm1stmix/
        │   └── bm1stmix.chd               <- the disk images (.chd or .img)
        ├── bm2ndmix/
        │   └── bm2ndmix.img
        ├── bm3rdmixa/
        │   └── bm3rdmixa.img
        ├── bmcompmx/
        │   └── bmcompmx.img
        ├── bm4thmix/
        │   └── bm4thmix.img
        ├── bm5thmix/
        │   └── bm5thmix.img
        ├── bmcompm2/
        │   └── bmcompm2.img
        ├── bmclubmx/
        │   └── bmclubmx.img
        ├── bmcorerm/
        │   └── bmcorerm.img
        ├── bm6thmix/
        │   └── bm6thmix.img
        ├── bm7thmix/
        │   └── bm7thmix.img
        ├── bmfinal/
        │   └── bmfinal.img
        ├── popn1a/
        │   └── popn1a.img
        ├── popn2/
        │   └── popn2.img
        └── popn3/
            └── popn3.img
```

- Put the MRAs in a folder of their own, `_Arcade/_DJMain/`; the menu then shows them under Arcade > DJMain. The folder name must start with `_`, or the MiSTer menu does not show it. The core itself has to be in `_Arcade/cores/`, because MiSTer looks for cores only there
- The MRAs name `DJMain` in their `<rbf>` tag; the file can keep its date. If several `DJMain*.rbf` are in `_Arcade/cores/`, MiSTer uses the one whose name sorts last (the latest date), so remove old ones
- Put the ROM zips of every title in `games/djmain/`, and each disk image in a folder of its own under it (a folder per title keeps them apart; directly in `games/djmain/` works too). The ROMs do not go in `games/mame/`
- You pick the disk image with `Mount Disk` in the OSD after the core starts

### Preparing the hard disk image

MAME keeps hard disks as `.chd` files. There are two ways to use one. The games run the same either way, so choose one:

| | A. Use the CHD as it is | B. Convert it to a raw image |
|---|---|---|
| File to mount | `.chd` | `.img` |
| Conversion on a PC | Not needed | Needed (`chdman`) |
| Setup on the MiSTer | `MiSTer_chd` and two lines in `MiSTer.ini` | None |
| Space on the SD card | Smaller (first beatmania 0.13GB, THE FINAL 2.4GB) | Larger (1.4GB, 10GB) |

#### A. Use the CHD as it is

The standard MiSTer Main (the program that runs MiSTer's menu and reads the disk) cannot read a CHD for this core, so `releases/` has a version that can: `MiSTer_chd`. It is used for DJMain only; your standard Main stays as it is.

1. Copy `releases/MiSTer_chd` to the top of the SD card (`/media/fat/MiSTer_chd`)
2. Add these two lines at the end of `/media/fat/MiSTer.ini` (if there is no such file, copy `MiSTer_example.ini` to `MiSTer.ini` first)

   ```ini
   [DJMain]
   main=MiSTer_chd
   ```

3. Put the `.chd` in the title's folder, e.g. `games/djmain/bm1stmix/bm1stmix.chd`. Any file name works
4. Start the title and pick the `.chd` with `Mount Disk` in the OSD

If the game does not start, check steps 1 and 2: `Mount Disk` lists `.chd` files even with the standard Main, but the game cannot read them. If it stops with `E740`, see "Titles with a locked disk" below. To go back to the standard Main, delete the two lines.

#### B. Convert it to a raw image

This works with the standard Main; `MiSTer_chd` and the change to `MiSTer.ini` are not needed.

1. On a PC, expand the CHD with `chdman`, which comes with MAME (on Homebrew, `brew install rom-tools`)

   ```sh
   chdman extractraw -i 753jaa11.chd -o bm1stmix.img
   ```

   `tools/chd2img.sh` does the same:

   ```sh
   ./tools/chd2img.sh 753jaa11.chd bm1stmix.img
   ```

2. Put the `.img` in the title's folder, e.g. `games/djmain/bm1stmix/bm1stmix.img`
3. Start the title and pick the `.img` with `Mount Disk` in the OSD

### Titles with a locked disk (4th MIX to THE FINAL)

The hard disk of 4th MIX and later titles is locked with an ATA user password. At boot the game sends the password to the disk with SECURITY UNLOCK (0xF2), and the disk can be read only if it matches. The core compares the two, as a real drive does.

**Neither the core nor this repository contains any password.** The core takes the password only from the MRA, whether you mount a CHD or a raw image, so you have to add the password of your own disk to the title's MRA yourself:

```xml
    <rom index="2">
        <part>04</part>
    </rom>
    <rom index="3">
        <part>XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX XX</part>
    </rom>
```

- Put `<rom index="3">` right after `<rom index="2">`, which is already in the MRA
- `XX` is the password as 32 bytes in hex: words 1 to 16 of the SECURITY UNLOCK block, in the order the game sends them, high byte of each word first
- Without it, or with a wrong one, the disk stays locked and the game stops with E740

#### Example

Suppose the password were the 32-character string `Happy 28th birthday, beatmania!!` (a made-up example; no disk opens with it).

1. **Turn each character into hex.** One character is one byte (ASCII). `␣` is a space.

   | Character | H | a | p | p | y | ␣ | 2 | 8 | t | h | ␣ | b | i | r | t | h |
   |---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
   | Hex | `48` | `61` | `70` | `70` | `79` | `20` | `32` | `38` | `74` | `68` | `20` | `62` | `69` | `72` | `74` | `68` |

   | Character | d | a | y | , | ␣ | b | e | a | t | m | a | n | i | a | ! | ! |
   |---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
   | Hex | `64` | `61` | `79` | `2C` | `20` | `62` | `65` | `61` | `74` | `6D` | `61` | `6E` | `69` | `61` | `21` | `21` |

2. **Make it 32 bytes.** This example is exactly 32 bytes, so it is used as it is.

3. **Taken two bytes at a time, these are the 16 words the game sends.** The first byte of each pair is the high byte, the second the low byte.

   ```
   word 1  word 2  word 3  word 4  word 5  word 6  word 7  word 8
   4861    7070    7920    3238    7468    2062    6972    7468

   word 9  word 10 word 11 word 12 word 13 word 14 word 15 word 16
   6461    792C    2062    6561    746D    616E    6961    2121
   ```

4. **Write the 32 bytes into the MRA in this order.**

   ```xml
       <rom index="2">
           <part>04</part>
       </rom>
       <rom index="3">
           <part>48 61 70 70 79 20 32 38 74 68 20 62 69 72 74 68 64 61 79 2C 20 62 65 61 74 6D 61 6E 69 61 21 21</part>
       </rom>
   ```

- Write exactly 32 bytes. With more or fewer, the password is ignored and the disk stays locked
- `<rom index="2">` with `04` is already in the MRA; leave it as it is
- A real password need not be readable text. Whatever the value, the rule is the same: words 1 to 16, high byte first

#### If your value is a 34-byte array

Suppose the same example is written as a 34-byte array like this:

```c
{
    0x00, 0x00,
    0x61, 0x48, 0x70, 0x70, 0x20, 0x79, 0x38, 0x32,
    0x68, 0x74, 0x62, 0x20, 0x72, 0x69, 0x68, 0x74,
    0x61, 0x64, 0x2c, 0x79, 0x62, 0x20, 0x61, 0x65,
    0x6d, 0x74, 0x6e, 0x61, 0x61, 0x69, 0x21, 0x21
};
```

This form differs from the MRA in two ways, so fix it before writing it:

1. **Drop the first two bytes (`0x00, 0x00`).** They are word 0, not part of the password
2. **Swap the remaining 32 bytes two at a time.** In this form the low byte of each word comes first. Swap each pair: `0x61, 0x48` becomes `48 61`, `0x20, 0x79` becomes `79 20`, and so on
3. **Write the swapped 32 bytes into the MRA as they are.** The result is the same as above: `48 61 70 70 79 20 32 38 …`

Written without swapping, as `61 48 70 70 …`, the password does not match.

Do not post passwords in issues or pull requests; they will be removed. If the rights holder asks, support for the locked titles will be withdrawn.

### Playing

1. Pick the `beatmania` MRA from the MiSTer menu
2. Choose the disk image with `Mount Disk` in the OSD
3. The game boots once loading finishes

If the ROM and the disk do not belong together, the core checks at boot and says so on screen.

### Judgement window

Some charts allow a GREAT only three frames wide. `Judgement window` in the OSD is **Off by default**:

| Setting | What changes |
|---|---|
| `Off` | nothing |
| `Listed` | the charts listed in the MRA's `<rom index="5">` use the standard windows below |
| `Wide All` | every chart: a window narrower than the standard is widened to it, and one already wider is kept. `GREAT extra`, shown only with `Wide All`, widens GREAT by a further 0 to 3 frames each side |

The standard windows, in frames relative to the note:

| Judgement | Early | Late |
|---|---|---|
| GREAT | -2 | +4 |
| GOOD | -10 | +12 |
| BAD | -16 | +18 |

- The setting takes effect from the next song, because the game reads a chart's windows once when the song starts
- It changes the difficulty, so scores are not comparable with the original
- The game ROM and the disk image are not modified. The core changes only the values the CPU reads from work RAM

#### Songs that Listed changes

Anyone who has played beatmania will know charts where a hit that feels dead on still comes out GOOD or BAD.

The notes in these charts are not out of time; the judgement is simply very strict. Their GREAT window is only 3 frames (about 52 ms), less than half the standard 7 frames (about 121 ms), so a hit only slightly early or late drops to GOOD and feels out of time.

`Listed` changes only these strictest charts, setting their GREAT, GOOD and BAD windows to the standard.

| Title | Songs |
|---|---|
| beatmania | 2 gorgeous 4 U, LOVE SO GROOVY, e-motion (names inferred) |
| 2nd MIX | 2 gorgeous 4 U, LOVE SO GROOVY, e-motion, LOVE SO GROOVY (Nite's After Luv mix), Deep Clear Eyes, Acid Bomb, Do you love me? |
| 3rd MIX | LOVE SO GROOVY, Deep Clear Eyes, Do you love me?, area code, 20,November, and 6 charts not yet matched to a song |
| Complete MIX | Acid Bomb, 20,November, 2 gorgeous 4 U, LOVE SO GROOVY, e-motion, LOVE SO GROOVY (Nite's After Luv mix), Deep Clear Eyes, Do you love me?, area code, Luv to me, and 5 charts not yet matched to a song |
| Complete MIX 2 | Do you love me?, Deep Clear Eyes, LOVE SO GROOVY, and 9 charts not yet matched to a song |
| CORE REMIX | LOVE SO GROOVY, 2 gorgeous 4U, greed eater, and 10 charts not yet matched to a song |
| THE FINAL | Do you love me?, LOVE SO GROOVY, Deep Clear Eyes, e-motion, 20,November, Acid Bomb, 2 gorgeous 4U, greed eater, area code, and 2 charts not yet matched to a song |
| 4th to 7th MIX, Club MIX | none |

A song may have more than one chart in the list. `greed eater` may in fact be another chart of `2 gorgeous 4U`.

#### Wide All

`Wide All` widens the windows of **every song**. A window narrower than the standard is widened to it, and one already wider is kept. Choosing it brings up `GREAT extra`, which widens GREAT by a further `+0` to `+3` frames each side.

**This is a dangerous option. It will ruin you. Use it only if you want the game to spoil you.**

### Controls

| Function | Default |
|---|---|
| Keys 1-5 | buttons 1-5 |
| Turntable | left/right (an analog axis if there is one, otherwise the d-pad) |
| Start | Start |
| Select (effect) | Select |
| Coin | Coin |

For a PlayStation beatmania controller through a USB adapter, see [docs/mister_input.md](docs/mister_input.md).

Coin and test come only from the 1P pad. Which pad is 1P and which is 2P is chosen with `Pad1` and `Pad2` in the OSD.

#### Two or more controllers of the same model

MiSTer stores button mappings per USB VID:PID (the number of the model). With two controllers of the same VID:PID, 1P and 2P share one mapping, and remapping one changes the other. Home-made controllers on boards such as the Arduino often end up with the same VID:PID.

- For a home-made controller, the sure way is to give the second and later ones another VID:PID. On an Arduino Leonardo (or Pro Micro), set `leonardo.build.pid` in the Arduino IDE's `boards.txt` to another value while uploading, then set it back. Avoid numbers used by real products
- MiSTer itself has a setting that tells controllers of the same model apart by USB port (`controller_unique_mapping` in `MiSTer.ini`)
- A controller with a new VID:PID is a new device to MiSTer; map it again from `Define joystick buttons`

The turntable settings in the OSD:

| Item | Meaning |
|---|---|
| `Turntable speed` | how many song list entries a steady turn moves per second; 2 to 12, default 4 |
| `Turntable accel` | speeds a long turn up further |
| `Turntable invert` | reverses the direction |
| `Turntable first step` | the size of the first step of a turn. With the default `8 units`, even a small turn moves one entry |

### CPU and boot

| Item | Meaning |
|---|---|
| `Fast boot` | gets through the power-on self test sooner. The memory test, which takes most of the boot (about a minute on 4th MIX), reports a pass at once, and the CPU runs faster until the game first reads the disk. The ROM is not modified, so its checksum still passes. Default `Off` |
| `CPU speed` | the CPU clock. The default `16MHz` is the board's own 68EC020 clock; `8MHz` and `4MHz` slow the game down |
| `Bus cycle` | how many clocks the CPU spends on each memory access. The default `4clk` matches the real board (a 68020 bus cycle of three clocks plus one wait state). With `3clk` the game runs slightly fast, and on 2nd MIX the last vocal phrase of the title tune is cut off; `5clk` and `6clk` are slower; `Off` takes no extra clocks at all |

Leave `CPU speed` and `Bus cycle` at their defaults to play; the other values change the game's timing.

## Building it

You need Quartus Prime Lite 17.1.

```sh
git clone --recurse-submodules https://github.com/dj6502/DJMain-MiSTer.git
cd DJMain-MiSTer
./cpu/apply.sh                 # import TG68K.C and apply this core's patch
quartus_sh --flow compile DJMain
```

After `./cpu/apply.sh`, opening `DJMain.qpf` in the Quartus GUI and compiling does the same. The result is `output_files/DJMain.rbf`.

- If you cloned without the submodules, run `git submodule update --init --recursive` first
- The CPU core, TG68K.C, is a submodule (`third_party/TG68K.C`). `cpu/apply.sh` copies it into `cpu/` and applies `cpu/djmain.patch`. It needs `sh` and `patch` (on Windows, use WSL or Git Bash)
- The date in `core_id.vh` appears at the bottom of the OSD; change it to tell your own builds apart

### MiSTer_chd

`releases/MiSTer_chd` is [Main_MiSTer](https://github.com/MiSTer-devel/Main_MiSTer) at commit `089b77faa044919d82669e3d4d84fb5d25480832` with `main/djmain-chd.patch` applied. To build it, use the ARM toolchain that Main_MiSTer asks for, in the folder that contains `DJMain-MiSTer`:

```sh
git clone https://github.com/MiSTer-devel/Main_MiSTer.git
cd Main_MiSTer
git checkout 089b77faa044
git apply ../DJMain-MiSTer/main/djmain-chd.patch
make                           # the result is bin/MiSTer
```

### Larger ROMs

The core takes larger ROMs than the board carries. The titles listed above do not use them; they are there for your own MRAs. The first part of each ROM is where it always was, so existing MRAs work unchanged.

| ROM | On the board | Up to | Place in `index="0"` |
|---|---|---|---|
| Program | 1MB | 4MB | 0x000000, and from 1MB on at 0x500000 (CPU 0x100000-0x3FFFFF) |
| Sprites | 2MB | 4MB | 0x100000 |
| Tiles | 2MB | 8MB | 0x800000 (tile attribute bits 8-9 are code bits 16-17) |

## Known problems

- **Very rarely, the game freezes just after a song is picked.** That is the only moment the game reads the disk, so the IDE or the SDRAM arbitration is the suspect. It has not been reproduced
- **Once, the first beatmania stopped with `E730 HDD ERROR` before the song select.** It did not happen again in 11 more starts, and the cause is not known

## Licence

Copyright (C) 2026 DJ 6502

GPL-3.0-or-later. The full text is in [LICENSE](LICENSE).

The parts included here are licensed as follows:

| Part | Where | Licence |
|---|---|---|
| TG68K.C (Tobias Gubener) | `third_party/TG68K.C` (a git submodule); this core's changes are `cpu/djmain.patch` | LGPL-3.0-or-later |
| SDRAM controller (Sorgelig's `sdram.sv`, ported to VHDL) | `rtl/sdram.vhd` | GPL-3.0 |
| MiSTer's Main program (Main_MiSTer) | `releases/MiSTer_chd`; this core's changes are `main/djmain-chd.patch` | GPL-3.0 |
| The MiSTer framework (Template_MiSTer) | `sys/` (a git submodule) | GPL-2.0-or-later |
| The MAME 0.289 sources read as the specification (smf, Olivier Galibert, David Haywood) | [LICENSE-MAME](LICENSE-MAME) | BSD-3-Clause |

beatmania and pop'n music are trademarks of Konami Digital Entertainment. This project is not affiliated with Konami.

## Acknowledgements

- **The MAME developers.** This core was built by reading `djmain.cpp`, `k054539.cpp`, `k054156_k054157_k056832.cpp` and `k055555.cpp` from MAME 0.289 as the specification and measuring the behaviour they describe. Those files are BSD-3-Clause; the notice is in [LICENSE-MAME](LICENSE-MAME).
- **Tobias Gubener**, for TG68K.C, the 68000-family CPU core that stands in for the MC68EC020
- **Sorgelig and MiSTer-devel**, for the MiSTer framework and the SDRAM controller
- **beatmania, and the Konami staff who made it.**
