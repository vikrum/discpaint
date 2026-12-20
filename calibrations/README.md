# Calibrations

`media.json` holds the spiral geometry of each disc stock we use. Byte placement depends on it to about 1 ppm: with
nominal ECMA-267 values, angles on a real disc drift by about 1 rad/mm and squares turn into concentric stripes.

Geometry is two numbers, the data-zone start and end radii `r0` / `r1` (mm). The track pitch follows from them,
because the length of the data track is fixed by the format.

## Using one

```bash
discpaint media                                 # list stocks and calibrations (* = current)
discpaint iso ... --media optodisc-r016         # that stock's current calibration
discpaint iso ... --media optodisc-r016@fit2    # a specific, older one
discpaint iso ... --r0 23.9174 --r1 57.9176     # try values without adding them (recorded as "custom")
```

The same options work for `discchart` and `discreadback`. Tools find `media.json` by walking up from the current
directory or from the executable; set `DISCPAINT_CALIBRATIONS=/path/media.json` to use another file.

## Rules

- Never edit or delete an existing entry. Burned discs and their `.json` records refer to calibrations by ID.
- Add a new entry at the end of the stock's list, then point `current` at it.
- Record the method, the photos (`photos/`) and the disc they came from, so the fit can be redone.
- A new disc brand, or even a new batch, gets its own stock entry. Start it from `dvd-r-nominal`.

## Measuring a new stock (what we did for OPTODISC R016)

See `notes/BURN_NOTES.md`, sections "Gauge result" through "Disc 4", for the full story.

1. **Gauge disc:** `discchart --layout gauge --media dvd-r-nominal --out gauge.iso`. The disc is one byte on 0–180°
   and another on 180–360°, with marker rings every 5 mm. On a mis-calibrated disc the straight split turns into a
   spiral. Its band spacing against radius gives the twist profile τ(r) ≈ A + B/r², which fixes r0 and the pitch.
   That fit has two mirror solutions.
2. **Sign test:** burn `--layout gauge` with one hypothesis via `--media`/`--r0 --r1` and the other via
   `--alt-r0 --alt-r1` (alternate 5 mm bands). The right one shows a clean split; the wrong one hatches at 2×.
3. **Refine with squares:** `discchart --media NEW --out squares.iso`. Photograph it at an angle with a ruler,
   rectify the perspective (`analysis/homog.py` fits the rim and hub conics), unwrap it to polar coordinates
   (`analysis/unwraph.swift`), trace patch edges (`analysis/trace.swift`), then refit (`analysis/refit3.py`).
   Repeat until the edges stay radial; fit4 changed fit2 by only 0.21 µm in r1.
4. **Check the 0° mark:** use `--zero-mark double` on squares charts so photos can be matched to the key.
