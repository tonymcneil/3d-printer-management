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
    -h|--help) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "Unknown option: $arg" >&2; exit 2 ;;
    *) HOST="$arg" ;;
  esac
done
TARGET="$SSH_USER@$HOST"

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
repo_block=$(save_config "$ROOT/config/printer.cfg")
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
for f in "$ROOT"/config/*; do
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

tar cf - -C "$ROOT/config" "${changed[@]}" | ssh "$TARGET" 'tar xf - -C ~/printer_data/config'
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
