# SeeStarS30pro-FolderSort

Bash script to sort ZWO SeeStar S30 Pro sub-frame exports into a clean,
date-organised folder structure ready for stacking with **Siril** or **Affinity Photo**.

---

## Background

The SeeStar exports images under `MyWorks/` with two folders per object:

| Folder | Contents |
|---|---|
| `M 31/` | SeeStar internal pre-stack result |
| `M 31_sub/` | Individual raw sub-frames (FITS + JPG) — used for manual stacking |

This script processes only the `*_sub` folders and moves everything into a
clear per-object, per-night structure.

---

## Output Structure

```
OUTPUT_DIR/
  M31-Andromedagalaxie-2026-08-10/
    lights/           ← FITS sub-frames  (.fit / .fits)
    lights_jpg/       ← JPG previews and thumbnails
    darks/            ← dark frames (if present)
    flats/            ← flat frames (if present)
    biases/           ← bias frames (if present)
    seestar_stacked/  ← SeeStar pre-stack (moved from MyWorks/M 31/)
  NGC6960-Cirrusnebel-West-2026-08-10/
    lights/
    lights_jpg/
    seestar_stacked/
```

- Known Messier/NGC/IC designations are **canonicalized and, where known, suffixed
  with a common name** (`M 31` → `M31-Andromedagalaxie`, `NGC 6960` → `NGC6960-Cirrusnebel-West`).
  Unrecognized object names just get spaces stripped and unsafe characters cleaned up.
- If an object was imaged across multiple nights, a **separate session folder is created per night**
- The `seestar_stacked/` folder is placed in the most recent night's session folder
- `Solar_photo`, `Solar_video`, `batch_stack_tmp` and any folder without a `_sub` suffix are **ignored**
- **Re-running the script is safe.** Files that are byte-for-byte identical to an
  already-sorted file (checked via SHA-256) are skipped instead of duplicated; files
  that merely share a name but differ get a numeric suffix (`_1`, `_2`, ...); a
  `seestar_stacked/` folder from an earlier run is merged with, not overwritten by, a new one.
- A timestamped log file (`YYYY-MM-DD_HH-MM-SS_sort_seestar.log`) is written into
  `INPUT_DIR` for every real run (not written during `--dry-run`).

---

## Requirements

- **bash ≥ 4**  
  macOS ships with bash 3.x. Install a current version:
  ```bash
  brew install bash
  ```
  Then invoke the script explicitly with `/opt/homebrew/bin/bash sort_seestar.sh …`
  or add `/opt/homebrew/bin` to your `PATH`.

- Standard POSIX utilities: `find`, `grep`, `cut` (present on all Linux/macOS/WSL systems)

---

## Usage

```bash
# Always do a dry-run first!
bash sort_seestar.sh --dry-run /path/to/seestar-import /path/to/output

# Execute (moves files)
bash sort_seestar.sh /path/to/seestar-import /path/to/output
```

### Options

| Option | Description |
|---|---|
| `--dry-run` | Print every move without touching any file or writing a log |
| `-h`, `--help` | Show usage |

The script exits with status `1` if any file failed to move (see the console
output and log file for details), and `0` otherwise.

### Example

```
/mnt/c/Seestar/seestar-import/   ← INPUT_DIR  (contains MyWorks/)
/mnt/c/Seestar/sorted/           ← OUTPUT_DIR (created automatically)
```

```bash
bash sort_seestar.sh --dry-run \
  /mnt/c/Seestar/seestar-import \
  /mnt/c/Seestar/sorted
```

---

## Siril Workflow (after sorting)

1. Open Siril
2. **File → Open Sequence…** → navigate to `M31-Andromedagalaxie-2026-08-10/lights/`
3. Siril detects all FITS files automatically
4. Run **Stacking** (with or without calibration frames from `darks/` / `flats/`)

---

## Filename Convention

The SeeStar names files as:

```
Light_M 31_30.0s_IRCUT_20260810-023716.fit
│────│ │──│ │───│ │───│ │──────────────│
Type   Obj  Exp  Filter  Timestamp (YYYYMMDD-HHMMSS)
```

The script derives the **frame type** (`lights`, `darks`, `flats`, `biases`) and
the **session date** directly from this filename.

---

## License

Apache License 2.0 — see [LICENSE](LICENSE).