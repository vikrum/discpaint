# discpaint

Turn a drawing into a DVD-R disc image whose recorded track forms diffraction gratings in the shape of the
drawing. Under a point light the burned disc shows your picture in rainbow colours.

These tools only **write `.iso` files**; they never touch a drive's write path. Put the ISO on a blank 4.7 GB DVD-R
with any disc-burning app (we use Finder → Burn Disk Image).

## How it works

A DVD-R records data as marks along one spiral track, 0.74 µm from turn to turn. The drive turns every user byte into
16 channel bits (EFMPlus) and records them as marks and spaces. Repeat the same byte (a "carrier", such as `44` or
`0B72`) and the marks repeat with a fixed period. That makes a grating along the track, and different carriers make
gratings with different periods, brightness and colour. Paint a region with one carrier and a neighbouring region
with another (or with the dark filler `AA`), and the picture shows up.

To make this work, discpaint has to know where each byte lands on the disc:

1. **Format layout (ECMA-267).** Each 2048-byte sector is laid out as 12 rows of 172 bytes, plus header, parity
   columns and parity rows that we can't control. Each row is recorded as two sync frames. `DiscKit` maps every user
   byte to its channel-bit position along the track. About 87% of the recorded bytes are ours; the parity bytes in
   between act as noise.
2. **Scrambler.** The drive XORs every sector with a fixed keystream before recording. discpaint XORs the same
   keystream in first, so the bytes that end up on the disc are the carriers we chose.
3. **Spiral geometry.** Position along the track → (radius, angle) needs the spiral's real start radius and pitch.
   Nominal values are wrong by about 0.2%, enough to twist straight edges into spirals. So we measured our disc stock
   from photos of chart discs; see [Calibrations](#calibrations).

The image is sampled at each byte's (radius, angle). Each pixel's colour picks a carrier from a palette, and the
result is written as a raw 2,295,104-sector image.

## Quick start

macOS 14+, Swift 5.10+ (Xcode or the Command Line Tools):

```bash
swift build -c release
B=.build/release

$B/discpaint template --out my-template.png --palette palettes/example-palette.txt --swatches discs/squares-10mm-cal4-key.csv
# Paint on my-template.png with hard edges, using only the palette colours. Save as art.png.
$B/discpaint iso --image art.png --out art.iso --palette palettes/example-palette.txt --swatches discs/squares-10mm-cal4-key.csv
$B/discreadback --image art.iso --out art-verify     # optional: art-verify/physical.png should look like art.png
```

Then burn `art.iso` with your disc-burning app.

## Tools

### `discpaint template`
Draws a blank template PNG to paint on:

- The writable ring, the data zone from r0 to r1 for the chosen calibration, in black.
- Magenta guide rings every 5 mm and spokes every 30°, with a double line at 0°.
- Grey margins, and the palette colours as chips in the top-left corner so you can pick them with an eyedropper.

Options: `--out`, `--size` (px, default 2400), `--palette`, `--swatches`, `--media`.

`--style box` draws a plain template instead: only the data zone's bounding box (a black 2·r1 square, 115.84 mm on
`optodisc-r016`, with a magenta outline) on the grey margin, with no guides, chips or text. Scale your art to fill the box,
then run `discpaint print` on it (`templates/box-template.png`).

### `discpaint iso`
Turns a PNG into an ISO and writes three outputs:

- `ART.iso`, the disc image.
- `ART-preview.png`, showing exactly what each pixel will burn as.
- `ART.json`, a record of the inputs: image hash, palette and its usage, calibration, command line.

It prints how much of the data zone each palette colour covers. It warns about off-palette pixels and lists the most
common ones. Options: `--image`, `--out`, `--palette`, `--swatches`, `--filler` (default `AA`), `--media` or
`--r0/--r1`, `--extent-mm` (default 124).

### `discpaint print`
Turns a finished print (a PNG in the template frame, e.g. art dropped into `templates/box-template.png`) into an ISO:

1. **Find the edges.** Background is the border's colour (template grey, paper white), near-black, template magenta
   and transparency. The largest blob of everything else gives a first centre. Every other piece whose centroid lies
   within r1 + 1 mm of it counts as art too, so a hatched ring on black isn't lost. Their bounding box is the art.
2. **Slice** (`--slice auto|off`): everything that isn't art (template ring, guides, labels, margins) becomes
   transparent.
3. **Centre** (`--center auto|off`): move the art by whole pixels so its bounding box is centred on the disc.
4. **Snap** (`--snap inks|nearest`). By default the print's own dominant colours ("inks") are found first.
   Anti-aliased pixels between two inks go to the nearer one, so a thin pink line on cyan stays pink. Each ink then takes
   the nearest palette colour. If two or more inks land on the same colour, the closest one keeps it and the others each
   take a random palette colour no ink uses yet (never the dark filler; inks that fall to filler stay there). When the
   unused colours run out, the rest share and a note says so. The pick is seeded from the image's SHA-256, so a rerun
   gives the same ISO. `--seed N` picks again, and the seed is recorded as `ink_seed` in the `.json`. `nearest` snaps
   every pixel straight to the palette, as `iso` does.
5. **Despeckle** (`--despeckle N`, default 1 pass): a 3×3 majority filter removes isolated noise pixels.
6. **Punch and trim**: the hub (r < r0) and everything past r1 burn as filler.

It writes `PRINT-crimped.png` (palette colours only, transparent outside the data zone), `PRINT.iso` and `PRINT.json`.
It prints the art box, the shift, the inks and where each went, and the palette shares. Running `discpaint iso` on the
crimped PNG reproduces the ISO byte for byte.

```bash
$B/discpaint print --image user-created/print-two.png --palette palettes/palette-1.txt --swatches discs/squares-5mm-key.csv
```

### `discchart`
Writes calibration and reference chart discs, each with an ISO, `-key.png` (a numbered map), `-key.csv`
(patch → bytes and position) and a `.json` record. Layouts:

- `squares`: 64 patches of 10 mm, one carrier each, between spokes at 0/90/180/270°. Use `--zero-mark double` so the
  0° spoke is a double line you can find in photos.
- `rings`: about 26 concentric 1 mm bands. They show colour per carrier even when the geometry is wrong.
- `gauge`: one byte on 0–180° and another on 180–360°, with marker rings every 5 mm. It measures geometry error;
  `--alt-r0/--alt-r1` runs a sign test.

`--patch-mm` sets the square size (5 mm fits 5 rings, 186 patches). `--sweep fill` keeps the evenly spaced sweep
bytes and adds the single bytes it skips, as many as fit, in ascending order (notes `byte sweep` / `byte fill` in the
key CSV). The key PNG grows for patches under 10 mm (4800 px at 5 mm) so the labels stay legible; `--key-size` overrides.

Run `discchart` with no options for the full option list.

### `discreadback`
Decodes an ISO (`--image`) or a burned disc (`--device /dev/rdiskN`, read only) back into `physical.png`, in the same
frame as the template. Grey means carrier vs filler; blue means file-system sectors. It also writes
`read-timing.csv` (slow or unreadable areas show weak writing) and `summary.txt`.

### `discpaint media` / `discchart media`
List the calibrated disc stocks.

## The image frame

Every PNG in this project (template, chart keys, previews, readback) uses one frame:

- Square image, with the disc centre in the middle.
- The full width is 124 mm, so 2400 px gives 19.4 px/mm. Any square size works; bigger means finer edges.
- Viewed from the shiny data side, 0° points right and angles go counter-clockwise.

Because they share the frame, a chart key overlays the template at 100% and shows where each test swatch sat.

## Palettes

One line per colour: `#RRGGBB  BYTES  [note]`. BYTES is hex (`44`, `0B72`, `5A0D6835A0D683`), or `@N` for the
bytes of swatch N in the chart key passed with `--swatches`. Each pixel snaps to the nearest palette colour.

- Black is the dark filler (`AA`) unless the palette maps `#000000` itself.
- `#FF00FF` (template guides), `#2E2E2E` (template margins) and transparent pixels also burn as filler. You can leave
  the guides in when you export.
- Anything outside the data zone is never written.

The intended loop: burn a chart disc, photograph it, see which swatches look good, and map your palette colours to
those swatch numbers. `palettes/example-palette.txt` is a starting point.

`palettes/palette-N.txt` is a numbered series of palettes on `discs/squares-5mm-key.csv`. Each has its template in
`templates/palette-N-template.png`.

| Palette | Colours | Swatches (squares-5mm) |
|---|---|---|
| `palette-1` | 8 | 22, 24, 55, 56, 91, 92, 135, 185 (bytes 0C 0E 3F 41 75 76 B6 FF); stand-in RGB until the disc is photographed |

## Calibrations

`calibrations/media.json` holds every geometry we've measured, per disc stock, with its history. Each entry gives
r0/r1, the date, the method, the photos and the disc it came from.

| Stock | Calibrations (oldest → newest) | Current |
|---|---|---|
| `dvd-r-nominal` | `nominal` (ECMA-267, 24.0 / 58.0 mm) | `nominal` |
| `optodisc-r016` (default) | `gauge-a`, `fit1`, `fit2`, `fit4` | `fit4`: r0 23.917354, r1 57.917566 mm |

Choose one with `--media optodisc-r016` (current), `--media optodisc-r016@fit2` (a specific one), or `--r0/--r1`
(to try values; recorded as `custom`). Entries are never edited or deleted, because each ISO's `.json` names the
calibration it used. To add one, append it and move `current`. `calibrations/README.md` explains how to calibrate a
new stock: gauge disc → sign test → squares disc → photo fit.

## Chart discs, photos and analysis

- `discs/`: every chart disc burned so far (7, from the first nominal squares to cal4). Each has its key PNG/CSV, a
  table of calibration, photos and result, the exact regeneration command, and SHA-256 hashes
  (`discs/README.md`, `discs/sha256.txt`). The ISOs themselves aren't kept because they regenerate byte-for-byte.
- `photos/`: the photos the calibrations were fitted from.
- `analysis/`: the scripts that fitted them. They rectify oblique photos from the rim and hub ellipses, unwrap to
  polar coordinates, trace edges and refit r0/r1 (`analysis/README.md`).
- `notes/BURN_NOTES.md`: the lab notebook covering drive power problems, the geometry investigation and each fit.
  It dates from when this lived in the HoloDisc repo.

## Drive diagnostics (`drive-probe/`)

Read-only helpers for the USB DVD writer: `probe` (drive, media and capability info via read-only MMC commands),
`usbpower` (USB power descriptors), and `portwatch.sh` / `usbwatch.sh` (log USB-C plug and device attach/detach, useful
when the drive drops off the bus). Build with `drive-probe/build.sh`. Nothing here writes to or calibrates a disc.

## Verification

- `discchart` regenerates all 7 burned chart ISOs byte-for-byte (`discs/sha256.txt`).
- `discpaint iso` output was byte-identical to the original single-file discpaint. Rasterizing cal3's chart layout
  and feeding it through discpaint reproduces cal3 except at patch edges: 0.13% of bytes at 8000 px and 0.24% at
  4000 px, so the only difference is pixel quantization.
- `discreadback` of painted test art matched the input on every sampled data-zone pixel.

After changing anything in `Sources/DiscKit`, regenerate the chart ISOs with the commands in `discs/README.md` and
check the hashes.

## Layout

```
Package.swift
Sources/DiscKit/       shared core: ECMA-267 constants, scrambler, byte placement, spiral, calibration registry, PNG/ISO helpers
Sources/discpaint/     template + PNG → ISO
Sources/discchart/     chart discs
Sources/discreadback/  ISO / disc → picture
calibrations/          media.json + how to measure a new stock
discs/                 burned chart discs: keys, results, regeneration commands, hashes
photos/                calibration photos
analysis/              photo-analysis and fitting scripts
palettes/              palette files
templates/             default template.png
drive-probe/           read-only drive and USB diagnostics
notes/                 lab notebook
```

## Scope and limits

- Single-layer 4.7 GB DVD-R only. Images are 2,295,104 sectors, the size the chart discs used. Blu-ray would need its
  own layout and scrambler in `DiscKit`.
- Calibrated stock: OPTODISC R016 only. Other brands, and maybe other batches, need their own calibration.
- macOS only (CoreGraphics / ImageIO).

## Origin and license

Apache-2.0. Most of the disc math, the chart's carrier bytes and the vendored SCSI layer come from
[HoloDisc](https://github.com/blosmo/holodisc); see `NOTICE`.
