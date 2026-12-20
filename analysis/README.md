# Photo analysis scripts

One-off scripts used to fit the OPTODISC R016 calibrations from the photos in `../photos/` (see
`../calibrations/README.md` and `../notes/BURN_NOTES.md`). Measured values are embedded in the fit scripts.
Swift ones run with `swift FILE.swift ARGS`; Python ones are standard library only.

| Script | Purpose |
|---|---|
| `rim.swift`, `hole.swift` | Edge points on the disc rim / hub clear-zone for conic fits |
| `homog.py` | Rim + hub conics → disc centre and metric rectification (homography) of an oblique photo |
| `unwrap.swift`, `unwraph.swift` | Polar unwrap of a photo (affine / through the homography) |
| `trace.swift`, `edge.swift`, `profile.swift` | Patch edge tracing and radial profiles in the unwrapped image |
| `bands.py`, `fit.py` | Gauge-disc hatch period per band → twist profile → (r0, pitch) hypotheses A/B |
| `refit2.py`, `refit3.py` | Refits of r0/r1 from traced edge residuals (fit2, fit4) |
| `crop.swift` | Crop helper |
