# CYBERMEM

**English** | [日本語](README.ja.md)

Version 1.1.0 — download the disk image from [Releases](https://github.com/MisoRamenMan/msx-cybermem/releases).

A visual memory checker for MSX2 and later. Instead of making you add up mapper segments or banks in your head, it shows how much memory you have as plain kilobytes, for example 64KB for the internal RAM and 512KB for a mapper cartridge, and it runs a MEMTEST-style pattern test on all of it.
The futuristic HUD screen runs in SCREEN 7 (512×212), and two more skins with Japanese kanji labels can be selected with the S key. Verified on a real Sony HB-F1XV (MSX2+).

![CYBERMEM v1.0 on a real HB-F1XV with a 512KB mapper cartridge](docs/screenshot.png)

## Requirements

- MSX2, MSX2+ or MSX turbo R with **128KB VRAM** (SCREEN 7 is required)
- A disk drive or another disk environment (for example ESERAMair or Nextor)

| Configuration | Status |
|---|---|
| Sony HB-F1XV (MSX2+), internal 64KB | Verified on a real machine |
| HB-F1XV + 512KB memory mapper cartridge (576KB in total) | Verified on a real machine |
| HB-F1XV + Konami SCC cartridge (counted as ROM) | Verified on a real machine |
| Other MSX2 / MSX2+ / turbo R | Should work, but not verified |

## Screen

- **Center:** total RAM in KB as big 7-segment digits, with the VRAM size below.
- **Outer ring:** RAM, one block per **16KB**. Pink is the internal RAM (MAIN), purple is RAM in a cartridge slot (CART).
- **Inner ring:** VRAM (128KB = 8 blocks).
- **SLOTS:** each RAM slot with its size, for example `CART 2-3 512KB` and `MAIN 3-0 64KB`.
- **MEMORY MAP:** what is in each slot × page (P0–P3): `BIO` (BIOS), `BAS` (BASIC), `SUB` (SUB-ROM), `DSK` (disk ROM), `FM` (FM-BIOS), `ROM`, `RAM`, `MAP` (memory mapper) and `---` (empty). Empty subslots are not shown.
- **Themes:** three color themes (purple / cyan / amber).

## Skins

Press **S** to switch between three skins: the HUD ring, **接続端末** ("connection terminal") and **琥珀** ("amber"). Each skin has its own three color themes (C key).

- **接続端末:** red/orange slanted plates, one per 16KB, wired up in columns. The first plate of each slot shows the slot (for example `S23`); the others show the mapper segment, page (`P0`–`P3`) or VRAM block (`V0`–`V7`). On the left: total KB, a phase bar (待機 standby / 接続 connect / 検査 test / 照合 verify / 完了 done) and a hazard-striped progress box.
- **琥珀:** one row per slot (増設 = cartridge, 主記憶 = internal, 映像 = VRAM) with numbered amber tabs joined by circuit lines, plus RAM and VRAM gauges.
- In both skins every block goes dark at the start of each pass and lights up again as it is tested. The result is shown in large kanji: **異常なし** (no errors) or **異常検知** (error detected).
- The kanji are read from the machine's **Kanji ROM** (JIS level 1). Without a Kanji ROM the S key does nothing and the HUD is used.

## Keys

| Key | Action |
|---|---|
| SPACE | Run the test (run it again after it has finished) |
| C | Change the color theme |
| S | Change the skin (needs a Kanji ROM) |
| ESC | Exit to BASIC (during a test, ESC or STOP aborts it) |

## The test

- Three passes: `55/AA`, `00/FF` and an address pattern (a different value at every position).
- While testing, a block turns **yellow**; it then turns **green** (OK) or **red** (error).
- At the end it shows 100%, then flashes **PASS** (or **FAIL**) for a few seconds before the result screen.
- The first error is shown in the bottom bar, for example `ERR SLOT 2-3 SEG 12 +0A3F  W:55 R:5D  (3 ERRORS)` (where, what was written, what was read back, and the total number of errors).

The test is deliberately unhurried, which suits the HUD look. A large mapper takes a while.

## Is it safe for my memory?

- **RAM is not destroyed.** Each 256-byte chunk is saved, tested and written back immediately, so a DOS RAM disk or a BASIC program survives the test. Only the parts of RAM that CYBERMEM itself uses (its program and work area) are skipped.
- **Other slots:** to find out whether a slot has RAM, it writes to a single byte in page 3 (C010h), checks it and puts the original value back at once. It never writes to the bank-switching areas of ROM cartridges (pages 1 and 2), so mega-ROM and SCC cartridges are safe.
- **VRAM** is overwritten during the test. BASIC redraws the screen when you exit, so this does not matter.
- Slots and mapper registers are restored when you exit.
- If you switch off or reset the machine during a test, the 256 bytes being tested at that moment cannot be restored. ESC aborts between blocks, so it is safe.

Note: only memory mappers (switched with I/O ports FC–FF) are counted. MegaRAM-type cartridges, which switch banks by writing into the cartridge area, are shown as ROM or empty.

## Usage

- Boot from `cybermem.dsk` (720KB) and it starts automatically.
- To use the files directly, copy `CYBERMEM.BIN` and `CYBERMEM.BAS` to a disk and run this in BASIC:

```
RUN"CYBERMEM.BAS"
```

If you write your own loader, use `CLEAR 200,&H87FF:BLOAD"CYBERMEM.BIN",R`. Since v1.1.0 the program loads at 8800h (before: 9000h with `CLEAR 200,&H8FFF`), and part of it is placed at C400h–CC5Fh in page 3.

## Build

On Windows:

```powershell
.\build.ps1 -Test
```

This creates `build\CYBERMEM.BIN` and `build\cybermem.dsk`. With `-Test`, it also runs the program in a Z80 emulator on two machine configurations (a 512KB mapper with a deliberately broken RAM bit, and a plain 64KB machine with a broken VRAM bit) and writes the screens to `build\preview-*.png`. It also runs the two skins (with a Kanji ROM made from the Windows MS Gothic font) and checks that the S key does nothing without a Kanji ROM. The build converts the sources to EUC-JP before assembling, so the kanji strings become 2-byte codes.

## License

MIT License ([LICENSE](LICENSE)). The bundled assembler, sjasmplus, is under the BSD 3-Clause license ([THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)).
