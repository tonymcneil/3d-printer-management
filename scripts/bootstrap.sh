#!/usr/bin/env bash
# Apply the host settings to the printer host over SSH. You can run the
# script again: it only changes a setting that is not correct.
#
# Usage: scripts/bootstrap.sh [host]
#
#   host  Host name or IP address of the printer host. Default: pi-3d (Tailscale)
#         The SSH user is $PI_SSH_USER (default: pi). The user needs
#         passwordless sudo (scripts/prepare-card.sh sets this).
#
# Settings:
#   - usbcore.autosuspend=-1 in /boot/firmware/cmdline.txt
#   - Persistent system journal, 200 MB maximum
#   - Wi-Fi power saving off
#   - Tailscale, from the Tailscale apt repository
#
# The script does not reboot the host. It tells you when a reboot is necessary.

set -euo pipefail

HOST="${1:-pi-3d}"
SSH_USER="${PI_SSH_USER:-pi}"

state=$(curl -s -m 4 "http://$HOST:7125/printer/objects/query?print_stats" \
  | jq -r '.result.status.print_stats.state // empty' 2>/dev/null || true)
case "$state" in
  printing|paused) echo "A print is $state on $HOST. Run this script when the printer is idle." >&2; exit 1 ;;
esac

echo "== Bootstrap $SSH_USER@$HOST"
ssh -o ConnectTimeout=10 "$SSH_USER@$HOST" 'sudo -n bash -s' <<'REMOTE'
set -euo pipefail
reboot_needed=0
ok()      { echo "  [ OK ] $*"; }
changed() { echo "  [CHANGED] $*"; }

# put <path> <content>: write the file if its content is different.
# Returns 0 if it wrote the file.
put() {
  if [ -f "$1" ] && [ "$(cat "$1")" = "$2" ]; then return 1; fi
  mkdir -p "$(dirname "$1")"
  printf '%s\n' "$2" > "$1"
}

# USB power saving can stop the USB connection to the printer board during a print.
cmdline=/boot/firmware/cmdline.txt
if grep -qw 'usbcore.autosuspend=-1' "$cmdline"; then
  ok "USB autosuspend is off."
else
  cp "$cmdline" "$cmdline.bak"
  sed -i '1 s/$/ usbcore.autosuspend=-1/' "$cmdline"
  changed "Added usbcore.autosuspend=-1 to $cmdline (old file: $cmdline.bak)."
  reboot_needed=1
fi

# Raspberry Pi OS keeps the journal in RAM (40-rpi-volatile-storage.conf).
# A drop-in with a later name overrides it.
if put /etc/systemd/journald.conf.d/90-persistent.conf "$(printf '%s\n' \
    '# Keep the journal after a reboot, to find the cause of crashes.' \
    '[Journal]' 'Storage=persistent' 'SystemMaxUse=200M')"; then
  systemctl restart systemd-journald
  journalctl --flush
  changed "Journal is now persistent (200 MB maximum)."
else
  ok "Journal is persistent."
fi

# Wi-Fi power saving can make the connection slow or drop it.
if put /etc/NetworkManager/conf.d/90-wifi-powersave-off.conf "$(printf '%s\n' \
    '[connection]' 'wifi.powersave = 2')"; then
  changed "Wi-Fi power saving is off in NetworkManager."
  if command -v iw >/dev/null && iw dev wlan0 info >/dev/null 2>&1; then
    iw dev wlan0 set power_save off
  else
    reboot_needed=1
  fi
else
  ok "Wi-Fi power saving is off in NetworkManager."
fi
if command -v iw >/dev/null && iw dev wlan0 info >/dev/null 2>&1; then
  echo "         wlan0 now: $(iw dev wlan0 get power_save)"
fi

if command -v tailscale >/dev/null; then
  ok "Tailscale is installed: $(tailscale version | head -1)."
else
  . /etc/os-release
  curl -fsSL "https://pkgs.tailscale.com/stable/debian/$VERSION_CODENAME.noarmor.gpg" \
    -o /usr/share/keyrings/tailscale-archive-keyring.gpg
  curl -fsSL "https://pkgs.tailscale.com/stable/debian/$VERSION_CODENAME.tailscale-keyring.list" \
    -o /etc/apt/sources.list.d/tailscale.list
  apt-get update -qq
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq tailscale >/dev/null
  systemctl enable --now tailscaled >/dev/null 2>&1
  changed "Installed Tailscale $(tailscale version | head -1)."
fi
if tailscale status >/dev/null 2>&1; then
  ok "Tailscale is signed in."
else
  echo "  [TODO] Sign in to Tailscale on the Pi: sudo tailscale up"
fi

if [ "$reboot_needed" = 1 ]; then
  echo "  [TODO] Reboot the Pi to apply the changes: sudo reboot"
fi
REMOTE
