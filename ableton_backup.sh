#!/usr/bin/env bash
# Backup and restore Ableton Live 12 preferences/settings on macOS.
#
# Usage:
#   ableton_backup.sh backup  [-o OUTFILE] [--no-user-library]
#   ableton_backup.sh restore  -i INFILE  [--force]
#   ableton_backup.sh list     -i INFILE
#
# Defaults: OUTFILE=ableton12-backup-YYYYMMDD-HHMMSS.zip in CWD.

set -euo pipefail

PREFS_ROOT="$HOME/Library/Preferences/Ableton"
APPSUP_ROOT="$HOME/Library/Application Support/Ableton"
USER_LIB="$HOME/Music/Ableton/User Library"

# Paths inside Application Support that are not version-specific.
APPSUP_SHARED=(
  "Live Database"
  "Cloud Manager"
)

# Names to exclude. rsync matches a pattern without "/" against any path
# component, so these apply at the top level and anywhere below it.
EXCLUDES=(
  "Crash"
  "Undo"
  "Undo.lock"
  "CrashDetection.cfg"
  "CrashRecoveryInfo.cfg"
  "Log.txt"
  "CpuLoadLog.txt"
  "Indexer.txt"
  "PluginScanner.txt"
  "WebConnector.txt"
  "wc.log"
  ".DS_Store"
)

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
info() { printf '%s\n' "$*" >&2; }

require_macos() {
  [[ "$(uname -s)" == "Darwin" ]] || die "this script supports macOS only"
}

ableton_running() {
  pgrep -x "Live" >/dev/null 2>&1
}

list_live_versions() {
  # Echo every "Live 12.*" directory found under prefs and app support.
  {
    [[ -d "$PREFS_ROOT" ]] && find "$PREFS_ROOT" -mindepth 1 -maxdepth 1 -type d -name "Live 12*" -print
    [[ -d "$APPSUP_ROOT" ]] && find "$APPSUP_ROOT" -mindepth 1 -maxdepth 1 -type d -name "Live 12*" -print
  } | sort -u
}

cmd_backup() {
  local outfile="" include_user_lib=1
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -o|--output) outfile="$2"; shift 2 ;;
      --no-user-library) include_user_lib=0; shift ;;
      -h|--help) usage; exit 0 ;;
      *) die "unknown option: $1" ;;
    esac
  done

  if [[ -z "$outfile" ]]; then
    outfile="ableton12-backup-$(date +%Y%m%d-%H%M%S).zip"
  fi
  # Make absolute so `cd` later doesn't break it.
  case "$outfile" in
    /*) ;;
    *)  outfile="$PWD/$outfile" ;;
  esac

  if ableton_running; then
    info "warning: Ableton Live is currently running — quit it for a clean backup."
    info "         continuing in 3s, or Ctrl-C to abort..."
    sleep 3
  fi

  local versions
  versions=$(list_live_versions || true)
  [[ -n "$versions" ]] || die "no 'Live 12*' directories found under ~/Library — nothing to back up"

  local staging
  staging=$(mktemp -d -t ableton-backup)
  _CLEANUP_DIR="$staging"
  trap 'rm -rf "${_CLEANUP_DIR:-}"' EXIT

  # Build a manifest so restore can put things back exactly where they came from.
  local manifest="$staging/MANIFEST.tsv"
  printf 'source\tarchive_path\n' >"$manifest"

  add_path() {
    # $1 = absolute source path, $2 = path inside the zip archive
    local src="$1" dest="$2"
    [[ -e "$src" ]] || return 0
    local target="$staging/$dest"
    mkdir -p "$(dirname "$target")"
    # -a preserves perms/symlinks; --exclude patterns trim noise.
    local rsync_args=(-a)
    local pat
    for pat in "${EXCLUDES[@]}"; do
      rsync_args+=(--exclude="$pat")
    done
    rsync "${rsync_args[@]}" "$src/" "$target/"
    printf '%s\t%s\n' "$src" "$dest" >>"$manifest"
  }

  local v base
  while IFS= read -r v; do
    [[ -n "$v" ]] || continue
    base=$(basename "$v")
    if [[ "$v" == "$PREFS_ROOT"/* ]]; then
      add_path "$v" "Preferences/$base"
    else
      add_path "$v" "ApplicationSupport/$base"
    fi
  done <<<"$versions"

  local shared
  for shared in "${APPSUP_SHARED[@]}"; do
    add_path "$APPSUP_ROOT/$shared" "ApplicationSupport/$shared"
  done

  if [[ $include_user_lib -eq 1 ]]; then
    add_path "$USER_LIB" "UserLibrary"
  fi

  # Metadata
  {
    printf 'created_at=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf 'host=%s\n' "$(hostname)"
    printf 'user=%s\n' "$USER"
    printf 'macos=%s\n' "$(sw_vers -productVersion 2>/dev/null || echo unknown)"
    printf 'include_user_library=%s\n' "$include_user_lib"
  } >"$staging/BACKUP_INFO.txt"

  info "creating $outfile"
  ( cd "$staging" && zip -qr "$outfile" . )

  local size
  size=$(du -h "$outfile" | awk '{print $1}')
  info "done: $outfile ($size)"
}

cmd_restore() {
  local infile="" force=0
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -i|--input) infile="$2"; shift 2 ;;
      --force) force=1; shift ;;
      -h|--help) usage; exit 0 ;;
      *) die "unknown option: $1" ;;
    esac
  done
  [[ -n "$infile" ]] || die "restore requires -i INFILE"
  [[ -f "$infile" ]] || die "no such file: $infile"

  if ableton_running; then
    die "Ableton Live is running — quit it before restoring"
  fi

  local staging
  staging=$(mktemp -d -t ableton-restore)
  _CLEANUP_DIR="$staging"
  trap 'rm -rf "${_CLEANUP_DIR:-}"' EXIT

  info "extracting $infile"
  unzip -q "$infile" -d "$staging"

  [[ -f "$staging/MANIFEST.tsv" ]] || die "archive has no MANIFEST.tsv — not a backup made by this script"

  if [[ $force -ne 1 ]]; then
    info ""
    info "this will OVERWRITE the following locations from the archive:"
    tail -n +2 "$staging/MANIFEST.tsv" | awk -F'\t' '{print "  " $1}' | sed 's|'"$HOME"'|~|'
    info ""
    info "existing files at those locations will first be moved to a timestamped"
    info ".bak directory next to each one. continue? [y/N]"
    local answer=""
    read -r answer || true
    [[ "$answer" =~ ^[Yy]$ ]] || { info "aborted"; exit 1; }
  fi

  local ts
  ts=$(date +%Y%m%d-%H%M%S)

  # Replay manifest in order.
  while IFS=$'\t' read -r src dest; do
    [[ "$src" == "source" ]] && continue
    [[ -n "$src" && -n "$dest" ]] || continue
    local archived="$staging/$dest"
    [[ -e "$archived" ]] || { info "skip (missing in archive): $dest"; continue; }

    if [[ -e "$src" ]]; then
      local backup="${src}.bak-${ts}"
      info "moving existing $src -> $backup"
      mv "$src" "$backup"
    fi
    mkdir -p "$(dirname "$src")"
    if [[ -d "$archived" ]]; then
      rsync -a "$archived/" "$src/"
    else
      cp -p "$archived" "$src"
    fi
    info "restored: $src"
  done <"$staging/MANIFEST.tsv"

  info "done"
}

cmd_list() {
  local infile=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -i|--input) infile="$2"; shift 2 ;;
      -h|--help) usage; exit 0 ;;
      *) die "unknown option: $1" ;;
    esac
  done
  [[ -n "$infile" ]] || die "list requires -i INFILE"
  [[ -f "$infile" ]] || die "no such file: $infile"
  unzip -p "$infile" BACKUP_INFO.txt 2>/dev/null || true
  printf '\n--- archived locations ---\n'
  unzip -p "$infile" MANIFEST.tsv 2>/dev/null | tail -n +2 | awk -F'\t' '{print $1}' | sed "s|$HOME|~|"
}

usage() {
  cat <<'EOF'
ableton_backup.sh — back up & restore Ableton Live 12 settings on macOS

  backup   [-o OUTFILE] [--no-user-library]
  restore  -i INFILE [--force]
  list     -i INFILE

Backs up:
  ~/Library/Preferences/Ableton/Live 12.*
  ~/Library/Application Support/Ableton/Live 12.*
  ~/Library/Application Support/Ableton/Live Database
  ~/Library/Application Support/Ableton/Cloud Manager
  ~/Music/Ableton/User Library         (skip with --no-user-library)

Skipped automatically: Crash/, Undo/, *.log, PluginScanner/Indexer/CrashRecovery files.
EOF
}

main() {
  require_macos
  [[ $# -ge 1 ]] || { usage; exit 1; }
  local sub="$1"; shift
  case "$sub" in
    backup)  cmd_backup  "$@" ;;
    restore) cmd_restore "$@" ;;
    list)    cmd_list    "$@" ;;
    -h|--help|help) usage ;;
    *) die "unknown subcommand: $sub" ;;
  esac
}

main "$@"
