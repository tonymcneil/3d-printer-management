#!/usr/bin/env bash
# Write the first-boot settings for the printer host to the boot partition
# of a newly written MainsailOS card. cloud-init on the Pi reads these files
# on the first boot.
#
# The script writes a new cloud-init instance ID each time. If you run it on
# a card that has already booted, cloud-init applies the settings again on
# the next boot.
#
# Usage: scripts/prepare-card.sh <boot-partition-mount-point>
#
# Input files:
#   ~/.ssh/id_ed25519.pub     SSH key for user pi ($SSH_PUBKEY_FILE to change)
#   local/network-config      cloud-init network-config with the Wi-Fi settings
#   local/pi-password-hash    password hash for user pi (output of mkpasswd)
#   local/tailscale-authkey   optional: a one-time Tailscale auth key. If the
#                             file exists, the Pi installs Tailscale and joins
#                             the tailnet on boot, then deletes the key.
# The local/ folder is not in git, because these files contain secrets.
#
# Output: user-data, network-config and meta-data on the boot partition, and
# usbcore.autosuspend=-1 in cmdline.txt.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BOOT="${1:-}"
PI_HOSTNAME="${PI_HOSTNAME:-pi-3d}"
PUBKEY_FILE="${SSH_PUBKEY_FILE:-$HOME/.ssh/id_ed25519.pub}"
NETCFG="$ROOT/local/network-config"
HASHFILE="$ROOT/local/pi-password-hash"
TSKEY="$ROOT/local/tailscale-authkey"

die() { echo "Error: $*" >&2; exit 1; }

[ -n "$BOOT" ] || die "Usage: $0 <boot-partition-mount-point>"
[ -f "$BOOT/cmdline.txt" ] && [ -f "$BOOT/config.txt" ] \
  || die "$BOOT is not a Raspberry Pi boot partition (no cmdline.txt or config.txt)."
[ -f "$PUBKEY_FILE" ] || die "No SSH public key at $PUBKEY_FILE."
[ -f "$NETCFG" ] || die "No $NETCFG. Write the Wi-Fi settings there first."
[ -f "$HASHFILE" ] || die "No $HASHFILE. Write a password hash there first (output of mkpasswd)."

pubkey=$(head -1 "$PUBKEY_FILE")
pwhash=$(head -1 "$HASHFILE" | tr -d '\r\n')
case "$pwhash" in
  '$'*) ;;
  *) die "$HASHFILE does not contain a crypt hash (it must start with \$)." ;;
esac
grep -q 'wifis:' "$NETCFG" || die "$NETCFG has no wifis section."

# pi gets passwordless sudo, so that scripts/bootstrap.sh and upgrades can run
# over SSH without a terminal. The password is still used for console login.
cat > "$BOOT/user-data" <<EOF
#cloud-config
manage_resolv_conf: false

hostname: $PI_HOSTNAME
manage_etc_hosts: true
packages:
- avahi-daemon
apt:
  preserve_sources_list: true
  conf: |
    Acquire {
      Check-Date "false";
    };
timezone: Australia/Sydney
keyboard:
  model: pc105
  layout: "us"
users:
- name: pi
  groups: users,adm,dialout,audio,netdev,video,plugdev,cdrom,games,input,gpio,spi,i2c,render,sudo
  shell: /bin/bash
  sudo: ALL=(ALL) NOPASSWD:ALL
  lock_passwd: false
  passwd: '$pwhash'
  ssh_authorized_keys:
  - $pubkey
enable_ssh: true
ssh_pwauth: true
rpi:
  interfaces:
    serial: true
EOF

# The Pi is on a Wi-Fi network that other computers cannot always reach
# directly. With an auth key, it joins Tailscale on boot without help.
# The Pi has no real-time clock: apt rejects the repository signatures until
# the time is synchronized, so the command waits for that (3 minutes maximum).
if [ -s "$TSKEY" ]; then
  grep -q '^tskey-' "$TSKEY" || die "$TSKEY does not contain a Tailscale auth key (tskey-...)."
  tr -d '\r\n' < "$TSKEY" > "$BOOT/tailscale-authkey"
  cat >> "$BOOT/user-data" <<'EOF'
runcmd:
- [sh, -c, 'for i in $(seq 60); do [ "$(timedatectl show -p NTPSynchronized --value)" = yes ] && break; sleep 3; done; . /etc/os-release && curl -fsSL "https://pkgs.tailscale.com/stable/debian/$VERSION_CODENAME.noarmor.gpg" -o /usr/share/keyrings/tailscale-archive-keyring.gpg && curl -fsSL "https://pkgs.tailscale.com/stable/debian/$VERSION_CODENAME.tailscale-keyring.list" -o /etc/apt/sources.list.d/tailscale.list && apt-get update && apt-get install -y tailscale && tailscale up --auth-key=file:/boot/firmware/tailscale-authkey && rm -f /boot/firmware/tailscale-authkey']
EOF
  echo "Added the Tailscale auth key and the Tailscale install to the first boot."
else
  rm -f "$BOOT/tailscale-authkey"
fi

cp "$NETCFG" "$BOOT/network-config"
printf 'instance-id: %s-%s\n' "$PI_HOSTNAME" "$(date +%Y%m%d%H%M%S)" > "$BOOT/meta-data"

# cmdline.txt must stay one line.
for opt in usbcore.autosuspend=-1 cfg80211.ieee80211_regdom=AU; do
  grep -q -- "$opt" "$BOOT/cmdline.txt" || sed -i "1 s/\$/ $opt/" "$BOOT/cmdline.txt"
done
[ "$(wc -l < "$BOOT/cmdline.txt")" -le 1 ] || die "cmdline.txt has more than one line. Check it."

sync
echo "Wrote user-data, network-config and meta-data to $BOOT."
echo "cmdline.txt: $(cat "$BOOT/cmdline.txt")"
