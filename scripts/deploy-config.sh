#!/usr/bin/env bash
# Compare the printer configuration on the printer host with config/ in this
# repository, and optionally copy config/ to the printer host.
#
# Usage: scripts/deploy-config.sh [--apply] [--force] [host]
#
#   host     Host name or IP address of the printer host. Default: pi-3d (Tailscale)
#            The SSH user is $PI_SSH_USER (default: pi).
#   --apply  Copy config/ to ~/printer_data/config/ and restart the services
#            whose files changed. Without --apply, the script changes nothing.
#   --force  Also apply when the SAVE_CONFIG block on the printer host is
#            different from config/printer.cfg. This deletes the calibration
#            results on the printer host.
#
# The script always copies the configuration from the printer host to
# backups/config-<host>-<time>/ first. It does not run during a print.
#
# Files in config/ can contain ${NAME} placeholders for private values, for
# example Tailscale addresses. local/config.env gives the values (not in Git).
# The script compares and copies the files with the values in place.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APPLY=0
FORCE=0
HOST="pi-3d"
SSH_USER="${PI_SSH_USER:-pi}"
for arg in "$@"; do
  case "$arg" in
    --apply) APPLY=1 ;;
    --force) FORCE=1 ;;
    -h|--help) sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "Unknown option: $arg" >&2; exit 2 ;;
    *) HOST="$arg" ;;
  esac
done
TARGET="$SSH_USER@$HOST"

# local/config.env: one NAME=value line for each placeholder. Lines that start
# with # are comments.
ENV_FILE="$ROOT/local/config.env"
declare -A values=()
if [ -f "$ENV_FILE" ]; then
  while IFS= read -r line || [ -n "$line" ]; do
    [[ $line =~ ^[[:space:]]*(#|$) ]] && continue
    if [[ $line =~ ^([A-Z][A-Z0-9_]*)=(.*)$ ]]; then
      values[${BASH_REMATCH[1]}]=${BASH_REMATCH[2]}
    else
      echo "Error: ${ENV_FILE#"$ROOT"/} has a line that is not NAME=value: $line" >&2
      exit 2
    fi
  done < "$ENV_FILE"
fi

missing=()
for name in $(cat "$ROOT"/config/* | grep -o '\${[A-Z][A-Z0-9_]*}' | tr -d '${}' | sort -u); do
  [ -n "${values[$name]+set}" ] || missing+=("$name")
done
if [ "${#missing[@]}" -gt 0 ]; then
  echo "Error: config/ uses placeholders that ${ENV_FILE#"$ROOT"/} does not give: ${missing[*]}" >&2
  exit 2
fi

# render <file>: print the file with the values in place of the placeholders.
# A placeholder alone on a line gives one line for each word of the value, with
# the same indentation. Use this for lists, such as trusted_clients.
render() {
  local line indent name rest out words word
  while IFS= read -r line || [ -n "$line" ]; do
    if [[ $line =~ ^([[:space:]]*)\$\{([A-Z][A-Z0-9_]*)\}[[:space:]]*$ ]]; then
      indent=${BASH_REMATCH[1]}
      name=${BASH_REMATCH[2]}
      read -ra words <<< "${values[$name]}"
      for word in "${words[@]}"; do printf '%s%s\n' "$indent" "$word"; done
      continue
    fi
    rest=$line
    out=
    while [[ $rest =~ \$\{([A-Z][A-Z0-9_]*)\} ]]; do
      out+=${rest%%"${BASH_REMATCH[0]}"*}${values[${BASH_REMATCH[1]}]}
      rest=${rest#*"${BASH_REMATCH[0]}"}
    done
    printf '%s\n' "$out$rest"
  done < "$1"
}

# The files as they go to the printer host. A file without placeholders is
# copied unchanged.
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
for f in "$ROOT"/config/*; do
  if grep -q '\${[A-Z][A-Z0-9_]*}' "$f"; then
    render "$f" > "$STAGE/$(basename "$f")"
  else
    cp -p "$f" "$STAGE/"
  fi
done

state=$(curl -s -m 4 "http://$HOST:7125/printer/objects/query?print_stats" \
  | jq -r '.result.status.print_stats.state // empty' 2>/dev/null || true)
case "$state" in
  printing|paused) echo "A print is $state on $HOST. Run this script when the printer is idle." >&2; exit 1 ;;
esac

backup="$ROOT/backups/config-$HOST-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$backup"
ssh -o ConnectTimeout=10 "$TARGET" 'tar cf - -C ~/printer_data/config .' | tar xf - -C "$backup"
echo "Copied the configuration on $HOST to ${backup#"$ROOT"/}"

# The SAVE_CONFIG block holds the calibration results (probe Z offset, bed
# mesh, PID). Klipper writes it on the printer host.
# A fresh install has no printer.cfg, so a missing file gives an empty block.
save_config() { [ -f "$1" ] && sed -n '/^#\*# <-* SAVE_CONFIG -*>/,$p' "$1" || true; }
host_block=$(save_config "$backup/printer.cfg")
repo_block=$(save_config "$STAGE/printer.cfg")
if [ -n "$host_block" ] && [ "$host_block" != "$repo_block" ]; then
  echo
  echo "WARNING: The SAVE_CONFIG block on $HOST is different from config/printer.cfg."
  echo "To keep the calibration results, copy the block to config/printer.cfg:"
  echo "  diff <(sed -n '/SAVE_CONFIG/,\$p' config/printer.cfg) <(sed -n '/SAVE_CONFIG/,\$p' ${backup#"$ROOT"/}/printer.cfg)"
  if [ "$APPLY" = 1 ] && [ "$FORCE" = 0 ]; then
    echo "Stopped. Nothing was changed on $HOST. Use --force to overwrite the block." >&2
    exit 1
  fi
fi

changed=()
for f in "$STAGE"/*; do
  name=$(basename "$f")
  if ! cmp -s "$f" "$backup/$name"; then
    changed+=("$name")
    echo
    echo "== $name"
    diff -u --label "$HOST:$name" --label "config/$name" "$backup/$name" "$f" || true
  fi
done

if [ "${#changed[@]}" = 0 ]; then
  echo "config/ and $HOST are the same."
  exit 0
fi
if [ "$APPLY" = 0 ]; then
  echo
  echo "Files that are different: ${changed[*]}"
  echo "Nothing was changed. To copy config/ to $HOST, run the script again with --apply."
  exit 0
fi

tar cf - -C "$STAGE" "${changed[@]}" | ssh "$TARGET" 'tar xf - -C ~/printer_data/config'
echo
echo "Copied to $HOST: ${changed[*]}"

services=()
for name in "${changed[@]}"; do
  case "$name" in
    printer.cfg)    services+=(klipper) ;;
    moonraker.conf) services+=(moonraker) ;;
    crowsnest.conf) services+=(crowsnest) ;;
    sonar.conf)     services+=(sonar) ;;
  esac
done
if [ "${#services[@]}" -gt 0 ]; then
  ssh "$TARGET" "sudo -n systemctl restart ${services[*]}"
  echo "Restarted: ${services[*]}"
fi
