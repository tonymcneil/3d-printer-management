#!/usr/bin/env bash
# Back up the local/ folder to a secret store, or restore it from the secret
# store on a new computer. local/ is not in Git, because it holds secrets and
# private network details (see the README).
#
# Usage: scripts/local-files.sh save
#        scripts/local-files.sh restore [--force]
#
#   save     Put the files in local/ into one .tar.gz archive, and give the
#            archive to the save command of the secret store.
#   restore  Get the archive with the load command of the secret store, and
#            write its files to local/. The script stops if a file in local/
#            is different from the file in the archive, unless you add --force.
#
# local/tailscale-authkey is not in the archive. It is a one-time key, and
# you delete it after use.
#
# The secret store is your choice, for example a password manager or a vault.
# Set its commands in LOCAL_STORE_SAVE and LOCAL_STORE_LOAD, in the
# environment or in ~/.config/3d-printer-management/store.env (not in Git).
# Each command gets the path of the archive as $1: LOCAL_STORE_SAVE reads the
# archive from $1, and LOCAL_STORE_LOAD writes the archive to $1.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LOCAL="$ROOT/local"
STORE_ENV="${XDG_CONFIG_HOME:-$HOME/.config}/3d-printer-management/store.env"
EXCLUDE=(tailscale-authkey)

die() { echo "Error: $*" >&2; exit 1; }
usage() { sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'; }

# Values in the environment have priority over the values in the file.
env_save=${LOCAL_STORE_SAVE:-}
env_load=${LOCAL_STORE_LOAD:-}
if [ -f "$STORE_ENV" ]; then
  # shellcheck source=/dev/null
  . "$STORE_ENV"
fi
[ -n "$env_save" ] && LOCAL_STORE_SAVE=$env_save
[ -n "$env_load" ] && LOCAL_STORE_LOAD=$env_load

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
ARCHIVE="$TMP/local.tar.gz"

save() {
  [ -d "$LOCAL" ] || die "There is no local/ folder to save."
  [ -n "${LOCAL_STORE_SAVE:-}" ] || die "LOCAL_STORE_SAVE is not set. Set it in the environment or in $STORE_ENV."
  local excludes=() name
  for name in "${EXCLUDE[@]}"; do excludes+=(--exclude="./$name"); done
  tar czf "$ARCHIVE" "${excludes[@]}" -C "$LOCAL" .
  echo "Files to save:"
  tar tzf "$ARCHIVE" | grep -v '/$' | sed 's|^\./|  local/|'
  bash -c "$LOCAL_STORE_SAVE" store "$ARCHIVE" || die "The save command failed. Nothing was saved."
  echo "Saved local/ to the secret store."
}

restore() {
  local force=0 arg
  for arg in "$@"; do
    case "$arg" in
      --force) force=1 ;;
      *) die "Unknown option: $arg" ;;
    esac
  done
  [ -n "${LOCAL_STORE_LOAD:-}" ] || die "LOCAL_STORE_LOAD is not set. Set it in the environment or in $STORE_ENV."
  bash -c "$LOCAL_STORE_LOAD" store "$ARCHIVE" || die "The load command failed. Nothing was changed."
  [ -s "$ARCHIVE" ] || die "The load command did not write the archive to \$1. Nothing was changed."
  mkdir -p "$TMP/files"
  tar xzf "$ARCHIVE" -C "$TMP/files"

  local f rel different=()
  while IFS= read -r f; do
    rel=${f#"$TMP/files/"}
    if [ -e "$LOCAL/$rel" ] && ! cmp -s "$f" "$LOCAL/$rel"; then different+=("local/$rel"); fi
  done < <(find "$TMP/files" -type f | sort)
  if [ "${#different[@]}" -gt 0 ] && [ "$force" = 0 ]; then
    echo "These files in local/ are different from the files in the secret store:" >&2
    printf '  %s\n' "${different[@]}" >&2
    die "Nothing was changed. To replace them with the files from the secret store, add --force."
  fi

  mkdir -p "$LOCAL"
  chmod 700 "$LOCAL"
  while IFS= read -r f; do
    rel=${f#"$TMP/files/"}
    mkdir -p "$(dirname "$LOCAL/$rel")"
    install -m 600 "$f" "$LOCAL/$rel"
    echo "  local/$rel"
  done < <(find "$TMP/files" -type f | sort)
  echo "Restored the files above from the secret store."

  # The other commands that the scripts use.
  local cmd missing=()
  for cmd in ssh curl jq tailscale udisksctl rpi-imager; do
    command -v "$cmd" >/dev/null || missing+=("$cmd")
  done
  if [ "${#missing[@]}" -gt 0 ]; then
    echo "Not installed on this computer: ${missing[*]}. See the README for which scripts need them."
  fi
}

case "${1:-}" in
  save) shift; [ "$#" = 0 ] || die "save has no options."; save ;;
  restore) shift; restore "$@" ;;
  -h|--help) usage ;;
  *) usage >&2; exit 2 ;;
esac
