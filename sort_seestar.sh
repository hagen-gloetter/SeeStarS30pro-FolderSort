#!/usr/bin/env bash
# Requires bash >= 4 (macOS default is 3.x — install via: brew install bash)
set -euo pipefail

if (( BASH_VERSINFO[0] < 4 )); then
    echo "ERROR: bash >= 4 required. macOS users: brew install bash" >&2
    exit 1
fi

DRY_RUN=false
POSITIONAL=()

usage() {
    cat <<EOF
Usage: $(basename "$0") [--dry-run] INPUT_DIR OUTPUT_DIR

Sort ZWO SeeStar S30 Pro sub-frames into a Siril-ready folder structure.

  INPUT_DIR   Root folder containing MyWorks/  (SeeStar import root)
  OUTPUT_DIR  Target folder for sorted output  (created if it does not exist)
  --dry-run   Print what would happen without moving any files

Output structure:
  OUTPUT_DIR/
    <Object>-<YYYY-MM-DD>/
      lights/           FITS sub-frames
      lights_jpg/       JPG previews and thumbnails
      darks/            dark frames (if present)
      flats/            flat frames (if present)
      biases/           bias frames (if present)
      seestar_stacked/  SeeStar pre-stack result (moved from MyWorks/)

Multiple nights for the same object produce separate dated session folders.
The SeeStar pre-stack folder is placed into the most recent session folder.
EOF
    exit 0
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --dry-run) DRY_RUN=true ;;
        -h|--help) usage ;;
        -*) echo "ERROR: Unknown option: $1" >&2; usage ;;
        *) POSITIONAL+=("$1") ;;
    esac
    shift
done

[[ ${#POSITIONAL[@]} -ne 2 ]] && { echo "ERROR: INPUT_DIR and OUTPUT_DIR are required." >&2; usage; }

INPUT_DIR="${POSITIONAL[0]}"
OUTPUT_DIR="${POSITIONAL[1]}"
MYWORKS="${INPUT_DIR}/MyWorks"

[[ ! -d "$MYWORKS" ]] && { echo "ERROR: MyWorks/ not found in '$INPUT_DIR'" >&2; exit 1; }

total_moved=0
declare -a session_dirs=()

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

make_dir() {
    if [[ "$DRY_RUN" == false ]]; then
        mkdir -p "$1"
    fi
}

move_item() {
    local src="$1" dst_dir="$2"
    if [[ "$DRY_RUN" == true ]]; then
        printf '  [dry-run] %-55s → %s/\n' "$(basename "$src")" "$dst_dir"
    else
        mv -- "$src" "$dst_dir/"
    fi
    total_moved=$(( total_moved + 1 ))
}

normalize_name() {
    # Strip _sub suffix, remove spaces: "M 31_sub" → "M31"
    local n="${1%_sub}"
    echo "${n// /}"
}

fmt_date() {
    # YYYYMMDD → YYYY-MM-DD
    printf '%s-%s-%s' "${1:0:4}" "${1:4:2}" "${1:6:2}"
}

extract_date_raw() {
    # Pull YYYYMMDD from SeeStar filename: *_20260810-023716.*  → 20260810
    echo "$1" | grep -oE '[0-9]{8}-[0-9]{6}' | head -1 | cut -c1-8 || true
}

# ---------------------------------------------------------------------------
# Main loop over *_sub directories
# ---------------------------------------------------------------------------

shopt -s nullglob

for sub_dir in "$MYWORKS"/*_sub; do
    [[ ! -d "$sub_dir" ]] && continue

    dir_basename=$(basename "$sub_dir")
    obj_norm=$(normalize_name "$dir_basename")
    obj_original="${dir_basename%_sub}"
    latest_date_raw=""

    echo "▶  Processing: $dir_basename  →  $obj_norm"

    while IFS= read -r -d '' filepath; do
        fname=$(basename "$filepath")

        date_raw=$(extract_date_raw "$fname")
        if [[ -z "$date_raw" ]]; then
            date_label="undated"
        else
            date_label=$(fmt_date "$date_raw")
            # Track latest date to know where to place the stacked folder
            if [[ -z "$latest_date_raw" || "$date_raw" > "$latest_date_raw" ]]; then
                latest_date_raw="$date_raw"
            fi
        fi

        # Frame type from filename prefix
        case "$fname" in
            Light_*) ftype="lights" ;;
            Dark_*)  ftype="darks" ;;
            Flat_*)  ftype="flats" ;;
            Bias_*)  ftype="biases" ;;
            *)       ftype="other" ;;
        esac

        # JPG files (previews, thumbnails) go to a dedicated subfolder
        case "$fname" in
            *.jpg|*.JPG|*.jpeg|*.JPEG) subdir="${ftype}_jpg" ;;
            *)                          subdir="$ftype" ;;
        esac

        dest="${OUTPUT_DIR}/${obj_norm}-${date_label}/${subdir}"
        make_dir "$dest"
        move_item "$filepath" "$dest"
        session_dirs+=("${obj_norm}-${date_label}")

    done < <(find "$sub_dir" -type f -print0)

    # Move SeeStar pre-stack into the most recent session's folder
    stacked_src="${MYWORKS}/${obj_original}"
    if [[ -d "$stacked_src" && -n "$latest_date_raw" ]]; then
        stacked_dest="${OUTPUT_DIR}/${obj_norm}-$(fmt_date "$latest_date_raw")/seestar_stacked"
        make_dir "$(dirname "$stacked_dest")"
        if [[ "$DRY_RUN" == true ]]; then
            printf '  [dry-run] %-55s → %s/\n' "${obj_original}/" "$stacked_dest"
        else
            mv -- "$stacked_src" "$stacked_dest"
        fi
        total_moved=$(( total_moved + 1 ))
    elif [[ ! -d "$stacked_src" ]]; then
        echo "  (no stacked folder found for '${obj_original}', skipping)"
    fi

done

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------

echo ""
echo "──────────────────────────────────────────────────"

if [[ $total_moved -eq 0 ]]; then
    echo "Nothing to process — no *_sub folders found under:"
    echo "  $MYWORKS"
else
    if [[ ${#session_dirs[@]} -gt 0 ]]; then
        declare -A seen=()
        for d in "${session_dirs[@]}"; do
            seen["$d"]=1
        done
        echo "Session folders:"
        for d in "${!seen[@]}"; do echo "  $d"; done | sort
        echo ""
    fi
    echo "Total items moved : $total_moved"
    [[ "$DRY_RUN" == true ]] && echo "(dry-run — nothing was actually moved)"
fi
