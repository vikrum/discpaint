# Chart discs burned so far

All are OPTODISC R016 DVD-R, burned with Finder "Burn Disk Image" at 4x on the USB writer. The ISOs aren't kept
(4.4 GB each): the commands below regenerate them byte-for-byte, and `sha256.txt` has their hashes. Each disc's
`-key.png` / `-key.csv` here is the map that went with it (patch number → bytes and position).

| Disc | Date | Calibration | Photos | Result |
|---|---|---|---|---|
| squares-10mm | 2026-12-15 | dvd-r-nominal@nominal | IMG_8978, IMG_8985 (ruler) | Rings at the right radii; squares smeared into concentric striations: geometry off |
| gauge-split | 2026-12-15 | dvd-r-nominal@nominal | IMG_8986 | Split turned into fine hatching; band spacing → twist fit (hypotheses A/B) |
| gauge-signtest | 2026-12-16 | A = optodisc-r016@gauge-a, B bands r0 24.0821 / r1 58.0801 | IMG_8988, IMG_8990, IMG_8991 | A smooth, B hatched → A is right → fit1 |
| squares-10mm-cal | 2026-12-16 | optodisc-r016@fit1 | IMG_9003 | Squares visible but swirled; mostly an r0 error → fit2 |
| squares-10mm-cal2 | 2026-12-16 | optodisc-r016@fit2 | IMG_9010 (steep, ruler) | Inner ring nearly square, outer leaning; small residual → fit4 |
| squares-10mm-cal3 | 2026-12-16 | optodisc-r016@fit4 | — | Not photographed yet |
| squares-10mm-cal4 | 2026-12-17 | optodisc-r016@fit4, `--zero-mark double` | — | Same as cal3 with a double-line 0° mark, to match photos to swatches |
| squares-5mm | 2026-12-18 | optodisc-r016@fit4, `--zero-mark double --patch-mm 5 --sweep fill` | — | Not burned yet. 5 rings, 186 × 5 mm patches: the 16 base patterns, cal4's 48 sweep bytes and 122 fill bytes, 179 single bytes in all (key PNG 4800 px) |

`photos/IMG_8961.JPG` (2026-12-12) predates the chart discs and isn't referenced in the notes.

## Regenerate (and re-verify after changing DiscKit)

```bash
C=.build/release/discchart
$C --out squares-10mm.iso      --media dvd-r-nominal
$C --out gauge-split.iso       --media dvd-r-nominal --layout gauge
$C --out gauge-signtest.iso    --media optodisc-r016@gauge-a --layout gauge --alt-r0 24.0821 --alt-r1 58.0801
$C --out squares-10mm-cal.iso  --media optodisc-r016@fit1
$C --out squares-10mm-cal2.iso --media optodisc-r016@fit2
$C --out squares-10mm-cal3.iso --media optodisc-r016@fit4
$C --out squares-10mm-cal4.iso --media optodisc-r016@fit4 --zero-mark double
$C --out squares-5mm.iso       --media optodisc-r016@fit4 --zero-mark double --patch-mm 5 --sweep fill
shasum -a 256 -c discs/sha256.txt     # run where the ISOs were written
```

Regenerating also rewrites `-key.png`/`-key.csv` next to the ISO. The CSVs match the ones here; the PNG footers now
name the calibration.
