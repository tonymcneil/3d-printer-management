# 3D printer management

This repository contains the tools and procedures for the 3D printer host `pi-3d`.

## Printer host

| Item | Value |
| --- | --- |
| Host name | `pi-3d` |
| Remote access | Tailscale, name `pi-3d` |
| Local access | `pi-3d.local` on the home network |
| Hardware | Raspberry Pi. The model is not recorded. |
| Printer software | Klipper, Moonraker and Mainsail. The other components are not recorded. |

The Tailscale node key for `pi-3d` has an expiry date. When the key expires, the Pi is not available on Tailscale. To prevent this, disable key expiry for `pi-3d` in the Tailscale admin console.

## Health check

The health check script reads the status of the printer host. It does not change the printer host.

```sh
scripts/health-check.sh            # check pi-3d
scripts/health-check.sh --ssh      # also check disk, apt and systemd over SSH
scripts/health-check.sh 192.0.2.10 # check a different host or IP address
```

The script needs `curl` and `jq` on your computer. It checks these items:

- The Tailscale status of the Pi: online or offline, and the node key expiry.
- Moonraker: version, failed components and warnings.
- Klipper: version, state and print state.
- The system: OS version, services, under-voltage, CPU temperature and memory.
- The software updates that the Moonraker update manager shows.

| Exit code | Meaning |
| --- | --- |
| 0 | All checks are satisfactory. |
| 1 | One or more checks show a warning or a failure. |
| 2 | The script cannot connect to Moonraker. |

If Moonraker does not trust your computer, set the `MOONRAKER_API_KEY` environment variable. Mainsail shows the API key in Settings > General.

## Upgrades

To upgrade the software on the printer host, use the [upgrade procedure](docs/upgrade-procedure.md).
