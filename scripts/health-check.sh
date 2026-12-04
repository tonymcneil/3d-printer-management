#!/usr/bin/env bash
# Read-only health check for the Klipper printer host.
#
# Usage: scripts/health-check.sh [--ssh] [host]
#
#   host   Tailscale name, mDNS name or IP address of the printer host.
#          Default: pi-3d. The script also tries <host>.local.
#   --ssh  Also run checks over SSH (disk, memory, apt, failed units).
#          The SSH user is $PI_SSH_USER (default: pi).
#
# Set MOONRAKER_API_KEY if Moonraker does not trust this machine.
# Services in $IGNORE_SERVICES (default: sonar, which config/sonar.conf
# disables) do not give a warning when they are not active.
#
# Exit codes: 0 healthy, 1 warnings, 2 printer host not reachable.
# The script changes nothing on the printer host.

set -uo pipefail

HOST="pi-3d"
DO_SSH=0
SSH_USER="${PI_SSH_USER:-pi}"
API_KEY="${MOONRAKER_API_KEY:-}"
IGNORE_SERVICES="${IGNORE_SERVICES:-sonar}"

for arg in "$@"; do
  case "$arg" in
    --ssh) DO_SSH=1 ;;
    -h|--help) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) HOST="$arg" ;;
  esac
done

for cmd in curl jq; do
  command -v "$cmd" >/dev/null || { echo "Missing required command: $cmd" >&2; exit 2; }
done

WARN=0
ok()      { printf '  [ OK ] %s\n' "$*"; }
warn()    { printf '  [WARN] %s\n' "$*"; WARN=1; }
fail()    { printf '  [FAIL] %s\n' "$*"; WARN=1; }
info()    { printf '         %s\n' "$*"; }
section() { printf '\n== %s ==\n' "$*"; }

hdr=()
[ -n "$API_KEY" ] && hdr=(-H "X-Api-Key: $API_KEY")

# ---------------------------------------------------------------- Tailscale
section "Tailscale ($HOST)"
TS_IP=""
TS_ONLINE=false
if command -v tailscale >/dev/null; then
  peer=$(tailscale status --json 2>/dev/null | jq -c --arg h "${HOST,,}" '
    [.Peer[]? | select((.HostName | ascii_downcase) == $h
                       or ((.DNSName // "") | ascii_downcase | startswith($h + ".")))][0] // empty')
  if [ -z "$peer" ]; then
    info "No Tailscale peer is named $HOST."
  else
    TS_IP=$(jq -r '.TailscaleIPs[0] // ""' <<<"$peer")
    TS_ONLINE=$(jq -r '.Online // false' <<<"$peer")
    expired=$(jq -r '.Expired // false' <<<"$peer")
    key_expiry=$(jq -r '.KeyExpiry // "never"' <<<"$peer")
    last_seen=$(jq -r '.LastSeen // "unknown"' <<<"$peer")
    if [ "$expired" = true ]; then
      fail "Node key expired at $key_expiry."
      info "On the Pi, run: sudo tailscale up --force-reauth"
      info "Then disable key expiry for this machine in the Tailscale admin console."
    else
      ok "Node key valid (expiry: $key_expiry)."
    fi
    if [ "$TS_ONLINE" = true ]; then
      ok "Online at $TS_IP."
    else
      fail "Offline. Last contact with Tailscale: $last_seen."
    fi
  fi
else
  info "The tailscale command is not installed on this machine. Skipped."
fi

# ---------------------------------------------------------------- Moonraker
section "Moonraker"
candidates=()
if [[ "$HOST" =~ ^[0-9.]+$ ]]; then
  candidates=("$HOST")
else
  [ "$TS_ONLINE" = true ] && [ -n "$TS_IP" ] && candidates+=("$TS_IP")
  candidates+=("$HOST" "$HOST.local")
fi

BASE=""
AUTH_URL=""
for addr in "${candidates[@]}"; do
  for url in "http://$addr:7125" "http://$addr"; do
    code=$(curl -s -o /dev/null -w '%{http_code}' -m 4 "${hdr[@]}" "$url/server/info")
    case "$code" in
      200) BASE="$url"; break 2 ;;
      401|403) AUTH_URL="$url" ;;
    esac
  done
done

if [ -z "$BASE" ]; then
  if [ -n "$AUTH_URL" ]; then
    fail "Moonraker at $AUTH_URL refused access. Set MOONRAKER_API_KEY, or add this network to trusted_clients in moonraker.conf."
  else
    fail "Moonraker did not reply at: ${candidates[*]} (ports 7125 and 80)."
    info "Make sure that the Pi has power and a network connection."
  fi
  exit 2
fi
ok "Moonraker replies at $BASE."

api() { curl -sf -m 15 "${hdr[@]}" "$BASE$1"; }

server_info=$(api /server/info | jq '.result')
moonraker_version=$(jq -r '.moonraker_version // "unknown"' <<<"$server_info")
klippy_state=$(jq -r '.klippy_state // "unknown"' <<<"$server_info")
info "Moonraker version: $moonraker_version"
jq -r '.failed_components[]?' <<<"$server_info" | while read -r c; do fail "Failed Moonraker component: $c"; done
while read -r w; do [ -n "$w" ] && warn "Moonraker: $w"; done < <(jq -r '.warnings[]?' <<<"$server_info")
[ "$(jq '.failed_components | length' <<<"$server_info")" -gt 0 ] 2>/dev/null && WARN=1

# ------------------------------------------------------------------ Klipper
section "Klipper"
printer_info=$(api /printer/info | jq '.result' 2>/dev/null)
if [ -n "$printer_info" ] && [ "$printer_info" != "null" ]; then
  info "Klipper version: $(jq -r '.software_version // "unknown"' <<<"$printer_info")"
fi
if [ "$klippy_state" = "ready" ]; then
  ok "Klipper state: ready."
else
  fail "Klipper state: $klippy_state."
  [ -n "$printer_info" ] && jq -r '.state_message // empty' <<<"$printer_info" | sed 's/^/         /'
fi

status=$(api '/printer/objects/query?print_stats&webhooks&mcu' | jq '.result.status' 2>/dev/null)
host_version=$(jq -r '.software_version // ""' <<<"$printer_info" 2>/dev/null)
mcu_version=$(jq -r '.mcu.mcu_version // ""' <<<"$status" 2>/dev/null)
if [ -n "$mcu_version" ] && [ -n "$host_version" ]; then
  if [ "$mcu_version" = "$host_version" ]; then
    ok "Control board firmware: $mcu_version (same as Klipper)."
  else
    warn "Control board firmware $mcu_version is not the same as Klipper $host_version. Flash new firmware (README: Control board firmware)."
  fi
fi
print_state=$(jq -r '.print_stats.state // "unknown"' <<<"$status" 2>/dev/null)
print_file=$(jq -r '.print_stats.filename // ""' <<<"$status" 2>/dev/null)
case "$print_state" in
  printing|paused)
    warn "Print state: $print_state ($print_file). Do not upgrade or restart services now." ;;
  *)
    ok "Print state: $print_state. No print is active." ;;
esac

# ------------------------------------------------------------------- System
section "System"
sysinfo=$(api /machine/system_info | jq '.result.system_info' 2>/dev/null)
if [ -n "$sysinfo" ] && [ "$sysinfo" != "null" ]; then
  info "Hardware: $(jq -r '.cpu_info.model // .cpu_info.hardware_desc // "unknown"' <<<"$sysinfo")"
  distro=$(jq -r '.distribution.name // "unknown"' <<<"$sysinfo")
  codename=$(jq -r '.distribution.codename // ""' <<<"$sysinfo")
  info "OS: $distro"
  info "Python: $(jq -r '.python.version_string // "unknown"' <<<"$sysinfo" | head -1)"
  case "$codename" in
    stretch|buster|bullseye)
      warn "Debian $codename is end of life. Plan a fresh install of a current OS image." ;;
  esac
  while read -r line; do
    [ -n "$line" ] && warn "Service not active: $line"
  done < <(jq -r --arg ignore "$IGNORE_SERVICES" '.service_state // {} | to_entries[]
                  | select(.value.active_state != "active")
                  | select(.key as $k | ($ignore | split(" ")) | index($k) | not)
                  | "\(.key) (\(.value.active_state)/\(.value.sub_state))"' <<<"$sysinfo")
fi

procstats=$(api /machine/proc_stats | jq '.result' 2>/dev/null)
if [ -n "$procstats" ] && [ "$procstats" != "null" ]; then
  throttled_bits=$(jq -r '.throttled_state.bits // 0' <<<"$procstats")
  if [ "$throttled_bits" != "0" ]; then
    warn "Pi throttling or under-voltage: $(jq -r '.throttled_state.flags | join(", ")' <<<"$procstats"). Check the power supply."
  else
    ok "No under-voltage or throttling."
  fi
  cpu_temp=$(jq -r '.cpu_temp // empty' <<<"$procstats")
  if [ -n "$cpu_temp" ]; then
    if awk "BEGIN{exit !($cpu_temp > 75)}"; then warn "CPU temperature: ${cpu_temp} C."; else ok "CPU temperature: ${cpu_temp} C."; fi
  fi
  uptime_s=$(jq -r '.system_uptime // 0 | floor' <<<"$procstats")
  info "Uptime: $((uptime_s / 86400)) days $(((uptime_s % 86400) / 3600)) hours"
  mem=$(jq -r '.system_memory | select(. != null) | "\(.available / 1024 | floor) MiB free of \(.total / 1024 | floor) MiB"' <<<"$procstats")
  [ -n "$mem" ] && info "Memory: $mem"
fi

# ------------------------------------------------------------------ Updates
section "Software updates (Moonraker update manager)"
updates=$(api /machine/update/status | jq '.result' 2>/dev/null)
if [ -z "$updates" ] || [ "$updates" = "null" ]; then
  warn "The update manager did not reply. Make sure [update_manager] is in moonraker.conf."
else
  pkg_count=$(jq -r '.version_info.system.package_count // 0' <<<"$updates")
  if [ "$pkg_count" -gt 0 ]; then warn "OS packages to upgrade: $pkg_count"; else ok "OS packages: up to date."; fi
  while IFS=$'\t' read -r name version remote valid dirty behind; do
    [ -z "$name" ] && continue
    if [ "$valid" = "false" ] || [ "$dirty" = "true" ]; then
      warn "$name: $version (repository is not valid or has local changes)"
    elif [ "$version" != "$remote" ] && [ "$remote" != "?" ] && [ -n "$remote" ]; then
      warn "$name: $version -> $remote${behind:+ ($behind commits behind)}"
    else
      ok "$name: $version"
    fi
  done < <(jq -r '.version_info | to_entries[] | select(.key != "system") | .value as $v
                  | [.key, ($v.version // "?"), ($v.remote_version // "?"),
                     ($v.is_valid != false | tostring), ($v.is_dirty == true | tostring),
                     (($v.commits_behind_count // ($v.commits_behind | length?) // 0) | if . == 0 then "" else tostring end)]
                  | @tsv' <<<"$updates")
fi

# ---------------------------------------------------------------------- SSH
if [ "$DO_SSH" = 1 ]; then
  # Use the host name, not the IP address that Moonraker replied on, so that
  # the SSH host key agrees with ~/.ssh/known_hosts.
  ssh_host="$HOST"
  section "SSH checks ($SSH_USER@$ssh_host)"
  if out=$(ssh -o BatchMode=yes -o ConnectTimeout=5 "$SSH_USER@$ssh_host" '
      echo "uptime: $(uptime -p)"
      df -h / | awk "NR==2{print \"root disk: \" \$3 \" used of \" \$2 \" (\" \$5 \")\"}"
      command -v vcgencmd >/dev/null && echo "throttled: $(vcgencmd get_throttled)"
      command -v tailscale >/dev/null && echo "tailscale: $(tailscale version | head -1)"
      echo "apt upgradable: $(apt list --upgradable 2>/dev/null | grep -c upgradable)"
      failed=$(systemctl --failed --no-legend --plain 2>/dev/null | awk "{print \$1}" | xargs)
      echo "failed units: ${failed:-none}"' 2>&1); then
    sed 's/^/         /' <<<"$out"
    grep -q 'failed units: none' <<<"$out" || warn "One or more systemd units failed."
  else
    warn "SSH to $SSH_USER@$ssh_host failed: $out"
  fi
fi

section "Result"
if [ "$WARN" = 0 ]; then echo "  Healthy."; exit 0; else echo "  Check the WARN and FAIL items above."; exit 1; fi
