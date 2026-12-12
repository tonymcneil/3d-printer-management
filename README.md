# 3D printer management

This repository contains the tools, the configuration and the procedures for the 3D printer host `pi-3d`.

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
| OS | MainsailOS 3.0.2 (Debian 13, 64-bit) |
| Network | Wi-Fi only, on a different Wi-Fi network from the workstation |
| Remote access | Tailscale, name `pi-3d`, key expiry disabled |
| Login | User `pi`, with an SSH key or the password. `sudo` does not ask for a password. |
| Camera | Raspberry Pi camera (OV5647), Crowsnest with camera-streamer, 1280x720 |
| Printer software | Klipper, Moonraker, Mainsail, Crowsnest, Sonar (installed, disabled), Moonraker Timelapse (installed, not enabled) |

The workstation cannot connect to the printer host directly on the local network. Use Tailscale: `ssh pi@pi-3d`, Mainsail at `http://pi-3d`.

### Host settings

The printer host has these settings in addition to the standard MainsailOS image. `scripts/prepare-card.sh` and `scripts/bootstrap.sh` apply them.

| Setting | File | Purpose |
| --- | --- | --- |
| `usbcore.autosuspend=-1` | `/boot/firmware/cmdline.txt` | Prevents USB power saving. Without it, the USB connection to the printer board can stop during a print. |
| `Storage=persistent`, `SystemMaxUse=200M` | `/etc/systemd/journald.conf.d/90-persistent.conf` | Keeps the system journal after a reboot. Raspberry Pi OS keeps the journal in RAM only (`40-rpi-volatile-storage.conf`). |
| `wifi.powersave = 2` | `/etc/NetworkManager/conf.d/90-wifi-powersave-off.conf` | Prevents Wi-Fi power saving, which can make the connection slow or stop it. |
| Tailscale | `/etc/apt/sources.list.d/tailscale.list` | Remote access from the main network and from outside the home. |
| Serial console | `console=serial0,115200` in `/boot/firmware/cmdline.txt` | Login without a network or a screen. See [Recovery](#recovery). |

### Power on and off

The Pi and the printer can use the same power switch.

- **To turn on:** turn on the Pi and the printer at the same time, or the printer first. The printer control board starts in some seconds, and the Pi starts in approximately one minute. Klipper then finds the control board when it starts.
- **If you turn on the printer after the Pi:** Klipper cannot find the control board. Select **FIRMWARE RESTART** in Mainsail.
- **To turn off:** shut down the Pi first. In Mainsail, select the power icon, then **Shutdown**. Or run `ssh pi@pi-3d sudo poweroff`. Wait until the green LED on the Pi stops flashing. Then turn off the power.

CAUTION: Do not turn off the power while the Pi operates. This can cause damage to the files on the SD card.

## Scripts

| Script | Purpose | Changes the printer host |
| --- | --- | --- |
| `scripts/prepare-card.sh` | Writes the first-boot settings to the boot partition of a new card. | No. It writes to the card. |
| `scripts/bootstrap.sh` | Applies the host settings over SSH. You can run it again. | Yes |
| `scripts/deploy-config.sh` | Compares `config/` with the printer host. With `--apply`, copies `config/` to the printer host and restarts the services. | Only with `--apply` |
| `scripts/build-firmware.sh` | Builds the control board firmware on the printer host and copies it to `backups/firmware/`. | Only the build folder in `~/klipper` |
| `scripts/health-check.sh` | Reads the status of the printer host. | No |
| `scripts/local-files.sh` | Saves `local/` to a secret store, or restores it from the secret store. | No |

The scripts connect to `pi-3d` as user `pi`. To use a different host, give the host name or IP address as the last argument. To use a different user, set `PI_SSH_USER`.

`scripts/deploy-config.sh` and `scripts/build-firmware.sh` do not run during a print.

## Configuration files

| Folder | Contents | Location on the printer host |
| --- | --- | --- |
| `config/` | `printer.cfg`, `moonraker.conf`, `crowsnest.conf`, `sonar.conf` | `~/printer_data/config/` |
| `firmware/` | The Klipper `make menuconfig` settings for the control board | `~/klipper/.config` |
| `local/` (not in Git) | Wi-Fi settings, password hash, Tailscale auth key, private values for `config/` | Written to a new card by `scripts/prepare-card.sh`, or into `config/` by `scripts/deploy-config.sh` |
| `backups/` (not in Git) | Configuration backups, card images, firmware files | None |

### Private values

The files in `config/` do not contain private network details. A placeholder, for example `${TAILNET_HOST}`, holds the place of each private value. `local/config.env` gives the values, one `NAME=value` line each:

```sh
# The Tailscale name of the printer host, for cors_domains in moonraker.conf.
TAILNET_HOST=pi-3d.<tailnet>.ts.net
# The Tailscale addresses that Moonraker trusts without an API key.
TRUSTED_CLIENTS=100.x.y.z 100.x.y.z
```

`scripts/deploy-config.sh` puts the values in place before it compares and copies the files. A placeholder alone on a line gives one line for each word of the value, with the same indentation. The script stops if `local/config.env` does not give a value for a placeholder.

### Back up and restore the local files

`local/` is not in Git. Keep a copy of it in a secret store of your choice, for example a password manager or a vault. `scripts/local-files.sh` puts all the files in `local/` into one `.tar.gz` archive, except `local/tailscale-authkey`, and gives the archive to the secret store. It can also get the archive back and restore `local/`.

The script does not know your secret store. Set two commands, in the environment or in `~/.config/3d-printer-management/store.env`. That file is not in Git. Each command gets the path of the archive as `$1`:

| Variable | The command must |
| --- | --- |
| `LOCAL_STORE_SAVE` | Read the archive from `$1` and save it in the secret store. |
| `LOCAL_STORE_LOAD` | Get the archive from the secret store and write it to `$1`. |

For example, with a secret store that has a command line tool named `vault-cli`:

```sh
LOCAL_STORE_SAVE='vault-cli put printer-local-files --file "$1"'
LOCAL_STORE_LOAD='vault-cli get printer-local-files --output "$1"'
```

Keep a copy of `store.env` in a private place, for example with the item in the secret store, so that a new computer can get it.

- After you change a file in `local/`, save it:

  ```sh
  scripts/local-files.sh save
  ```

- On a new computer, after you clone this repository and write `store.env`, restore `local/`:

  ```sh
  scripts/local-files.sh restore
  ```

  The script stops if a file in `local/` is different from the file in the secret store. To replace the file, add `--force`. The script also lists the commands that the other scripts need and that are not installed.

### Calibration and includes

`printer.cfg` includes `mainsail.cfg`. MainsailOS supplies that file, so it is not in this repository.

The `SAVE_CONFIG` block at the end of `printer.cfg` contains the calibration results: probe Z offset, bed mesh and heater PID values. Klipper writes this block on the printer host. After a calibration, copy the file back to this repository. `scripts/deploy-config.sh` stops if the block on the printer host is different from the block in `config/printer.cfg`.

## Control board firmware

The control board firmware must agree with the Klipper version on the printer host. After a Klipper upgrade, build and flash new firmware:

1. Build the firmware:

   ```sh
   scripts/build-firmware.sh
   ```

2. Copy `backups/firmware/klipper-<version>.bin` to the microSD card that came with the printer, as `STM32F4_UPDATE/firmware.bin`. Make sure that no other `.bin` file is in `STM32F4_UPDATE`.
3. Turn off the printer, put the card in the printer, and turn on the printer.
4. After two minutes, select **FIRMWARE RESTART** in Mainsail. Then run `scripts/health-check.sh`. It shows a warning if the firmware and Klipper versions are different.
5. Remove the card from the printer. The board does not change the file name after the flash.

The card that came with the printer is 8 GB with one FAT32 partition. The board did not read a 64 GB card with a Raspberry Pi partition layout.

The card goes in only one way. When it is correct, it goes in easily and clicks. If the card stops before it clicks, turn it over.

For the full procedure, see step 7 of the [fresh install procedure](docs/fresh-install.md).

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
- The control board firmware: the same version as Klipper or not.
- The system: OS version, services, under-voltage, CPU temperature and memory.
- The software updates that the Moonraker update manager shows.

| Exit code | Meaning |
| --- | --- |
| 0 | All checks are satisfactory. |
| 1 | One or more checks show a warning or a failure. |
| 2 | The script cannot connect to Moonraker. |

If Moonraker does not trust your computer, set the `MOONRAKER_API_KEY` environment variable. Mainsail shows the API key in Settings > General.

Services in `IGNORE_SERVICES` (default: `sonar`) do not give a warning when they are not active.

## Procedures

- [Fresh install](docs/fresh-install.md): install MainsailOS on a new card and restore the configuration.
- [Upgrade procedure](docs/upgrade-procedure.md): upgrade the software on the printer host.

## Recovery

If the printer host does not respond, try these items in this sequence:

1. **SSH over Tailscale.** Run `ssh pi@pi-3d`. Use the SSH key, or the password if the key is not available.
2. **Mainsail.** Open `http://pi-3d`. On the **Machine** page, you can restart the services or reboot the Pi.
3. **Screen and keyboard.** Connect an HDMI screen and a USB keyboard to the Pi. Log in as `pi` with the password. This works without a network.
4. **Serial console.** Connect a 3.3 V USB serial adapter to the Pi: adapter RX to GPIO 14 (pin 8), adapter TX to GPIO 15 (pin 10), GND to pin 6. Use 115200 baud. This works without a network or a screen.

   CAUTION: Do not use a 5 V adapter. 5 V on the GPIO pins causes damage to the Pi.

5. **Read the card.** Turn off the Pi and put the card in a card reader. The system journal is on the card. To read the journal of the last boot before the failure:

   ```sh
   udisksctl mount -b /dev/sdX2 -o ro
   journalctl -D /run/media/$USER/rootfs/var/log/journal --list-boots
   journalctl -D /run/media/$USER/rootfs/var/log/journal -b -1 -e
   ```

6. **Install on a new card.** Do the [fresh install procedure](docs/fresh-install.md). The configuration and the calibration come from this repository.

The previous card (MainsailOS 3.0.0, Klipper v0.13.0) is kept unchanged, and `backups/pi-3d-sdcard.img` is an image of it. That card is not on Tailscale, and its Klipper version is older than the current control board firmware. Use it only if the fresh install is not possible.
