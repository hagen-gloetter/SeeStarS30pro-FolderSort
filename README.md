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

The folder and frame-type naming follows the same scheme as
[python-nina-fits-organizer](https://github.com/hagen-gloetter/python-nina-fits-organizer)
so both tools produce compatible, Siril/PixInsight-ready structures:

```
OUTPUT_DIR/
  2026-08-10_M31-Andromedagalaxie/
    LIGHT/            ← FITS sub-frames  (.fit / .fits)
    LIGHT_JPG/        ← JPG previews and thumbnails
    DARK/             ← dark frames (if present)
    FLAT/             ← flat frames (if present)
    BIAS/             ← bias frames (if present)
    PROCESSING/       ← SeeStar pre-stack (moved from MyWorks/M 31/)
  2026-08-10_NGC6960-Cirrusnebel-West/
    LIGHT/
    LIGHT_JPG/
    PROCESSING/
```

- Known Messier/NGC/IC designations are **canonicalized and, where known, suffixed
  with a common name** (`M 31` → `M31-Andromedagalaxie`, `NGC 6960` → `NGC6960-Cirrusnebel-West`).
  Unrecognized object names just get spaces stripped and unsafe characters cleaned up.
- If an object was imaged across multiple nights, a **separate session folder is created per night**
- The `PROCESSING/` folder (SeeStar's internal pre-stack) is placed in the most recent night's session folder
- `Solar_photo`, `Solar_video`, `batch_stack_tmp` and any folder without a `_sub` suffix are **ignored**
- **Re-running the script is safe.** Files that are byte-for-byte identical to an
  already-sorted file (checked via SHA-256) are skipped instead of duplicated; files
  that merely share a name but differ get a numeric suffix (`_1`, `_2`, ...); a
  `PROCESSING/` folder from an earlier run is merged with, not overwritten by, a new one.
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
2. **File → Open Sequence…** → navigate to `2026-08-10_M31-Andromedagalaxie/LIGHT/`
3. Siril detects all FITS files automatically
4. Run **Stacking** (with or without calibration frames from `DARK/` / `FLAT/`)

---

## Filename Convention

The SeeStar names files as:

```
Light_M 31_30.0s_IRCUT_20260810-023716.fit
│────│ │──│ │───│ │───│ │──────────────│
Type   Obj  Exp  Filter  Timestamp (YYYYMMDD-HHMMSS)
```

The script derives the **frame type** (`LIGHT`, `DARK`, `FLAT`, `BIAS`) and
the **session date** directly from this filename.

---

## Related Project

[python-nina-fits-organizer](https://github.com/hagen-gloetter/python-nina-fits-organizer) —
a Python tool that organizes and renames FITS files produced by **N.I.N.A.**
using the same frame-type (`LIGHT`/`DARK`/`FLAT`/`BIAS`) and object-naming
conventions as this script, so output from both tools is consistent.

---

## License

Apache License 2.0 — see [LICENSE](LICENSE).