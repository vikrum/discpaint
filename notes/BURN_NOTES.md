# Local notes: building HoloDisc and burning on this Mac + drive

> Carried over from the HoloDisc repo (LOCAL_BURN_NOTES.md). Paths like `local-tools/chart`, `holodisc-chart` and
> `holodisc-readback` refer to that repo; here they are `discs/`, `discchart` and `discreadback`.

> Local, untracked working notes from a debugging session on 2026-12-12. **Not checked in.**
> They cover this specific machine, drive and disc. Re-verify before relying on anything here:
> hardware gets replugged, toolchains update, and the repo is re-synced from upstream.

## TL;DR

- **Build:** use full Xcode, not the Command Line Tools (`sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`).
  On Xcode 27.2 / macOS SDK 27.2, the ActivityKit gate had to change (local edit, see [Build](#build)).
- **Burn failures are a power problem, not a software bug.** The drive enclosure (rated 5 V / 1 A, USB 2.0, captive cable)
  physically drops off the USB bus whenever the laser runs at write power: OPC calibration and end-of-write flush.
  The kernel logs `hardware connection lost`. HoloDisc then reports
  `SEND OPC INFORMATION failed … IOReturn 0x00000000 status 4`.
- On the externally powered VIA hub, calibration passes about **50%** of the time. That's not good enough for a ~28 min burn.
  **Don't do a real burn until power is fixed** (BC 1.2 / CDP charging hub ≥1.5 A per data port, a USB Y-cable, or a drive with DC input).
- **Working setup (2026-12-15):** USB Y-cable with the data plug directly in a Mac port and the power plug in a USB wall
  charger. Calibration passed 5/5 and the simulated burn with flush passed. Use this setup for real burns.
- Read-only introspection and simulated (Test Write) burns work fine and leave the disc blank. Use them to validate a new power setup before burning.

---

## System

| Item | Value |
|---|---|
| Mac | Apple M5 Max, `Mac17,6` |
| macOS | 26.6.2 (25G83) |
| Xcode | 27.2 (27B52), Swift 6.4.2, macOS SDK 27.2 |
| Also installed | Command Line Tools at `/Library/Developer/CommandLineTools` (Swift 6.4). This was the active developer dir at first. |
| Repo | `~/src/holodisc`, macOS app in `apps/macos` (SwiftPM). Mirror synced from upstream `cosmo-apps`; syncs overwrite local edits. |

Note: the OS (26.6.2) is older than macOS 27.3, so native ActivityKit Live Activities can't run here regardless of build flags.
The app falls back to its own status-bar burn monitor.

## Build

### 1. SwiftUI macro errors → wrong developer dir

Symptom: `external macro implementation type 'SwiftUIMacros.StateMacro' could not be found … plugin for module 'SwiftUIMacros' not found`,
plus `ld: warning: search path '/Library/Developer/CommandLineTools/Developer/Library/Frameworks' not found`.

Cause: `xcode-select -p` pointed at the Command Line Tools, which lack the SwiftUI macro plugins.
Fix: `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`, or prefix commands with
`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.

### 2. `'ActivityAttributes' is unavailable in macOS` → SDK/compiler gate mismatch

Upstream gates native Live Activity code on `#if canImport(ActivityKit) && compiler(>=6.4.2)`, assuming Swift 6.4.2 implies
the macOS 27.3 SDK. Xcode 27.2 ships Swift 6.4.2 **with SDK 27.2**, where `ActivityAttributes` is marked unavailable on macOS.

**Local edit (uncommitted):** all 11 occurrences, in three files, changed to
`#if canImport(ActivityKit, _version: 313.2.9.101) && compiler(>=6.4.2)`.

- `apps/macos/Sources/HoloDiscLiveActivity/HoloDiscLiveActivityBundle.swift`
- `apps/macos/Sources/HoloDiscLiveActivityModel/BurnLiveActivity.swift`
- `apps/macos/Sources/HoloDiscMac/BurnLiveMonitor.swift`

SDK 27.2's ActivityKit module version is `313.2.9.100` (visible as `-module-can-import-version ActivityKit 313.2.9.100` in the
frontend command line). So the gate means "newer than SDK 27.2". Verified with a test file: `_version: 313.2.9.100` → true,
`313.3` → false. Caveat: a 27.2.x SDK with a higher ActivityKit build would re-trigger the error.

Context: `script/build_and_run.sh` already checks `xcrun --show-sdk-version`, and for SDKs below 27.3 it skips the Xcode project
(`Xcode/project.yml`, deployment target 27.3) and builds with SwiftPM, ad-hoc signed. CI (`.github/workflows/ci.yml`) runs
`swift test` on `macos-15`, where the gate is false, so CI never hit this.

### 3. Local error-message improvement (uncommitted)

`apps/macos/Sources/HoloDiscCore/OpticalBurner.swift`, `BurnSession.describe`: when `ioReturn == 0` and status is a transport-level
`SCSITaskStatus` (1, 3, 4, 5) with no sense data, the message now reads
"drive stopped responding and was reset by macOS (…). Check the drive's cable and power." It previously showed only the bare
`IOReturn 0x… status N`.

(An experimental `HOLODISC_SKIP_OPC` env switch was added and then **removed**. Skipping explicit OPC doesn't help, because the
end-of-write flush drops the drive the same way.)

### Commands

```sh
cd apps/macos
./script/build_and_run.sh              # build (release) + quit old instance + launch
./script/build_and_run.sh --build-only # build only → dist/HoloDisc.app
./script/build_and_run.sh --install    # copy to /Applications
open dist/HoloDisc.app                 # launch existing build
swift test                             # 522 tests / 56 suites (one timing test can flake under load)
```

---

## The drive

| Item | Value |
|---|---|
| Enclosure | "External ODD Device", model **A11-SU3** (Hong Kong Aimila Technology), label: **DC 5V 1A**, captive USB cable, **no power jack** |
| Bridge | Initio, USB VID:PID **13fd:0840**, bcdDevice 0x0114, `bcdUSB` 2.00, enumerates at **480 Mb/s** (USB 2.0) despite "SU3" naming |
| Declared power | Config descriptor claims **self-powered, bMaxPower 2 mA**. That's false (no power input), so the host budgets ~nothing and only each port's physical current limit applies. macOS can't measure actual draw or see a Y-cable's power-only plug. (`run.sh usbpower`) |
| USB 2 vs 3 | **USB 2.0-only device**, despite a blue (USB 3-colored) plug. Directly on a Mac port it attaches to the port's `-hs` side (`Device Speed` = 2, `UsbLinkSpeed` = 480000000); the `-ss` side stays empty. `bcdUSB` = 0x0200 (a USB 3 device on a USB 2 link would still report ≥ 0x0210). So it's guaranteed only 500 mA against its 1 A rating. |
| Drive | **HL-DT-ST DVDRAM GT33N**, firmware **LE01**, slim SATA (GET CONFIGURATION Core feature physical interface = 7, Serial ATAPI) |
| macOS view | `drutil list` → Bus USB, SupportLevel "Unsupported"; System Information → "Generic Drive Support", strategies CD-TAO/SAO/Raw, DVD-DAO |
| BSD node | `/dev/disk8` with media |

### Capabilities (read-only MMC introspection)

- **Profiles:** DVD-RAM, DVD+R DL, DVD+R, DVD+RW, DVD-R DL (Jump/Seq), DVD-RW (Seq/RO), **DVD-R Seq (0x0011, current)**, DVD-ROM, CD-RW, CD-R, CD-ROM. **No BD.**
- **Current features:** 0021 Incremental Streaming Writable (v3, BUF=1); 002F DVD-R/-RW Write (v2, BUF=1, RDL=1, **Test Write=1**, DVD-RW=1);
  0107 Real Time Streaming (v5, SW=1 WSPD=1 MP2A=1 SCS=1 RBCB=1, so WRITE(12)+streaming is supported); 0100 Power Mgmt; 0105 Timeout; 0108 Drive Serial.
- **Mode page 2A:** writes CD-R/RW, DVD-R, DVD-RAM; Test Write; BUF; **buffer 1024 KB**.
- **Write speeds (DVD-R):** 2770 / 5540 / 11080 kB/s = **2× / 4× / 8× only** (GET PERFORMANCE type 3 and page 2A agree). No 6×.
  Current write speed after reset: 2770 (2×).
- **GET PERFORMANCE type 0 (nominal)** → CHECK CONDITION 5/24/00 (invalid field in CDB); unsupported in the form tried.
- **Mode page 05 default after power-on/reset:** write type **1 (TAO)**, track mode 4, data block type 10, multisession 3, BUFE=1,
  packet size 32. These are CD defaults, and TAO isn't a valid DVD-R write type. MODE SELECT to write type 0 (Incremental),
  track mode 5, data block type 8 is accepted, and so is Test Write = 1. These settings are volatile and reset on any USB
  reset or replug.
- **SEND OPC INFORMATION** (`54 01 00…`): supported. It takes 3.5–16.5 s when it completes. Afterwards READ DISC INFORMATION
  reports OPC tables = 1 (back to 0 after a drive reset).

### Media in use

DVD-R, media ID **OPTODISCR016**, book type DVD-R v5, 2,297,888 blocks (4.71 GB), speeds 2×/4×/8×.
**Still blank** at end of session: disc status blank, NWA 0, all blocks free. The OPC/Test Write experiments didn't consume it.

---

## USB topology seen

| Location | Device | Notes |
|---|---|---|
| `0x00100000` | drive, direct root port | first app burn attempts (18:15, 18:18, 18:19), all failed |
| `usb-drd2-port-hs@02100000` | drive, direct root port | OPC test failed after 10.8 s |
| `usb-drd1-port-hs@01100000` | drive, direct root port (2026-12-13) | USB 2 side of the port; the SuperSpeed side `usb-drd1-port-ss@01200000` was empty |
| `0x01100000` | VIA Labs USB2.0 hub **2109:2817** (+ "PD3.0 USB-C Device" 2109:8817 inside) | PD pass-through style hub; external power applied later |
| `0x01120000` | Genesys 05e3:0608 hub (Lenovo mouse) | |
| `0x01130000` | drive via VIA hub (also used by a DasKeyboard at times) | ~50% OPC success once the hub had external power |

The external adapter on a PD pass-through hub likely charges the Mac rather than raising per-port current on the USB-A ports.
That would explain why it only partly helped.

---

## The failure, and how to diagnose it

**In HoloDisc:** burn stops at 0% during "Power calibration (OPC)":
`Failed: SEND OPC INFORMATION failed — IOReturn 0x00000000 status 4` (or the new clearer message).

**What status 4 means:** `SCSITaskStatus` 4 is ambiguous in `IOKit/scsi/SCSITask.h`. It can be `kSCSITaskStatus_CONDITION_MET`
(0x04) or the transport code `kSCSITaskStatus_DeviceNotPresent` (4). Here it's **DeviceNotPresent**. Every command after it fails
with IOReturn `0x10000003`, because the user-client connection died when the device re-enumerated.

**Kernel log signature** (`log show --predicate 'process == "kernel"' …`):

```
AppleUSBIORequest::complete: device N (External@…) endpoint 0x81: status 0xe00002ed (transaction error)
AppleUSB20HubPort@01130000: AppleUSBHostPort::terminateDevice: destroying 0x13fd/0840/0114 (External): hardware connection lost
IOUSBMassStorageDriver: 13FD0840… usb reset ...
… ~1.5–2 s later …
enumerateDeviceComplete … enumerated 0x13fd/0840/0114 (External / N) at 480 Mbps
```

"hardware connection lost" means the device physically left the bus (brownout or bridge crash). It isn't a driver-initiated
timeout reset. A burst of `pipe stalled` (0xe0005000) messages often follows on re-probe.

**IOUSBMassStorageDriver diagnostic dump** (printed on reset; field meanings inferred):
`LCm:<ms>:54040000|LEr:<ms>:54040000` means last command and last error were opcode **0x54** (SEND OPC) with status byte **0x04**.
After the simulated burn, `SyC:<ms>:35040000` meant SYNCHRONIZE CACHE (0x35) failed the same way. `RwC>`/`Ctl>` lines list the
recent command history (`<ms>:<opcode…>:<count>`), which is useful for seeing exactly what HoloDisc sent.
Example app sequence before OPC: `12 46 51 23 52 AC B6 00 54`
(INQUIRY, GET CONFIG, READ DISC INFO, READ FORMAT CAP, READ TRACK INFO, GET PERFORMANCE, SET STREAMING, TUR, SEND OPC).

Useful commands:

```sh
drutil list; drutil status
system_profiler SPDiscBurningDataType
system_profiler SPUSBHostDataType | grep -B14 "USB Vendor ID: 0x13fd"
ioreg -p IOUSB -w0 | grep -E "External|Hub"
log show --last 10m --style compact --predicate 'process == "kernel" AND (eventMessage CONTAINS "connection lost" OR eventMessage CONTAINS "enumerated 0x13fd" OR eventMessage CONTAINS "usb reset")'
```

---

## Experiment log (2026-12-12)

All via the probe tools below, with HoloDisc **quit** (they need exclusive access). OPC uses the disc's power calibration area,
and Test Write records nothing, so the disc stayed blank throughout.

| Setup | Test | Result |
|---|---|---|
| any | read-only probe (INQUIRY, GET CONFIG, MODE SENSE 2A/05, RDI, RTI, GET PERF, RDS, RFC) | always fine |
| VIA hub, unpowered | OPC, drive default state | dropped after 2.67 s |
| VIA hub, unpowered | MODE SELECT incremental + SET STREAMING 4× + OPC | dropped after 3.42 s |
| VIA hub, unpowered | Test Write, incremental, 4×, **no OPC**: 64 MB of WRITE(12) streaming | writes fine (25.5 s, ~2.5 MB/s) |
| ↳ same | SYNCHRONIZE CACHE | **dropped after 0.28 s** |
| direct root port | OPC | dropped after 10.77 s |
| VIA hub, **external power** | OPC | **passed** (16.45 s), OPC tables=1 |
| VIA hub, external power | Test Write 64 MB + SYNCHRONIZE CACHE | **passed** (writes 24.9 s, sync 1.89 s); disc still blank after test mode off |
| VIA hub, external power | **HoloDisc real burn at 2×** | dropped 2.6 s into OPC |
| VIA hub, external power | OPC ×2 | dropped (7.94 s) / passed (10.50 s) |
| VIA hub, external power | SET STREAMING 2× + OPC ×2 | passed (3.52 s) / dropped (0.51 s) |
| VIA hub (external power) on Mac port drd0, drive's **data plug** at hub port `0x00120000`, **Y-cable** added (2026-12-15) | OPC ×5 (`run.sh opc-loop 5`) | **2/5 dropped** (2.41 s, 2.78 s); passed 12.41 / 4.72 / 15.16 s. No better than without the Y-cable. testwrite not run. |
| **Y-cable: data plug direct to Mac port `usb-drd0-port-hs@00100000`, power plug in a USB wall charger** (2026-12-15) | OPC ×5 | **5/5 passed** (14.68 / 4.53 / 4.65 / 4.71 / 4.59 s), no disconnects |
| same | testwrite: 64 MB at 4× + SYNCHRONIZE CACHE | **passed** (25.0 s writes, 1.84 s sync); disc still blank after |
| same | **Real burn from HoloDisc** (DVD-R, Media ID OPTODISCR016) | **Completed.** `drutil status`: closed, 1 session/1 track, 2,295,104 blocks (4.70 GB) used, 0 free. Sectors sampled across the disc via `dd if=/dev/rdisk10` read back non-zero data (works while HoloDisc runs; no sudo needed). Image was not visible under room light, which is expected: view it with one point light (phone flashlight). |
| same | **2nd real burn, set to 6×** (3.44 GB design, project preset dvdR47) | Throughput swung down to 0.3 MB/s (avg ~0.6 MB/s ≈ 0.4×; ETA 2 h 41 m vs the app's "~7 min"). `sample` of HoloDisc: 100% of the burn thread's time spent inside WRITE(12) (`hd_exec_cdb` → `ExecuteTaskSync`), so the drive, not the app, was the bottleneck. CPU 23%. No USB resets logged. 6× isn't one of the drive's speeds (2/4/8×). |

**Conclusion:** failures happen only when the laser runs at write power (OPC, end-of-write flush). Data streaming at read power
(Test Write) is fine. Results don't depend on HoloDisc's command sequence (SET STREAMING makes no difference). A sustained real
burn would almost certainly drop partway through, so the cause is insufficient USB current for a 5 V / 1 A device on a USB 2.0 bridge.

### Before trying a real burn again

1. Use better power: a hub with BC 1.2 / CDP data ports (≥1.5 A), a USB-A female → dual-male Y-cable (works with the captive
   cable), or a replacement drive with DC input. The enclosure's 2-year warranty via the QR code on its label is an option.
2. Quit HoloDisc, then run `opc plain` **at least 3–5 times**. All must pass.
3. Run `testwrite` and check that SYNCHRONIZE CACHE passes and the disc reads back blank.
4. Burn in HoloDisc at **4×** (or 2×) **without unplugging the drive** in between. Unplugging resets mode page 05 to the TAO
   default, and HoloDisc never sets it (see app gaps below).

---

## HoloDisc app gaps found (not yet changed)

- **Speed list is hard-coded** (`BurnSpeed`: 2×/4×/6×/Max in `HoloDiscCore/OpticalBurner.swift`, UI in
  `HoloDiscMac/BurnSheetView.swift`). It offered 6× to a drive that only reports 2/4/8×. SET STREAMING uses Exact=0, so the
  drive rounds. It should build the list from GET PERFORMANCE type-3 descriptors.
- **No MODE SELECT for write parameters.** The MMC opcodes HoloDisc uses have no 0x55. For DVD-R it relies on the drive's
  current page 05, which on this drive defaults to TAO, invalid for DVD-R. It should set write type 0 (Incremental),
  track mode 5, data block type 8 for DVD-R before writing. Incremental was verified accepted here (Test Write).
- **No recovery from a USB re-enumeration.** After status 4 the session handle is dead (`0x10000003`). Retrying OPC after
  reopening the drive could work around marginal power, since OPC succeeds ~50% of the time. Nothing is written before OPC,
  so this is safe. It wouldn't save a burn that drops mid-write.
- **Cosmetic:** the burn sheet shows "405 nm Laser" for DVD-R. DVD uses 650 nm; 405 nm is Blu-ray.
- Burn pipeline order (`BurnSession.burn`): probe → SET STREAMING (skipped only if unsupported) → SEND OPC
  (120 s timeout, skipped only if unsupported) → WRITE(12) streaming (or WRITE(10) without feature 0107) → SYNCHRONIZE CACHE
  → CLOSE TRACK → finalize (DVD-R: close session function 0x02).

## Using HoloDisc (notes)

- Etch a PNG: **Design** mode → sidebar **Import File…** (⌘I) or drag-and-drop. Accepts png/jpg/heic/tiff/webp/pdf/svg
  (`DesignReliefImporter`), which becomes a `design2D` relief layer (default radius 41 mm). Inspector settings: threshold,
  invert, relief height, softness, resolution (96). Downscaled to ≤512 px, so high-contrast line art works best.
  The **Photo** tile is Depth Anything (photo → 3D), not etching. In **Files** mode a PNG becomes a data file in `/Images/`.

---

## Probe tools

Saved in **`local-tools/drive-probe/`** (untracked; `local-tools/` is in `.git/info/exclude`). They link HoloDisc's own SCSI
layer (`apps/macos/Sources/CSCSIBurner`). `run.sh` builds them on first use and refuses to run the SCSI tools while HoloDisc
is open, since they need exclusive access to the drive.

```sh
local-tools/drive-probe/run.sh probe            # read-only capability + disc-state dump; safe anytime
local-tools/drive-probe/run.sh opc plain        # one SEND OPC (also: s2 | s4 | incr = SET STREAMING 2x/4x or incremental+4x first)
local-tools/drive-probe/run.sh opc-loop 5       # OPC N times, waiting for re-enumeration between runs; exit 0 only if all pass
local-tools/drive-probe/run.sh testwrite        # Test Write (simulated) 64 MB at 4x + SYNCHRONIZE CACHE; disc stays blank
local-tools/drive-probe/run.sh usbpower         # every USB device's self/bus-powered flag and declared bMaxPower
local-tools/drive-probe/build.sh                # rebuild into local-tools/drive-probe/bin/
```

- `opc` uses only the disc's power calibration area, not the data area.
- `testwrite` refuses to start unless the disc is blank, and refuses to write unless the drive reads back TestWrite=1. It turns
  test mode off at the end.
- If a run drops the drive, it re-enumerates within ~2–5 s (`drutil status`).

## DVD-R placement bug and local fix (2026-12-15)

**Bug (upstream):** the hologram encoder placed every DVD-R byte as if it were a BD-R disc. Both the C fast path
(`CHoloDiscFast/holodisc_fast.c`: `HD_CHANNEL_BITS_PER_RUB` 962,136 bits per cluster, `HD_CHANNEL_BIT_LENGTH_MM` 74.5 nm,
BD 432-frame LDC layout) and the Swift reference (`ClusterStream.scalarReferenceCluster`) used BD geometry. A real DVD
64 KiB cluster pair spans 1,238,016 channel bits × 133.3 nm ≈ 165 mm of track (BD's model: ≈ 72 mm), so the image came out
as angular noise. Measured: correlation between the design and the encoder's output placed by the true DVD layout = **0.02**
before the fix, **0.99** after. This explains the first disc showing only rainbow.

**Fix (uncommitted, local):**
- `DVDChannel.swift`: `DVDPayloadLayout` (exact ECMA-267 user-byte placement: 12-byte header, 172-byte rows,
  2 × 1488-bit sync frames per row, PO row after every 12 data rows) and `ClusterPayloadLayout` (`.bd` / `.dvd`).
- `holodisc_fast.h/.c`: plan gains `frame_count`, `channel_bit_length_mm`, `channel_bits_per_cluster` (0 → BD defaults).
- `HybridISOWriter.swift`: per-format frame tables; DVD skips the BD-17PP Viterbi trellis (stereo styles use the
  direct carrier path on DVD).
- Tests: `Tests/HoloDiscTests/DVDPlacementTests.swift` (ECMA-267 offsets, NEON vs scalar parity on DVD, design correlation).
  519 tests pass.
- Orange "Local build · DVD-R placement fix · built …" badge in the sidebar, Burn sheet and Settings → About
  (`HoloDiscMac/LocalBuildBadge.swift`).

**Still BD-tuned on DVD (not fixed):** carrier bytes and the 0xAA filler were chosen for BD 17PP modulation; DVD
records EFMPlus, so brightness and stereo angles may differ from the preview even with correct placement.
Burn at **4×** (the drive only has 2/4/8×; the app's 6× isn't a real speed for it).

## Read-back tool: holodisc-readback

New SwiftPM executable (`Sources/HoloDiscReadback`, core in `HoloDiscCore/DiscReadback.swift`). Reads a burned disc
(raw device, no sudo, works with HoloDisc quit) and reconstructs the pattern:

```bash
cd apps/macos && swift build -c release --product holodisc-readback
drutil status                                   # note Name: /dev/diskN
.build/release/holodisc-readback --device /dev/rdiskN --out ../../local-tools/readback/<name> \
    [--save-raw ../../local-tools/readback/<name>.bin]   # later: --image <name>.bin
```

Outputs `physical.png` (true track layout = what the disc shows), `bd-layout.png` on DVD (what pre-fix HoloDisc intended),
`read-timing.csv` (per-2 MB read time + radius: slow areas = weak writing) and `summary.txt`.
A pre-fix DVD should show the design in `bd-layout.png` and noise in `physical.png`.

## Drive vanished after quitting HoloDisc mid-burn (2026-12-15, ~21:50)

- Kernel log: macOS kept retrying READ(10) on the half-burned, open disc (sense 03/11/00, unrecovered read error),
  then at 21:50:52 `usb-drd0-port-hs@00100000 … destroying 0x13fd/0840` (port powered off). After that the bridge never
  enumerated again, even after a full power cycle of both Y-cable plugs. Port-USB-C@1 and @3 showed
  `ConnectionActive = No` (the Mac saw no plug at all); LDCM (liquid detection) reported no liquid and no mitigations.
  **Resolved by rebooting the Mac:** after the reboot, plugging in at 22:11:17 made Port-USB-C@1 report a plug at once, and the bridge enumerated on `usb-drd0-port-hs@00100000` a second later. The Mac's USB-C port had stopped detecting plugs (likely port-controller state, not the drive). If it happens again: reboot, then replug. `local-tools/drive-probe/portwatch.sh [seconds]` logs per-port plug detection plus USB devices.
- **In zsh, `log` is a built-in.** Always call `/usr/bin/log show …`; plain `log show` prints nothing. Earlier
  "no USB resets logged" claims made with plain `log` were invalid.
- `local-tools/drive-probe/usbwatch.sh [outfile] [seconds]` records USB attach/detach (ioreg diffs) plus kernel USB lines.

## Reference chart disc: holodisc-chart (2026-12-15)

`Sources/HoloDiscChart` (SwiftPM product `holodisc-chart`) writes a raw 4.70 GB DVD-R image of byte-pattern patches
placed with the ECMA-267 layout and pre-scrambled like HoloDisc data, plus a numbered key (`-key.png`, viewed from the
shiny side, numbers counter-clockwise from the double-width 0° spoke) and `-key.csv`.

```bash
cd apps/macos && swift build -c release --product holodisc-chart
cd ../../local-tools/chart
../../apps/macos/.build/release/holodisc-chart --out squares-10mm.iso            # 64 × 1 cm squares, 3 rings, 4 spokes
../../apps/macos/.build/release/holodisc-chart --out rings-1mm.iso --layout rings  # ~26 × 1 mm rings (immune to swirl)
../../apps/macos/.build/release/holodisc-readback --image squares-10mm.iso --out verify   # decode check (no drive)
```

Native macOS burn (quit HoloDisc first; it holds the drive exclusively). `-noaddpmap -nosynth` keep hdiutil from adding a
partition map or filesystem, which would shift the data. `hdiutil imageinfo` reports the image as `UDTO`, raw, no
partitions.

```bash
hdiutil burn -testburn -speed 4 -noaddpmap -nosynth -noverifyburn -noeject squares-10mm.iso   # laser off, disc unused
hdiutil burn -speed 4 -noaddpmap -nosynth -forceclose -underrun squares-10mm.iso               # real burn + verify
```

Patch contents: the app's carriers (AA filler, 44 bright6T, 11, 09), DVD ladder (00 01 11 33 55 AA), the sculpted-ladder
multi-byte rungs, then a sweep of single bytes. Gutters = AA, spokes = 44.

**Geometry caveat:** angles depend on the disc's real track geometry to about 1 ppm. BD presets carry measured radii
(e.g. r0 23.987042 mm); DVD uses nominal 24.0/58.0. (The blank disc's 2,297,888 free blocks against the app's 2,295,104
is NOT evidence of a geometry error: 2,295,104 is the DVD+R capacity and DVD-R holds 2,298,496 sectors; GET PERFORMANCE
reports endLBA 2,298,495.) If the spokes come out as spirals and the squares smear, geometry needs calibrating; the rings
layout still works as a color reference either way.

### First chart burn (squares-10mm.iso via Finder "Burn Disk Image", 2026-12-15 ~23:20)
Photo: the three ring boundaries are visible at about the planned radii, but no square patches; fine concentric
"striations" and radial diffraction streaks instead. Interpretation: radius is robust (it depends only weakly on geometry),
angle is not. A mismatch ε in the angular model turns every radial edge into a tight spiral with radial spacing ≈ p/ε
(p = 0.74 µm): ε = 1e-3 → 0.74 mm spacing, which looks like concentric striations. Next: byte-compare the disc against
the ISO (rules out the burn), then a sweep-calibration chart to measure the real geometry of OPTODISC R016.

### Diagnosis of the squares chart, and the gauge disc (2026-12-15 ~23:50)
- Byte compare of the burned chart disc vs the ISO: identical over the first 870 MB (stopped early), so the burn is fine.
- Ruler photo: stripes run concentrically, ~0.29 mm apart → residual twist of roughly 1 rad/mm.
- `holodisc-readback --r0/--r1` now re-places a decoded image on a hypothetical real geometry. Rendering the squares
  ISO with r1 = 58.009 (+9 µm, 0.016% pitch) reproduces the photo: pinwheel blades near the hub, concentric striations
  outward, and ring gutters still in place. The encoder is fine; DVD geometry constants are nominal and the real
  disc's differ (ECMA-267 tolerances on pitch / bit length are ~1%, and 1e-4 already twists visibly).
- The app's Spiral Straightness Trim (±60° over 35–45 mm ≈ ±0.04 rad/mm) can't absorb this; the DVD stock needs
  measured r0/r1 like the BD presets.
- Gauge disc: `holodisc-chart --out gauge-split.iso --layout gauge` = byte 44 on 0–180°, 00 on 180–360°, AA marker rings
  every 5 mm (25…55). On the real disc the split turns into a 2-arm spiral; band spacing vs radius (+ handedness)
  gives the twist profile τ(r) ≈ A + B/r², which fixes r0 and r1. Simulation: `sim-gauge-r1p009/physical.png`.

### Gauge result and geometry fit (2026-12-16)
Photo IMG_8986 of `gauge-split.iso` (Finder burn, 4x): marker rings clean; split invisible, replaced by fine concentric
hatching. Polar profiles along rays 45/50/55° (local scale from the 5 mm marker rings) give the hatch (= full twist)
period per band: 27.5 mm 0.265, 32.5 0.321, 37.5 0.360, 42.5 0.427, 47.5 0.467, 52.5 0.548 mm → twist 23.8 … 11.5 rad/mm.
Two-parameter fit (true r0, pitch; bit length held at the app's 133.33 nm), rms 0.46 rad/mm:
- A: r0 23.9175, app r1 57.9201 (pitch −1.9‰). Full DVD-R would end ≈57.96 mm: within the 58.0 mm limit. Likely.
- B: r0 24.0821, app r1 58.0801 (pitch +1.9‰). Full DVD-R would end ≈58.16 mm: beyond the limit. Unlikely.
Photos can't show the spiral's winding direction, so `gauge-signtest.iso` alternates them: A in bands 25–30/35–40/45–50,
B in 30–35/40–45/50–55. The right hypothesis shows a clean half split in its bands; the wrong one hatches at 2× density.
Simulations: `sim-signtest-ifA/`, `sim-signtest-ifB/`. Tools (scratch, not kept): polar unwrap + radial profile.

### Sign test result and calibrated preset (2026-12-16)
`gauge-signtest.iso` photos (IMG_8988/8990/8991): A bands smooth with a clean split edge, B bands hatched → **A is right**.
Residual twist of the A edges (unwrapped photo): 0.305 rad/mm at 37.5 mm, 0.284 at 47.5 mm, angle (clockwise on screen,
data side up) increasing with radius. Refit (`analysis/` + scratch refit) gives two candidates; simulating the sign-test
disc on each, only r0 23.91657 / r1 57.91823 reproduces the photographed slope direction. That's the calibration.
- App: new `BluRayMediaPreset.optodiscR016` ("OPTODISC R016 DVD-R (calibrated)", r0 23.91657, r1 57.91823,
  pitch 0.738364 µm). Matches Media ID containing "OPTODISC"; DriveProbe picks it only for DVD profiles. BUT the probe
  doesn't read DVD Media IDs yet (only the BD DI unit), so pick it by hand in the Inspector before exporting.
- 3 new tests (CalibratedDVDStockTests). Full suite 522 tests; one timing test (layer reorder < 50 ms) flakes under
  parallel load and passes alone.
- Remaining uncertainty ≈ ±0.05 rad/mm; the per-preset Spiral Straightness Trim (≈ ±0.04 rad/mm range) can absorb it.
- Verification chart: `squares-10mm-cal.iso` (same squares, calibrated geometry). Its 4 spokes show any leftover swirl.

### Calibrated squares chart (squares-10mm-cal.iso), refinement (2026-12-16)
Photo IMG_9003 (taken at a slight angle; needed for the pattern to show): squares visible but swirled. Fitting an
ellipse to the rim (`analysis/rim.swift`; axes 1531/1542 px, center ±5 px) puts the ring gutters at the right radii.
Traced patch edges give a residual vs the calibrated geometry of about −0.10 rad/mm at 30–32 mm, 0 at ~41 mm, and
+0.05 rad/mm at 51 mm (≈ 0.138 − 232/r²), i.e. mostly an r0 error that disc 2 (37.5/47.5 mm only) couldn't see.
Refit with all three discs (`analysis/refit2.py`): **r0 23.91731, r1 57.91778, pitch 0.738341 µm**; a simulation
reproduces the photo's shapes (inner edges one way, middle ring straight with domes, outer edges the other way).
App preset `optodiscR016` updated to these values; app rebuilt. Next check: `squares-10mm-cal2.iso`.

### Disc 4: squares-10mm-cal2.iso, perspective-corrected (2026-12-16)
Photo IMG_9010 (steep angle, ruler over half the disc). The inner ring was almost square; the outer ring patches leaned
~55° from radial. Analysis:
- `analysis/homog.py`: ellipse fits to the rim (60 mm) and the hub's clear-zone edge (`hole.swift`, came out 11.0 mm),
  then the image of the disc center from the two concentric conics (generalized eigenvector) and full metric
  rectification (homography). The rim ellipse center was 11 mm away from the real center, so the earlier
  affine-only method was biased on oblique photos.
- `unwraph.swift` (polar unwrap through the homography): gutters land at 35 and 46 mm. `trace.swift` traced 12 edges.
- Residual twist vs cal2 (clockwise on screen, increasing with r): −0.006 rad/mm at 26 mm, 0 at 28, +0.008 at 32,
  +0.022 at 40, +0.027 at 48, +0.031 at 56 (≈ 0.041 − 32/r²). Smooth; edges agree within ±0.002.
- `analysis/refit3.py` (disc 4 only, residual small so model error is negligible): **r0 23.917354, r1 57.917566,
  pitch 0.7383342 µm**, chi2 2.7 over 15 radii. The change from cal2 is tiny (r1 −0.21 µm, pitch −9.5 ppm): that is
  the precision this needs. Simulation (`sim-cal2-on-fit4/`) reproduces the photo.
- App preset `optodiscR016` and tests updated; app rebuilt. Next check: `squares-10mm-cal3.iso`.

### Disc 5: squares-10mm-cal4.iso, double-line 0° index mark (2026-12-17)
Same as cal3 (geometry r0 23.917354 / r1 57.917566; patch table byte-identical to `squares-10mm-cal3-key.csv`), but the
0° spoke is split into two parallel radial lines: 1 mm byte 44 | 1 mm AA gutter | 1 mm 44, inside the same 3 mm footprint,
so patch numbers and positions don't move. The other spokes stay single 1.5 mm lines, so in a photo the "=" mark is 0°
and numbers run counter-clockwise from it (viewed from the data side). New flag: `--zero-mark double` (default `wide`
keeps older ISOs reproducible).

```bash
../../apps/macos/.build/release/holodisc-chart --out squares-10mm-cal4.iso --r0 23.917354 --r1 57.917566 --zero-mark double
../../apps/macos/.build/release/holodisc-readback --image squares-10mm-cal4.iso --out verify-cal4 --format dvd --r0 23.917354 --r1 57.917566
```
Decode check (`verify-cal4/physical.png`): profile across 0° = 13 px bright / 14 dark / 13 bright (≈1 mm each), 90° unchanged.

## discpaint: PNG → ISO without the app (2026-12-17)
`local-tools/discpaint/` (README there): one standalone Swift file. `discpaint template` writes a 124 mm-frame template
(same frame as the chart keys; guides #FF00FF are ignored), and `discpaint iso --image art.png` writes the DVD-R image
using cal3's placement and OPTODISC R016 geometry. Palette entries can reference swatches (`@15` → cal key CSV bytes).
Verified two ways: a rasterized cal3 layout reproduces `squares-10mm-cal3.iso` except at edges (0.13% of bytes at
8000 px, 0.24% at 4000 px), and `holodisc-readback` of painted test art decodes to the same shapes and orientation.
