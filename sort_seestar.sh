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
  --dry-run   Print what would happen without moving any files, and
              do not write to the log file

Output structure (aligned with python-nina-fits-organizer's naming scheme,
see https://github.com/hagen-gloetter/python-nina-fits-organizer):
  OUTPUT_DIR/
    <YYYY-MM-DD>_<Object>/
      LIGHT/            FITS sub-frames
      LIGHT_JPG/        JPG previews and thumbnails
      DARK/             dark frames (if present)
      FLAT/             flat frames (if present)
      BIAS/             bias frames (if present)
      PROCESSING/       SeeStar pre-stack result (moved from MyWorks/)

Multiple nights for the same object produce separate dated session folders.
The SeeStar pre-stack folder is placed into the most recent session folder.
Known Messier/NGC/IC designations are canonicalized and, where known,
suffixed with a common name (e.g. "M 31" -> "M31-Andromedagalaxie").
Re-running the script is safe: identical files (by SHA-256) are skipped,
differing files are kept side by side, and a timestamped log file is
written into INPUT_DIR.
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
error_count=0
duplicates_overwritten=0
empty_removed=0
declare -a session_dirs=()
declare -A files_by_type=()

# Hand-curated common names appended to well-known catalog designations
# (e.g. "M31" -> "M31-Andromedagalaxie"). Extend freely; unmatched IDs stay bare.
declare -A COMMON_NAMES=(
    [M1]="Krebsnebel"
    [M8]="Lagunennebel"
    [M13]="Herkuleshaufen"
    [M16]="Adlernebel"
    [M17]="Schwan-Nebel"
    [M20]="Trifidnebel"
    [M27]="Hantelnebel"
    [M31]="Andromedagalaxie"
    [M33]="Dreiecksgalaxie"
    [M42]="Orionnebel"
    [M45]="Plejaden"
    [M51]="Whirlpoolgalaxie"
    [M57]="Ringnebel"
    [M81]="Bodes-Galaxie"
    [M101]="Feuerradgalaxie"
    [M104]="Sombrerogalaxie"
    [NGC7000]="Nordamerikanebel"
    [NGC6992]="Cirrusnebel-Ost"
    [NGC6960]="Cirrusnebel-West"
    [NGC2237]="Rosettennebel"
    [NGC7635]="Bubble-Nebel"
    [NGC281]="Pacman-Nebel"
    [NGC1499]="Kalifornienebel"
    [IC434]="Pferdekopfnebel"
    [IC1396]="Elefantenruesselnebel"
    [IC5070]="Pelikannebel"
)

LOG_FILE=""

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

setup_logging() {
    local ts
    ts=$(date +%Y-%m-%d_%H-%M-%S)
    LOG_FILE="${INPUT_DIR}/${ts}_sort_seestar.log"
    if [[ "$DRY_RUN" == false ]]; then
        : > "$LOG_FILE"
    fi
}

log() {
    [[ "$DRY_RUN" == true ]] && return 0
    printf '%s - %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" >> "$LOG_FILE"
}

make_dir() {
    if [[ "$DRY_RUN" == false ]]; then
        mkdir -p "$1"
    fi
}

# Collapse repeated dashes and trim edges
clean_dashes() {
    local s="$1"
    s=$(printf '%s' "$s" | sed -E 's/-{2,}/-/g')
    s="${s#-}"
    s="${s%-}"
    printf '%s' "$s"
}

# Normalize a string for use as a filesystem-safe name
clean_string() {
    local s="${1// /-}"
    s=$(printf '%s' "$s" | sed -E 's#[\\/:*?"<>|]#-#g')
    clean_dashes "$s"
}

# Canonicalize Messier/NGC/IC designations ("M 31" / "m31" / "Messier 31" all
# collapse to "M31") and append a known common name, e.g. "M31-Andromedagalaxie".
normalize_object_name() {
    # Strip the SeeStar "_sub" suffix first: "M 31_sub" → "M 31"
    local raw="${1%_sub}"
    local compact
    compact=$(printf '%s' "$raw" | tr -d '[:space:]_-' | tr '[:lower:]' '[:upper:]')

    local catalog_id=""
    if [[ "$compact" =~ ^M(ESSIER)?0*([0-9]{1,3})([A-Z]?)$ ]]; then
        catalog_id="M${BASH_REMATCH[2]}${BASH_REMATCH[3]}"
    elif [[ "$compact" =~ ^NGC0*([0-9]{1,4})([A-Z]?)$ ]]; then
        catalog_id="NGC${BASH_REMATCH[1]}${BASH_REMATCH[2]}"
    elif [[ "$compact" =~ ^IC0*([0-9]{1,4})([A-Z]?)$ ]]; then
        catalog_id="IC${BASH_REMATCH[1]}${BASH_REMATCH[2]}"
    fi

    if [[ -n "$catalog_id" ]]; then
        local common="${COMMON_NAMES[$catalog_id]:-}"
        if [[ -n "$common" ]]; then
            clean_string "${catalog_id}-${common}"
        else
            clean_string "$catalog_id"
        fi
    else
        clean_string "${raw// /}"
    fi
}

compute_hash() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | cut -d' ' -f1
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$1" | cut -d' ' -f1
    else
        echo "ERROR: sha256sum or shasum required for duplicate detection" >&2
        exit 1
    fi
}

# Compare two files by size first, then by SHA-256, to detect true byte-for-byte duplicates
files_identical() {
    local a="$1" b="$2"
    [[ "$(wc -c < "$a")" == "$(wc -c < "$b")" ]] || return 1
    [[ "$(compute_hash "$a")" == "$(compute_hash "$b")" ]]
}

# Avoid overwriting existing files by appending numeric suffixes
ensure_unique_path() {
    local path="$1"
    [[ ! -e "$path" ]] && { printf '%s' "$path"; return 0; }

    local dir base stem ext candidate counter=1
    dir=$(dirname "$path")
    base=$(basename "$path")
    if [[ "$base" == *.* ]]; then
        stem="${base%.*}"
        ext=".${base##*.}"
    else
        stem="$base"
        ext=""
    fi
    while true; do
        candidate="${dir}/${stem}_${counter}${ext}"
        [[ ! -e "$candidate" ]] && { printf '%s' "$candidate"; return 0; }
        counter=$(( counter + 1 ))
    done
}

# Move one file into dst_dir. Identical (byte-for-byte) duplicates are
# overwritten in place; genuinely different name clashes get a numeric suffix.
# Never aborts the run: failures are logged and counted instead.
move_item() {
    local src="$1" dst_dir="$2" type_label="${3:-}"
    local dst="${dst_dir}/$(basename "$src")"

    if [[ -e "$dst" ]]; then
        if files_identical "$src" "$dst"; then
            echo "  [DUPLIKAT] $(basename "$src") (identischer Inhalt, wird überschrieben)"
            log "DUPLIKAT mit identischem Inhalt erkannt, ueberschreibe: $src -> $dst"
            duplicates_overwritten=$(( duplicates_overwritten + 1 ))
            if [[ "$DRY_RUN" == false ]]; then
                if ! mv -f -- "$src" "$dst"; then
                    log "FEHLER beim Verschieben: $src -> $dst"
                    error_count=$(( error_count + 1 ))
                    return 0
                fi
            fi
            total_moved=$(( total_moved + 1 ))
            [[ -n "$type_label" ]] && files_by_type["$type_label"]=$(( ${files_by_type["$type_label"]:-0} + 1 ))
            return 0
        fi
        dst=$(ensure_unique_path "$dst")
    fi

    if [[ "$DRY_RUN" == true ]]; then
        printf '  [dry-run] %-55s → %s/\n' "$(basename "$src")" "$dst_dir"
    else
        if ! mv -- "$src" "$dst"; then
            log "FEHLER beim Verschieben: $src -> $dst"
            echo "  [FEHLER] $(basename "$src") konnte nicht verschoben werden" >&2
            error_count=$(( error_count + 1 ))
            return 0
        fi
        log "Verschiebe: $src -> $dst"
    fi
    total_moved=$(( total_moved + 1 ))
    [[ -n "$type_label" ]] && files_by_type["$type_label"]=$(( ${files_by_type["$type_label"]:-0} + 1 ))
    return 0
}

# Move all children of src_dir into dst_dir, merging nested folders and
# de-duplicating name collisions. Used to safely re-run the script when a
# seestar_stacked/ destination already exists from an earlier run.
merge_directory_contents() {
    local src_dir="$1" dst_dir="$2" type_label="${3:-}"
    make_dir "$dst_dir"

    local item name dst
    while IFS= read -r -d '' item; do
        name=$(basename "$item")
        dst="${dst_dir}/${name}"
        if [[ -d "$item" ]]; then
            if [[ -d "$dst" ]]; then
                merge_directory_contents "$item" "$dst" "$type_label"
            elif [[ "$DRY_RUN" == true ]]; then
                printf '  [dry-run] %-55s → %s/\n' "${name}/" "$dst_dir"
            else
                if ! mv -- "$item" "$dst"; then
                    log "FEHLER beim Verschieben: $item -> $dst"
                    error_count=$(( error_count + 1 ))
                fi
            fi
        else
            move_item "$item" "$dst_dir" "$type_label"
        fi
    done < <(find "$src_dir" -mindepth 1 -maxdepth 1 -print0)

    if [[ "$DRY_RUN" == false ]]; then
        rmdir "$src_dir" 2>/dev/null || true
    fi
    return 0
}

# Remove every empty directory below base (deepest first)
remove_empty_directories() {
    local base="$1"
    local dir
    while IFS= read -r -d '' dir; do
        if [[ -z "$(find "$dir" -mindepth 1 -print -quit)" ]]; then
            log "Entferne leeren Ordner: $dir"
            if [[ "$DRY_RUN" == false ]]; then
                rmdir "$dir" 2>/dev/null || true
            fi
            empty_removed=$(( empty_removed + 1 ))
        fi
    done < <(find "$base" -mindepth 1 -depth -type d -print0)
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

setup_logging
log "Starte Verarbeitung in: $INPUT_DIR"

shopt -s nullglob

for sub_dir in "$MYWORKS"/*_sub; do
    [[ ! -d "$sub_dir" ]] && continue

    dir_basename=$(basename "$sub_dir")
    obj_norm=$(normalize_object_name "$dir_basename")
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
            Light_*) ftype="LIGHT" ;;
            Dark_*)  ftype="DARK" ;;
            Flat_*)  ftype="FLAT" ;;
            Bias_*)  ftype="BIAS" ;;
            *)       ftype="OTHER" ;;
        esac

        # JPG files (previews, thumbnails) go to a dedicated subfolder
        case "$fname" in
            *.jpg|*.JPG|*.jpeg|*.JPEG) subdir="${ftype}_JPG" ;;
            *)                          subdir="$ftype" ;;
        esac

        dest="${OUTPUT_DIR}/${date_label}_${obj_norm}/${subdir}"
        make_dir "$dest"
        move_item "$filepath" "$dest" "$subdir"
        session_dirs+=("${date_label}_${obj_norm}")

    done < <(find "$sub_dir" -type f -print0)

    # Move SeeStar pre-stack into the most recent session's folder. If a
    # destination already exists from an earlier run, merge into it instead
    # of overwriting, so re-running the script is safe.
    stacked_src="${MYWORKS}/${obj_original}"
    if [[ -d "$stacked_src" && -n "$latest_date_raw" ]]; then
        stacked_dest="${OUTPUT_DIR}/$(fmt_date "$latest_date_raw")_${obj_norm}/PROCESSING"
        make_dir "$(dirname "$stacked_dest")"
        if [[ -d "$stacked_dest" ]]; then
            log "Merge SeeStar-Stack-Ordner: $stacked_src -> $stacked_dest"
            merge_directory_contents "$stacked_src" "$stacked_dest" "PROCESSING"
        elif [[ "$DRY_RUN" == true ]]; then
            printf '  [dry-run] %-55s → %s/\n' "${obj_original}/" "$stacked_dest"
            total_moved=$(( total_moved + 1 ))
        else
            if mv -- "$stacked_src" "$stacked_dest"; then
                log "Verschiebe: $stacked_src -> $stacked_dest"
                total_moved=$(( total_moved + 1 ))
                files_by_type["PROCESSING"]=$(( ${files_by_type["PROCESSING"]:-0} + 1 ))
            else
                log "FEHLER beim Verschieben: $stacked_src -> $stacked_dest"
                echo "  [FEHLER] ${obj_original}/ konnte nicht verschoben werden" >&2
                error_count=$(( error_count + 1 ))
            fi
        fi
    elif [[ ! -d "$stacked_src" ]]; then
        echo "  (no stacked folder found for '${obj_original}', skipping)"
    fi

done

remove_empty_directories "$MYWORKS"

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

    if [[ ${#files_by_type[@]} -gt 0 ]]; then
        echo "Files by type:"
        for t in "${!files_by_type[@]}"; do
            printf '  %-16s: %s\n' "$t" "${files_by_type[$t]}"
        done | sort
        echo ""
    fi

    echo "Total items moved   : $total_moved"
    [[ $duplicates_overwritten -gt 0 ]] && echo "Duplicates skipped  : $duplicates_overwritten"
    echo "Empty dirs removed  : $empty_removed"
    echo "Errors              : $error_count"
    [[ "$DRY_RUN" == true ]] && echo "(dry-run — nothing was actually moved, no log file written)"
    [[ "$DRY_RUN" == false ]] && echo "Log file            : $LOG_FILE"
fi

log "Verarbeitung abgeschlossen. moved=${total_moved} errors=${error_count} duplicates=${duplicates_overwritten} empty_dirs=${empty_removed}"

[[ $error_count -gt 0 ]] && exit 1
exit 0
