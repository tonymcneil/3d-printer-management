#!/usr/bin/env bash
# Build the Klipper firmware for the printer control board on the printer
# host, with the settings in firmware/, and copy the result to this computer.
#
# Usage: scripts/build-firmware.sh [host]
#
#   host  Host name or IP address of the printer host. Default: pi-3d (Tailscale)
#         The SSH user is $PI_SSH_USER (default: pi).
#
# Output: backups/firmware/klipper-<version>.bin
# The script does not run during a print.
# To flash it, see "Control board firmware" in README.md.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HOST="${1:-pi-3d}"
SSH_USER="${PI_SSH_USER:-pi}"
TARGET="$SSH_USER@$HOST"
CONFIG="$ROOT/firmware/ender3-s1-pro-stm32f401.config"

# A build uses all the CPU of the Pi 3, which can stop a print.
state=$(curl -s -m 4 "http://$HOST:7125/printer/objects/query?print_stats" \
  | jq -r '.result.status.print_stats.state // empty' 2>/dev/null || true)
case "$state" in
  printing|paused) echo "A print is $state on $HOST. Run this script when the printer is idle." >&2; exit 1 ;;
esac

scp -q "$CONFIG" "$TARGET:klipper/.config"
# olddefconfig adds the options that are new in this Klipper version, with
# their default values. -j2: the Pi 3 has 1 GB of RAM.
version=$(ssh "$TARGET" 'cd ~/klipper && make olddefconfig >/dev/null && make clean >/dev/null && make -j2 >/dev/null && git describe --tags --always --dirty')

mkdir -p "$ROOT/backups/firmware"
out="$ROOT/backups/firmware/klipper-$version.bin"
scp -q "$TARGET:klipper/out/klipper.bin" "$out"

# Record the settings that olddefconfig wrote, so that firmware/ agrees with
# the firmware that was built.
scp -q "$TARGET:klipper/.config" "$CONFIG.new"
if cmp -s "$CONFIG" "$CONFIG.new"; then
  rm "$CONFIG.new"
else
  diff -u "$CONFIG" "$CONFIG.new" || true
  mv "$CONFIG.new" "$CONFIG"
  echo "Updated ${CONFIG#"$ROOT"/} with the settings above. Commit the change."
fi

echo "Built Klipper $version: ${out#"$ROOT"/} ($(stat -c %s "$out") bytes)"
echo "Copy it to a FAT32 microSD card as STM32F4_UPDATE/firmware.bin."
