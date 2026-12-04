# 3D printer management

This repository contains the tools and procedures for the 3D printer host `pi-3d`.

## Printer

| Item | Value |
| --- | --- |
| Printer | Creality Ender-3 S1 Pro |
| Build volume | 220 x 220 x 270 mm |
| Control board | Creality, STM32F401 MCU, 64 KiB bootloader |
| Connection to the Pi | USB, CH340 serial adapter (`/dev/serial/by-id/usb-1a86_USB_Serial-if00-port0`) |
| Probe | BLTouch |
| Filament sensor | Yes, pauses the print on runout |
| Slicer | OrcaSlicer, profile "Creality Ender-3 S1 Pro 0.4 nozzle - Klipper" |

## Printer host

| Item | Value |
| --- | --- |
| Host name | `pi-3d` |
| Hardware | Raspberry Pi 3 Model B, 1 GB RAM, with its own power supply |
| Storage | 64 GB microSD card |
| OS | MainsailOS 3.0.0 (Debian 13) |
| Network | Wi-Fi only |
| Remote access | Tailscale, name `pi-3d` |
| Local access | `pi-3d.local` on the home network |
| Camera | Raspberry Pi camera (OV5647), Crowsnest with camera-streamer, 1280x720 |
| Printer software | Klipper, Moonraker, Mainsail, Crowsnest, Sonar (installed, disabled), Moonraker Timelapse (installed, not enabled) |

The Tailscale node key for `pi-3d` has an expiry date. When the key expires, the Pi is not available on Tailscale. To prevent this, disable key expiry for `pi-3d` in the Tailscale admin console.

### Host settings

The printer host needs these settings in addition to the standard MainsailOS image:

| Setting | File | Purpose |
| --- | --- | --- |
| `usbcore.autosuspend=-1` | `/boot/firmware/cmdline.txt` | Prevents USB power saving. Without it, the USB connection to the printer board can stop during a print. |
| `Storage=persistent` | `/etc/systemd/journald.conf.d/` | Keeps the system journal after a reboot. Raspberry Pi OS keeps the journal in RAM only (`40-rpi-volatile-storage.conf`). |

## Configuration files

| Folder | Contents | Location on the printer host |
| --- | --- | --- |
| `config/` | `printer.cfg`, `moonraker.conf`, `crowsnest.conf`, `sonar.conf` | `~/printer_data/config/` |
| `firmware/` | The Klipper `make menuconfig` settings for the control board | `~/klipper/.config` |

`printer.cfg` includes `mainsail.cfg`. MainsailOS supplies that file, so it is not in this repository.

The `SAVE_CONFIG` block at the end of `printer.cfg` contains the calibration results: probe Z offset, bed mesh and heater PID values. Klipper writes this block on the printer host. Copy the file back to this repository after a calibration.

To build the control board firmware with the recorded settings, run these commands on the printer host:

```sh
cp firmware/ender3-s1-pro-stm32f401.config ~/klipper/.config
cd ~/klipper && make olddefconfig && make
```

To flash the firmware, copy `~/klipper/out/klipper.bin` to a microSD card as `STM32F4_UPDATE/firmware.bin`. Put the card in the printer and turn on the printer.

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
